#if DEBUG
import SwiftData
import SwiftUI
import UIKit

/// The tagging panel (design: VTagPanel), as List sections: what exp. did with a photo, Keep or Filter out, the
/// words it read, its experiences, tags and notes. Shared by One photo and Experience detail. Every change saves
/// at once.
struct PhotoTagPanel: View {
    let photoKey: String

    private enum Field: Hashable { case missedName, newTag, notes }

    @Environment(AppModel.self) private var model
    @Environment(Preferences.self) private var preferences
    @State private var trace: PhotoTraceRecord?
    @State private var experiences: [Experience] = []
    /// The photo couldn't be loaded to run the filter on it again.
    @State private var couldNotCheck = false
    @State private var showWords = false
    @State private var isNamingMissed = false
    @State private var missedName = ""
    @State private var missedCategory: ExperienceCategory?
    @State private var isAddingTag = false
    @State private var newTag = ""
    @FocusState private var focus: Field?

    private var tagging: PhotoTagging { model.tagging }
    private var record: PhotoTagRecord { tagging.record(for: photoKey) }
    private var stage: PhotoStage? { tagging.stage(of: photoKey) }
    /// A photo not read yet (or that failed) has nothing from exp. to show.
    private var seen: PhotoTraceRecord? { stage == .notRead ? nil : trace }

    var body: some View {
        Group {
            readingSection
            if record.verdict != .filterOut { experiencesSection }
            tagsSection
            notesSection
        }
        .listRowSeparatorTint(Color.separatorLine)
    }

    private func load() {
        trace = tagging.trace(for: photoKey)
        experiences = model.container.mainContext.experiences(inPhoto: photoKey)
    }

    // MARK: What exp. did, Keep or Filter out, words

    private var readingSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    if let stage {
                        Text(TagRules.title(stage: stage, found: foundCount))
                            .font(.rowTitle)
                            .foregroundStyle(Color.ink)
                            .accessibilityIdentifier("tagging.stage")
                        let reason = TagRules.reason(stage: stage, trace: trace, failure: failure)
                        if !reason.isEmpty {
                            Text(reason)
                                .font(.caption)
                                .foregroundStyle(Color.slate)
                        }
                    } else if couldNotCheck {
                        Text(TagRules.uncheckedTitle)
                            .font(.rowTitle)
                            .foregroundStyle(Color.ink)
                        Text(TagRules.uncheckedReason)
                            .font(.caption)
                            .foregroundStyle(Color.slate)
                    } else {
                        ProgressView().frame(maxWidth: .infinity, minHeight: 40)
                    }
                }
                .padding(.horizontal, 4)
                verdictPicker
            }
            .listRowInsets(EdgeInsets(top: 14, leading: 12, bottom: 12, trailing: 12))
            .onAppear { _ = KeyboardWatcher.shared }
            // On one row, not on the sections: a modifier on several sections runs once for each.
            // Again once the photo has been worked out, or a scan has read it.
            .task(id: stage) {
                load()
                guard trace == nil else { return }
                await tagging.rebuildTrace(for: photoKey)
                guard !Task.isCancelled else { return }
                load()
                couldNotCheck = stage == nil
            }

            if let words = seen?.words, TagRules.wordCount(words) > 0 {
                VStack(alignment: .leading, spacing: 0) {
                    Button { withAnimation(.snappy) { showWords.toggle() } } label: {
                        HStack(spacing: 8) {
                            Text("Words exp. read").foregroundStyle(Color.ink)
                            Spacer()
                            Text(TagRules.wordCount(words), format: .number)
                                .font(.body(15, relativeTo: .subheadline))
                                .foregroundStyle(Color.muted)
                            Image(systemName: "chevron.right")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(Color.disabledForeground)
                                .rotationEffect(.degrees(showWords ? 90 : 0))
                        }
                        .font(.bodyMedium)
                        .frame(minHeight: 48)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityValue(showWords ? "Expanded" : "Collapsed")
                    .accessibilityIdentifier("tagging.words")
                    if showWords {
                        Text(words.joined(separator: " · "))
                            .font(.bodySmall)
                            .lineSpacing(3)
                            .foregroundStyle(Color.slate)
                            .padding(.bottom, 14)
                            .textSelection(.enabled)
                    }
                }
                .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16))
            }
        } header: {
            HStack(spacing: 8) {
                SectionHeader("Photo tagging")
                Text("DEV")
                    .font(.body(10, weight: .semibold, relativeTo: .caption2))
                    .tracking(0.6)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.navy, in: .rect(cornerRadius: 6, style: .continuous))
            }
        }
    }

    /// At least one when the photo gave something that has since been removed.
    private var foundCount: Int { max(trace?.found.count ?? 0, experiences.count, 1) }

    private var failure: String? {
        stage == .failed ? tagging.failureReason(for: photoKey, provider: preferences.aiProvider) : nil
    }

    private var verdictPicker: some View {
        SegmentTray(background: .groupedBackground, label: "Should exp. read this photo?") {
            verdictSegment(.keep, title: "Keep", systemImage: "checkmark", tint: .cobalt)
            verdictSegment(.filterOut, title: "Filter out", systemImage: "nosign", tint: .alertOrange)
        }
    }

    private func verdictSegment(_ verdict: TagVerdict, title: String, systemImage: String, tint: Color) -> some View {
        SegmentButton(title: title, systemImage: systemImage, isSelected: record.verdict == verdict, tint: tint) {
            saveMissed()
            withAnimation(.snappy) {
                // The chosen one again clears the answer.
                tagging.edit(photoKey) { $0.verdict = $0.verdict == verdict ? nil : verdict }
            }
        }
        .accessibilityIdentifier("tagging.\(verdict.rawValue)")
    }

    // MARK: Experiences

    private var experiencesSection: some View {
        Section {
            ForEach(experiences) { experience in
                let correction = record.correction(for: experience.id)
                let isNotOne = correction != nil && correction?.now == nil
                FindRow(name: experience.name,
                        subtitle: correction.map { "exp. said \($0.was.label)" },
                        isStruck: isNotOne) {
                    CategoryMenu(name: experience.name,
                                 label: isNotOne ? "Not one" : experience.category.label,
                                 selected: isNotOne ? nil : experience.category,
                                 isChanged: correction != nil,
                                 offersNotAnExperience: true, isNotAnExperience: isNotOne) { category in
                        tagging.setCategory(category, of: experience, in: photoKey)
                    }
                }
            }
            ForEach(record.missed) { missed in
                FindRow(name: missed.name, subtitle: "Added by you") {
                    CategoryMenu(name: missed.name, label: missed.category?.label ?? "Category", selected: missed.category,
                                 isChanged: missed.category != nil) { category in
                        tagging.edit(photoKey) { record in
                            guard let index = record.missed.firstIndex(where: { $0.id == missed.id }) else { return }
                            record.missed[index].category = category
                        }
                    }
                }
                .swipeActions(edge: .trailing) {
                    Button("Delete", systemImage: "trash", role: .destructive) {
                        tagging.edit(photoKey) { $0.missed.removeAll { $0.id == missed.id } }
                    }
                }
            }
            if isNamingMissed {
                HStack(spacing: 12) {
                    TextField("Name on the sign", text: $missedName)
                        .font(.rowTitle)
                        .foregroundStyle(Color.ink)
                        .tint(.cobalt)
                        .submitLabel(.done)
                        .focused($focus, equals: .missedName)
                        .onSubmit(saveMissed)
                        .frame(minHeight: 44)
                        .accessibilityLabel("Name")
                        .accessibilityIdentifier("tagging.missedName")
                    CategoryMenu(name: "the new experience", label: missedCategory?.label ?? "Category",
                                 selected: missedCategory, isChanged: missedCategory != nil) { missedCategory = $0 }
                }
                .modifier(FindRowFrame())
                .background(RowAboveKeyboard(isTyping: focus == .missedName))
                // Under the whole row like the others, not only under the pill.
                .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
                .onAppear { focus = .missedName }
                .onChange(of: focus) { old, _ in if old == .missedName { saveMissed() } }
                .onDisappear(perform: saveMissed)
            }
            Button("Add one exp. missed") {
                saveMissed()
                isNamingMissed = true
                focus = .missedName
            }
            .font(.bodyMedium)
            .foregroundStyle(Color.cobalt)
            .accessibilityIdentifier("tagging.addMissed")
        } header: {
            SectionHeader("Experiences")
        }
    }

    /// Return, or leaving the field. An empty name drops the row.
    private func saveMissed() {
        guard isNamingMissed else { return }
        let name = missedName.trimmingCharacters(in: .whitespacesAndNewlines)
        let category = missedCategory
        isNamingMissed = false
        missedName = ""
        missedCategory = nil
        guard !name.isEmpty else { return }
        tagging.edit(photoKey) { $0.missed.append(MissedExperience(name: name, category: category)) }
    }

    // MARK: Tags

    private var expTags: [String] { TagRules.expTags(seen?.labels ?? []) }

    private var tagsSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 8) {
                FlowLayout(spacing: 8) {
                    if isAddingTag { newTagField } else { addTagButton }
                    ForEach(record.added, id: \.self) { tag in
                        TagCapsule(title: tag, style: .yours) {
                            tagging.edit(photoKey) { $0.added.removeAll { $0 == tag } }
                        }
                    }
                    ForEach(expTags, id: \.self) { tag in
                        TagCapsule(title: PhotoTagRecord.cleanTag(tag), style: record.removed.contains(tag) ? .removed : .exps) {
                            tagging.edit(photoKey) { $0.toggleExpTag(tag) }
                        }
                    }
                }
                if isAddingTag { suggestions }
            }
            .background(RowAboveKeyboard(isTyping: focus == .newTag))
            .listRowInsets(EdgeInsets(top: 10, leading: 12, bottom: 10, trailing: 12))
        } header: {
            SectionHeader("Tags")
        }
    }

    private var addTagButton: some View {
        Button {
            isAddingTag = true
            focus = .newTag
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "plus").font(.system(size: 12, weight: .bold))
                Text("Add tag").font(.body(14, weight: .semibold, relativeTo: .subheadline))
            }
            .foregroundStyle(.white)
            .padding(.leading, 10)
            .padding(.trailing, 13)
            .frame(minHeight: 34)
            .background(Color.cobalt, in: .capsule)
            .frame(minHeight: Metrics.minTapTarget)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("tagging.addTag")
    }

    private var newTagField: some View {
        TextField("New tag", text: $newTag)
            .font(.body(14, weight: .medium, relativeTo: .subheadline))
            .foregroundStyle(Color.ink)
            .textInputAutocapitalization(.never)
            .submitLabel(.done)
            .focused($focus, equals: .newTag)
            .onAppear { focus = .newTag }
            .onChange(of: focus) { old, new in
                guard old == .newTag, new != .newTag else { return }
                saveTag()
                isAddingTag = false
            }
            .onChange(of: newTag) { _, text in
                if text.count > PhotoTagRecord.maxTagLength { newTag = String(text.prefix(PhotoTagRecord.maxTagLength)) }
            }
            .onSubmit {
                // Return adds and stays open; an empty Return closes the field.
                if PhotoTagRecord.cleanTag(newTag).isEmpty {
                    isAddingTag = false
                } else {
                    saveTag()
                    focus = .newTag
                }
            }
            .padding(.horizontal, 12)
            .frame(width: 124)
            .frame(minHeight: 34)
            .overlay(Capsule().strokeBorder(Color.cobalt, lineWidth: 1.5))
            .frame(minHeight: Metrics.minTapTarget)
            .accessibilityIdentifier("tagging.newTag")
    }

    @ViewBuilder
    private var suggestions: some View {
        let tags = TagRules.suggestions(labels: seen?.labels ?? [], recent: tagging.recentTags, record: record)
        if !tags.isEmpty {
            Divider().overlay(Color.separatorLine)
            Text("Suggestions")
                .font(.captionSmall)
                .foregroundStyle(Color.muted)
                .padding(.horizontal, 4)
            FlowLayout(spacing: 8) {
                ForEach(tags, id: \.self) { tag in
                    TagCapsule(title: tag, style: .suggestion) {
                        tagging.edit(photoKey) { $0.addTag(tag, expTags: expTags) }
                    }
                }
            }
        }
    }

    private func saveTag() {
        let text = newTag
        newTag = ""
        tagging.edit(photoKey) { $0.addTag(text, expTags: expTags) }
    }

    // MARK: Notes

    private var notesSection: some View {
        Section {
            TextField("What should exp. have noticed, or ignored?", text: Binding(
                get: { record.notes },
                set: { text in tagging.edit(photoKey) { $0.notes = String(text.prefix(PhotoTagRecord.maxNotesLength)) } }
            ), axis: .vertical)
            .font(.bodyMedium)
            .foregroundStyle(Color.ink)
            .lineLimit(3...)
            .focused($focus, equals: .notes)
            .accessibilityLabel("Notes")
            .accessibilityIdentifier("tagging.notes")
        } header: {
            SectionHeader("Notes")
        } footer: {
            SectionFooter("Saved as you go, on this iPhone. A new category shows in the app right away; the rest is only for your export.")
        }
    }
}

// MARK: - Keyboard

/// Behind a row's content: while its field is being typed in, keeps the whole list row 16 pt above the keyboard, as it
/// grows too (tag suggestions). A row too tall to fit keeps its top, where the field is, in view. iOS by itself only
/// scrolls the text cursor clear of the keyboard, which cuts off the rest of the row.
private struct RowAboveKeyboard: UIViewRepresentable {
    let isTyping: Bool

    func makeUIView(context: Context) -> RowTracker { RowTracker() }
    func updateUIView(_ view: RowTracker, context: Context) { view.isTyping = isTyping }
}

/// Where the keyboard is. Watching from when the panel shows, because a row added while the keyboard is already up (from
/// Notes, say) may not be told.
private final class KeyboardWatcher: NSObject {
    static let shared = KeyboardWatcher()
    /// In screen coordinates; nil when the keyboard is down.
    private(set) var frame: CGRect?

    override private init() {
        super.init()
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(shown), name: UIResponder.keyboardWillShowNotification, object: nil)
        center.addObserver(self, selector: #selector(shown), name: UIResponder.keyboardDidShowNotification, object: nil)
        center.addObserver(self, selector: #selector(hidden), name: UIResponder.keyboardWillHideNotification, object: nil)
    }

    @objc private func shown(_ notification: Notification) {
        frame = notification.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect
    }

    @objc private func hidden() { frame = nil }
}

private final class RowTracker: UIView {
    private static let gap: CGFloat = 16

    var isTyping = false {
        didSet { if isTyping, !oldValue { scrollSoon() } }
    }

    init() {
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        _ = KeyboardWatcher.shared
        NotificationCenter.default.addObserver(self, selector: #selector(scrollSoon), name: UIResponder.keyboardDidShowNotification, object: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) isn't used") }

    override func layoutSubviews() {
        super.layoutSubviews()
        scrollSoon()  // The row changed size.
    }

    /// Once the list has laid out the change that caused this.
    @objc private func scrollSoon() {
        guard isTyping else { return }
        DispatchQueue.main.async { [weak self] in self?.scroll() }
    }

    private func scroll() {
        guard isTyping, let keyboard = KeyboardWatcher.shared.frame, let window,
              let cell = firstSuperview(of: UICollectionViewCell.self),
              let list = firstSuperview(of: UIScrollView.self), !list.isTracking else { return }
        let row = cell.convert(cell.bounds, to: window)
        let bottom = window.convert(keyboard, from: window.screen.coordinateSpace).minY - Self.gap
        let top = list.convert(list.bounds, to: window).minY + list.safeAreaInsets.top + Self.gap
        // Down until the bottom clears the keyboard, but never so far that the top goes under the navigation bar.
        let distance = min(max(row.maxY - bottom, 0), row.minY - top)
        guard abs(distance) > 1 else { return }
        let end = list.contentSize.height + list.adjustedContentInset.bottom - list.bounds.height
        let offset = min(list.contentOffset.y + distance, max(end, list.contentOffset.y))
        list.setContentOffset(CGPoint(x: list.contentOffset.x, y: offset), animated: true)
    }

    private func firstSuperview<View: UIView>(of type: View.Type) -> View? {
        var view = superview
        while let current = view {
            if let match = current as? View { return match }
            view = current.superview
        }
        return nil
    }
}

// MARK: - Pieces

private struct FindRowFrame: ViewModifier {
    func body(content: Content) -> some View {
        content
            .frame(minHeight: 60)
            .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 12))
    }
}

private struct FindRow<Pill: View>: View {
    let name: String
    var subtitle: String?
    var isStruck = false
    @ViewBuilder var pill: Pill

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(name)
                    .font(.rowTitle)
                    .strikethrough(isStruck)
                    .foregroundStyle(isStruck ? Color.muted : .ink)
                    .lineLimit(1)
                if let subtitle {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(Color.slate)
                }
            }
            Spacer(minLength: 0)
            pill
        }
        .modifier(FindRowFrame())
    }
}

/// The category pill: opens the 15 categories, and "Not an experience" for something exp. found.
private struct CategoryMenu: View {
    let name: String
    let label: String
    let selected: ExperienceCategory?
    /// Cobalt with white text once the person has said something.
    let isChanged: Bool
    var offersNotAnExperience = false
    var isNotAnExperience = false
    let pick: (ExperienceCategory?) -> Void

    var body: some View {
        Menu {
            ForEach(ExperienceCategory.allCases, id: \.self) { category in
                Toggle(category.label, isOn: Binding(get: { selected == category }, set: { _ in pick(category) }))
            }
            if offersNotAnExperience {
                Section {
                    Button(role: .destructive) { pick(nil) } label: {
                        if isNotAnExperience {
                            Label("Not an experience", systemImage: "checkmark")
                        } else {
                            Text("Not an experience")
                        }
                    }
                }
            }
        } label: {
            HStack(spacing: 4) {
                Text(label)
                    .font(.body(13, weight: .medium, relativeTo: .footnote))
                    .lineLimit(1)
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 9, weight: .semibold))
            }
            .foregroundStyle(isChanged ? .white : Color.cobalt)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(isChanged ? Color.cobalt : .tint, in: .capsule)
            .frame(minHeight: Metrics.minTapTarget)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .fixedSize()
        .accessibilityLabel("Category of \(name), \(label)")
        .accessibilityIdentifier("tagging.category")
    }
}

/// A 34 pt tag in a 44 pt target.
private struct TagCapsule: View {
    enum Style { case yours, exps, removed, suggestion }

    let title: String
    let style: Style
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Text(title)
                    .font(.body(14, weight: .medium, relativeTo: .subheadline))
                    .strikethrough(style == .removed)
                    .lineLimit(1)
                if style != .suggestion {
                    Image(systemName: style == .removed ? "arrow.uturn.backward" : "xmark")
                        .font(.system(size: 10, weight: .bold))
                }
            }
            .foregroundStyle(foreground)
            .padding(.leading, 13)
            .padding(.trailing, style == .suggestion ? 13 : 9)
            .frame(minHeight: 34)
            .background(background, in: .capsule)
            .overlay {
                if style == .removed {
                    Capsule().strokeBorder(Color.unselectedDot, style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                }
            }
            .frame(minHeight: Metrics.minTapTarget)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accessibilityLabel)
    }

    private var foreground: Color {
        switch style {
        case .yours: .white
        case .exps: .slateDeep
        case .removed: .muted
        case .suggestion: .slate
        }
    }

    private var background: Color {
        switch style {
        case .yours: .cobalt
        case .exps: .tint
        case .removed: .white
        case .suggestion: .groupedBackground
        }
    }

    private var accessibilityLabel: String {
        switch style {
        case .yours, .exps: "Remove \(title)"
        case .removed: "Put back \(title)"
        case .suggestion: "Add \(title)"
        }
    }
}

/// Two or more 44 pt segments in a rounded tray. `SegmentButton`s go inside.
struct SegmentTray<Content: View>: View {
    let background: Color
    let label: String
    @ViewBuilder var content: Content

    var body: some View {
        HStack(spacing: 3) { content }
            .padding(3)
            .background(background, in: .rect(cornerRadius: 15, style: .continuous))
            .accessibilityElement(children: .contain)
            .accessibilityLabel(label)
    }
}

struct SegmentButton: View {
    let title: String
    var systemImage: String?
    let isSelected: Bool
    var tint: Color = .ink
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                if let systemImage { Image(systemName: systemImage).font(.system(size: 14, weight: .bold)) }
                Text(title)
                    .font(.body(15, weight: .semibold, relativeTo: .subheadline))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .foregroundStyle(isSelected ? tint : .slate)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background {
                if isSelected {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(.white)
                        .shadow(color: Color.ink.opacity(0.14), radius: 1.5, y: 1)
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// Lays views out in lines, wrapping like text.
private struct FlowLayout: Layout {
    var spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(subviews, width: proposal.width ?? .infinity).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let origins = arrange(subviews, width: bounds.width).origins
        for (subview, origin) in zip(subviews, origins) {
            subview.place(at: CGPoint(x: bounds.minX + origin.x, y: bounds.minY + origin.y),
                          proposal: ProposedViewSize(width: bounds.width, height: nil))
        }
    }

    private func arrange(_ subviews: Subviews, width: CGFloat) -> (origins: [CGPoint], size: CGSize) {
        var origins: [CGPoint] = []
        var x: CGFloat = 0, y: CGFloat = 0, lineHeight: CGFloat = 0, widest: CGFloat = 0
        for subview in subviews {
            var size = subview.sizeThatFits(.unspecified)
            size.width = min(size.width, width)
            if x > 0, x + size.width > width {
                x = 0
                y += lineHeight
                lineHeight = 0
            }
            origins.append(CGPoint(x: x, y: y))
            widest = max(widest, x + size.width)
            x += size.width + spacing
            lineHeight = max(lineHeight, size.height)
        }
        return (origins, CGSize(width: width.isFinite ? width : widest, height: y + lineHeight))
    }
}
#endif
