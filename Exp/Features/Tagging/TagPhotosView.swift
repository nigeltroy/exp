#if DEBUG
import Photos
import SwiftUI
import UIKit

/// Settings › Developer › Tag photos: every photo in the scan range, newest first, with what exp. did with it and
/// what the person said about it. Opens one photo, marks several at once, and exports.
struct TagPhotosView: View {
    enum Filter: String, CaseIterable, Identifiable {
        case all = "All", skipped = "Skipped", nothingFound = "Nothing found", found = "Found", tagged = "Tagged"
        var id: String { rawValue }
    }

    /// The list One photo moves through, fixed when it opens so a change can't move the photo being looked at.
    struct OpenPhoto: Identifiable, Hashable {
        let id = UUID()
        let keys: [String]
        let index: Int
        static func == (lhs: OpenPhoto, rhs: OpenPhoto) -> Bool { lhs.id == rhs.id }
        func hash(into hasher: inout Hasher) { hasher.combine(id) }
    }

    @Environment(AppModel.self) private var model
    @Environment(Preferences.self) private var preferences
    @Environment(PermissionCenter.self) private var permissions
    @Environment(\.openURL) private var openURL

    /// Identifiers only, newest first; photos are loaded as their cells appear. Nil until read.
    @State private var library: [String]?
    @State private var filter: Filter = .all
    @State private var isSelecting = false
    @State private var picked: Set<String> = []
    /// While dragging across photos: where it began, what was picked then, and whether it picks or unpicks.
    @State private var drag: (start: Int, before: Set<String>, picks: Bool)?
    @State private var opened: OpenPhoto?
    @State private var showExport = false

    private static let columns = 3
    private static let gap: CGFloat = 3

    private var tagging: PhotoTagging { model.tagging }

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.white)
            .overlay(alignment: .bottom) { bottomBar }
            .navigationTitle(isSelecting ? "\(picked.count) selected" : "Tag photos")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.hidden, for: .tabBar)
            .toolbar {
                if permissions.photos.canScan, isSelecting || !shown.isEmpty {
                    ToolbarItem(placement: .primaryAction) {
                        Button(isSelecting ? "Done" : "Select") { setSelecting(!isSelecting) }
                            .tint(.cobalt)
                            .accessibilityIdentifier("tagPhotos.select")
                    }
                }
            }
            .navigationDestination(item: $opened) { PhotoTagPage(keys: $0.keys, startIndex: $0.index) }
            .sheet(isPresented: $showExport) { TagExportSheet() }
            .task(id: permissions.photos) { await load() }
    }

    private func load() async {
        guard permissions.photos.canScan else { return }
        // UI tests list the simulator's own photos, which are older than any scan range but "Everything". Not saved, so
        // other tests keep their range.
        let isUITest = UserDefaults.standard.bool(forKey: "uitest.seedTagging")
        let since = isUITest ? .distantPast
            : ScanStartPolicy.startDate(chosen: preferences.scanStartDate, access: permissions.photos)
        let keys = await Self.identifiers(since: since)
        guard !Task.isCancelled else { return }
        tagging.refreshStages()
        library = keys
        tagging.rebuildTraces(for: keys)
    }

    @concurrent
    private nonisolated static func identifiers(since: Date) async -> [String] {
        let assets = PhotoScanner.fetchAssets(since: since)
        var identifiers: [String] = []
        identifiers.reserveCapacity(assets.count)
        assets.enumerateObjects { asset, _, _ in identifiers.append(asset.localIdentifier) }
        return identifiers
    }

    // MARK: Lists

    private var shown: [String] { keys(for: filter) }

    private func keys(for filter: Filter) -> [String] {
        let library = library ?? []
        switch filter {
        case .all: return library
        case .skipped: return library.filter { tagging.stage(of: $0) == .skipped }
        case .nothingFound: return library.filter { tagging.stage(of: $0) == .nothingFound }
        case .found: return library.filter { tagging.stage(of: $0) == .found }
        case .tagged:
            let inLibrary = library.filter { tagging.entries[$0] != nil }
            // Shared pictures, and photos since deleted or out of reach, go last.
            let listed = Set(inLibrary)
            let others = tagging.entries.values.filter { !listed.contains($0.info.key) }
                .sorted { ($0.info.takenAt ?? .distantPast) > ($1.info.takenAt ?? .distantPast) }
            return inLibrary + others.map(\.info.key)
        }
    }

    @ViewBuilder
    private var content: some View {
        if !permissions.photos.canScan {
            VStack(spacing: 24) {
                EmptyStateView(systemImage: "magnifyingglass", title: "No photos to tag",
                               message: "exp. can’t see your photos. Allow access in iOS Settings to tag them.")
                Button("Open iOS Settings") { openURL(UIApplication.settingsURL) }
                    .buttonStyle(BarButtonStyle(foreground: .cobalt, background: .tint))
                    .padding(.horizontal, 48)
            }
        } else if library == nil {
            ProgressView()
        } else {
            VStack(spacing: 0) {
                chips
                if let progress = tagging.progress { SortingCard(progress: progress) }
                let keys = shown
                if keys.isEmpty, filter == .tagged {
                    EmptyStateView(systemImage: "checklist", title: "Nothing tagged yet",
                                   message: "Open any photo and correct what exp. got wrong. It shows up here, ready to export.")
                        .frame(maxHeight: .infinity)
                } else {
                    grid(keys)
                }
            }
        }
    }

    private var chips: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    ForEach(Filter.allCases) { item in
                        FilterChip(title: chipTitle(item), isSelected: filter == item) {
                            filter = item
                            picked = []
                        }
                        .accessibilityIdentifier("tagPhotos.filter.\(item)")
                        .id(item)
                    }
                }
                .padding(.horizontal, 16)
            }
            .scrollIndicators(.hidden)
            .onChange(of: filter) { withAnimation { proxy.scrollTo(filter) } }
        }
        .padding(.bottom, 6)
    }

    /// "Skipped 844". No count while photos are still being sorted into Skipped and Nothing found.
    private func chipTitle(_ item: Filter) -> String {
        if tagging.progress != nil, item == .skipped || item == .nothingFound { return item.rawValue }
        return "\(item.rawValue) \(keys(for: item).count.formatted(.number))"
    }

    // MARK: Grid

    private func grid(_ keys: [String]) -> some View {
        ScrollView {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Self.gap), count: Self.columns), spacing: Self.gap) {
                ForEach(Array(keys.enumerated()), id: \.element) { index, key in
                    Button {
                        if isSelecting {
                            picked.formSymmetricDifference([key])
                        } else {
                            opened = OpenPhoto(keys: keys, index: index)
                        }
                    } label: {
                        TagPhotoCell(photoKey: key, stage: tagging.stage(of: key), entry: tagging.entries[key],
                                     selection: isSelecting ? picked.contains(key) : nil)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("tagPhotos.photo")
                }
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { gridWidth = $0 }
            .gesture(HorizontalPan(isEnabled: isSelecting,
                                   onChanged: { start, now in dragged(from: start, to: now, keys: keys) },
                                   onEnded: { _ in drag = nil }))
            .padding(.bottom, 110)
        }
    }

    @State private var gridWidth: CGFloat = 0

    /// Picks (or unpicks) every photo between where the drag began and the finger, as in Photos.
    private func dragged(from start: CGPoint, to now: CGPoint, keys: [String]) {
        guard let current = TagGrid.index(at: now, width: gridWidth, columns: Self.columns, gap: Self.gap, count: keys.count) else { return }
        if drag == nil {
            guard let first = TagGrid.index(at: start, width: gridWidth, columns: Self.columns, gap: Self.gap, count: keys.count) else { return }
            drag = (first, picked, !picked.contains(keys[first]))
        }
        guard let drag else { return }
        let range = Set(keys[min(drag.start, current)...max(drag.start, current)])
        picked = drag.picks ? drag.before.union(range) : drag.before.subtracting(range)
    }

    private func setSelecting(_ selecting: Bool) {
        isSelecting = selecting
        picked = []
    }

    // MARK: Bottom bar

    @ViewBuilder
    private var bottomBar: some View {
        if isSelecting {
            HStack(spacing: 8) {
                Button { mark(.keep) } label: { Label("Keep", systemImage: "checkmark") }
                    .buttonStyle(BarButtonStyle(foreground: .cobalt, background: .tint))
                    .accessibilityIdentifier("tagPhotos.keep")
                Button { mark(.filterOut) } label: { Label("Filter out", systemImage: "nosign") }
                    .buttonStyle(BarButtonStyle(foreground: .alertOrange, background: Color(hex: 0xFFEDE5)))
                    .accessibilityIdentifier("tagPhotos.filterOut")
            }
            .disabled(picked.isEmpty)
            .padding(.horizontal, 8)
            .modifier(GlassBar(height: 60))
        } else if !tagging.entries.isEmpty, permissions.photos.canScan, library != nil {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("\(tagging.entries.count) tagged")
                        .font(.body(15, weight: .semibold, relativeTo: .subheadline))
                        .foregroundStyle(Color.ink)
                    Text(tagging.notShared == 0 ? "All shared" : "\(tagging.notShared) not shared yet")
                        .font(.caption)
                        .foregroundStyle(Color.slate)
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("tagPhotos.summary")
                Spacer(minLength: 0)
                Button { showExport = true } label: { Label("Export", systemImage: "square.and.arrow.up") }
                    .buttonStyle(BarButtonStyle(foreground: .white, background: .cobalt, fills: false))
                    .accessibilityIdentifier("tagPhotos.export")
            }
            .padding(.leading, 20)
            .padding(.trailing, 8)
            .modifier(GlassBar(height: 60))
        }
    }

    private func mark(_ verdict: TagVerdict) {
        let count = picked.count
        let undo = tagging.setVerdict(verdict, for: picked)
        setSelecting(false)
        let answer = verdict == .keep ? "Keep" : "Filter out"
        model.toast = ToastMessage(text: "\(count) \(count == 1 ? "photo" : "photos") marked \(answer).", undo: { undo() },
                                   duration: .seconds(5), plainUndo: true)
    }
}

/// Where a point falls in a grid of square cells.
nonisolated enum TagGrid {
    static func index(at point: CGPoint, width: CGFloat, columns: Int, gap: CGFloat, count: Int) -> Int? {
        guard count > 0, width > 0 else { return nil }
        let step = (width + gap) / CGFloat(columns)
        let column = min(max(Int(point.x / step), 0), columns - 1)
        let row = max(Int(point.y / step), 0)
        return min(row * columns + column, count - 1)
    }
}

// MARK: - Cells

private struct TagPhotoCell: View {
    let photoKey: String
    let stage: PhotoStage?
    let entry: PhotoTagging.Entry?
    /// Nil when not selecting.
    let selection: Bool?
    @State private var info: PhotoInfo?

    private var isFilteredOut: Bool { entry?.record.verdict == .filterOut }

    var body: some View {
        TagThumbnail(photoKey: photoKey, info: $info)
            .opacity(opacity)
            .overlay(alignment: .bottomLeading) {
                if let glyph = stageGlyph {
                    badge(glyph, fill: Color.ink.opacity(0.62))
                }
            }
            .overlay(alignment: .topTrailing) {
                if let selection {
                    if selection {
                        badge("checkmark", fill: .cobalt, ring: true)
                    } else {
                        Circle()
                            .fill(Color.ink.opacity(0.25))
                            .strokeBorder(.white, lineWidth: 1.8)
                            .frame(width: 24, height: 24)
                            .padding(6)
                    }
                } else if entry != nil {
                    badge(isFilteredOut ? "xmark" : "checkmark", fill: isFilteredOut ? .alertOrange : .cobalt, ring: true)
                }
            }
            .contentShape(.rect)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(accessibilityLabel)
            .accessibilityAddTraits(selection == true ? [.isButton, .isSelected] : .isButton)
    }

    private var opacity: Double {
        if let selection { return selection ? 0.7 : 1 }
        return isFilteredOut ? 0.45 : 1
    }

    /// Not read yet and Couldn’t read have none.
    private var stageGlyph: String? {
        switch stage {
        case .found: "mappin"
        case .nothingFound: "magnifyingglass"
        case .skipped: "eye.slash"
        case .failed, .notRead, nil: nil
        }
    }

    private func badge(_ systemImage: String, fill: Color, ring: Bool = false) -> some View {
        Image(systemName: systemImage)
            .font(.system(size: 12, weight: .bold))
            .foregroundStyle(.white)
            .frame(width: 24, height: 24)
            .background(fill, in: .circle)
            .overlay { if ring { Circle().inset(by: -1.5).stroke(.white, lineWidth: 1.5) } }
            .padding(6)
    }

    /// "Photo, March 12, skipped, filter out"
    private var accessibilityLabel: String {
        var parts = [(info ?? entry?.info)?.kind.title ?? "Photo"]
        if let date = (info ?? entry?.info)?.takenAt { parts.append(PhotoInfo.day(date, month: .wide)) }
        switch stage {
        case .found: parts.append("found")
        case .nothingFound: parts.append("nothing found")
        case .skipped: parts.append("skipped")
        case .failed: parts.append("couldn’t read")
        case .notRead: parts.append("not read yet")
        case nil: break  // Still being checked, or it couldn’t be.
        }
        if let entry { parts.append(entry.record.verdict == .filterOut ? "filter out" : "tagged") }
        return parts.joined(separator: ", ")
    }
}

/// A square thumbnail from the library, asked for while the cell is on screen; a shared picture's saved copy; or the
/// missing-photo placeholder.
private struct TagThumbnail: View {
    let photoKey: String
    @Binding var info: PhotoInfo?
    @Environment(AppModel.self) private var model
    @State private var image: UIImage?
    @State private var isMissing = false
    @State private var request: PHImageRequestID?

    var body: some View {
        Color.missingPhotoBackground
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                } else if isMissing {
                    MissingPhotoPlaceholder(style: .medium, cornerRadius: 0)
                }
            }
            .clipped()
            .onAppear(perform: load)
            .onDisappear {
                if let request { PHImageManager.default().cancelImageRequest(request) }
                request = nil
            }
    }

    private func load() {
        guard image == nil else { return }
        info = model.tagging.info(for: photoKey)
        guard let asset = PhotoLibraryImages.asset(photoKey) else {
            image = model.tagging.savedThumbnail(for: photoKey).flatMap(UIImage.init(data:))
            isMissing = image == nil
            return
        }
        let options = PHImageRequestOptions()
        options.deliveryMode = .opportunistic
        options.resizeMode = .fast
        options.isNetworkAccessAllowed = true
        request = PHImageManager.default().requestImage(
            for: asset, targetSize: CGSize(width: 400, height: 400), contentMode: .aspectFill, options: options
        ) { result, _ in
            // Called on the main thread, first with a quick version.
            MainActor.assumeIsolated { if let result { image = result } }
        }
    }
}

/// "Checking what was skipped", while photos read before the mode was on are filtered again.
private struct SortingCard: View {
    let progress: PhotoTagging.Progress

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Checking what was skipped")
                    .font(.body(14, weight: .semibold, relativeTo: .subheadline))
                    .foregroundStyle(Color.ink)
                Spacer()
                Text("\(progress.done.formatted(.number)) of \(progress.total.formatted(.number))")
                    .font(.bodySmall)
                    .foregroundStyle(Color.muted)
            }
            ProgressBar(value: Double(progress.done) / Double(max(progress.total, 1)), height: 6)
                .padding(.top, 10)
            Text("Runs the filter again on this iPhone. Free, and you can start tagging now.")
                .font(.caption)
                .foregroundStyle(Color.muted)
                .padding(.top, 8)
        }
        .padding(.vertical, 12)
        .padding(.horizontal, 16)
        .background(Color.groupedBackground, in: .rect(cornerRadius: Radius.tile, style: .continuous))
        .padding(.horizontal, 16)
        .padding(.bottom, 12)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Bars and gestures

/// A floating glass capsule near the bottom edge.
struct GlassBar: ViewModifier {
    let height: CGFloat

    func body(content: Content) -> some View {
        content
            .frame(maxWidth: .infinity, minHeight: height)
            .glassEffect(.regular, in: .capsule)
            .padding(.horizontal, 20)
            .padding(.bottom, 26)
            // 26 pt from the screen's bottom edge, not from above the home indicator.
            .frame(maxHeight: .infinity, alignment: .bottom)
            .ignoresSafeArea(.container, edges: .bottom)
    }
}

/// 44 pt capsule button for the glass bars.
struct BarButtonStyle: ButtonStyle {
    let foreground: Color
    let background: Color
    var fills = true
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body(16, weight: .semibold, relativeTo: .callout))
            .lineLimit(1)
            .foregroundStyle(foreground)
            .padding(.horizontal, 18)
            .frame(maxWidth: fills ? .infinity : nil, minHeight: 44)
            .background(background, in: .capsule)
            .opacity(!isEnabled ? 0.4 : configuration.isPressed ? 0.7 : 1)
            .contentShape(.capsule)
    }
}

/// A sideways drag that leaves up-and-down drags to the scroll view around it.
struct HorizontalPan: UIGestureRecognizerRepresentable {
    var isEnabled = true
    /// Where the drag began and where it is, in the view's own coordinates.
    var onChanged: (CGPoint, CGPoint) -> Void = { _, _ in }
    /// The distance dragged sideways.
    var onEnded: (CGFloat) -> Void = { _ in }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var start: CGPoint = .zero

        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let pan = recognizer as? UIPanGestureRecognizer else { return false }
            let velocity = pan.velocity(in: pan.view)
            return abs(velocity.x) > abs(velocity.y)
        }

        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            other is UIPanGestureRecognizer
        }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let recognizer = UIPanGestureRecognizer()
        recognizer.maximumNumberOfTouches = 1
        recognizer.delegate = context.coordinator
        recognizer.isEnabled = isEnabled
        return recognizer
    }

    func updateUIGestureRecognizer(_ recognizer: UIPanGestureRecognizer, context: Context) {
        recognizer.isEnabled = isEnabled
    }

    func handleUIGestureRecognizerAction(_ recognizer: UIPanGestureRecognizer, context: Context) {
        let now = context.converter.localLocation
        switch recognizer.state {
        case .began:
            // The finger moved a little before the drag was recognised.
            let moved = recognizer.translation(in: recognizer.view)
            context.coordinator.start = CGPoint(x: now.x - moved.x, y: now.y - moved.y)
            onChanged(context.coordinator.start, now)
        case .changed:
            onChanged(context.coordinator.start, now)
        case .ended:
            onEnded(recognizer.translation(in: recognizer.view).x)
        case .cancelled, .failed:
            onEnded(0)
        default:
            break
        }
    }
}
#endif
