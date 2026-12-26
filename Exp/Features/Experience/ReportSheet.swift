import SwiftData
import SwiftUI

/// "Report an issue": what's wrong, optional details, and whether to remove the experience. The report is kept
/// on this iPhone (`ExperienceReport`).
struct ReportSheet: View {
    let experience: Experience
    /// Called after Send, with whether the experience was removed (the caller pops back to its list).
    var onSent: (_ removed: Bool) -> Void = { _ in }

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(AppModel.self) private var model
    @Environment(Preferences.self) private var preferences
    @State private var reason: ReportReason?
    @State private var details = ""
    @State private var remove = false

    var body: some View {
        NavigationStack {
            List {
                Section { summary }
                Section {
                    ForEach(ReportReason.options(for: experience.category)) { option in
                        Button {
                            reason = option
                            remove = option.removesByDefault
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(option.title(for: experience.category))
                                        .font(.bodyMedium)
                                        .foregroundStyle(Color.ink)
                                    if let subtitle = option.subtitle(for: experience.category) {
                                        Text(subtitle)
                                            .font(.captionSmall)
                                            .foregroundStyle(Color.muted)
                                    }
                                }
                                Spacer()
                                if reason == option {
                                    Image(systemName: "checkmark")
                                        .font(.system(size: 18, weight: .semibold))
                                        .foregroundStyle(Color.cobalt)
                                }
                            }
                            .padding(.vertical, 8)
                            .frame(minHeight: 48)
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        // The row sets its own 48 pt height; the List adds no vertical inset.
                        .listRowInsets(.vertical, 0)
                        .accessibilityAddTraits(reason == option ? [.isSelected] : [])
                        .accessibilityIdentifier("report.reason.\(option.rawValue)")
                    }
                } header: {
                    SectionHeader("What’s wrong?")
                }
                Section {
                    ZStack(alignment: .topLeading) {
                        if details.isEmpty {
                            Text((reason ?? .other).detailsPlaceholder)
                                .font(.bodyMedium)
                                .foregroundStyle(Color.muted)
                                .padding(.top, 8)
                                .padding(.leading, 5)
                                .allowsHitTesting(false)
                        }
                        TextEditor(text: $details)
                            .font(.bodyMedium)
                            .frame(minHeight: 72)
                            .scrollContentBackground(.hidden)
                            .onChange(of: details) { _, value in
                                if value.count > ReportReason.maxDetailsLength {
                                    details = String(value.prefix(ReportReason.maxDetailsLength))
                                }
                            }
                            .accessibilityIdentifier("report.details")
                    }
                    HStack {
                        Spacer()
                        Text("\(details.count)/\(ReportReason.maxDetailsLength)")
                            .font(.captionSmall)
                            .foregroundStyle(Color.muted)
                    }
                    .listRowSeparator(.hidden)
                } header: {
                    SectionHeader("Details")
                }
                Section {
                    Toggle(isOn: $remove) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Remove from exp.").font(.bodyMedium).foregroundStyle(Color.ink)
                            Text(experience.category.hasPlace ? "Takes it off your map and To-do" : "Takes it off To-do").font(.captionSmall).foregroundStyle(Color.muted)
                        }
                    }
                    .tint(.cobalt)
                    .accessibilityIdentifier("report.remove")
                } footer: {
                    SectionFooter("Reports are saved on this iPhone with the photo, so exp. can learn which photos to skip. Nothing is sent anywhere.")
                }
            }
            // Reasons are 48 pt rows; the List's own minimum (52 pt) would make them taller.
            .environment(\.defaultMinListRowHeight, 48)
            .scrollContentBackground(.hidden)
            .background(Color.groupedBackground)
            .navigationTitle("Report an issue")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Send") { send() }
                        .fontWeight(.semibold)
                        .disabled(reason == nil)
                        .tint(reason == nil ? Color(hex: 0xB8BCD6) : .cobalt)
                        .accessibilityIdentifier("report.send")
                }
            }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
    }

    private var summary: some View {
        HStack(spacing: 12) {
            Group {
                if let data = experience.thumbnail, let image = UIImage(data: data) {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    CategoryDot(category: experience.category, size: 44)
                }
            }
            .frame(width: 44, height: 44)
            .clipShape(.rect(cornerRadius: 10, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(experience.name).font(.rowTitle).foregroundStyle(Color.ink)
                Text(summaryLine).font(.caption).foregroundStyle(Color.slate)
            }
        }
        .accessibilityElement(children: .combine)
    }

    /// "Restaurant · From a photo, Dec 20"
    private var summaryLine: String {
        "\(experience.category.label) · \(experience.source.fromLabel.capitalizedFirst), \(experience.createdAt.formatted(.dateTime.month(.abbreviated).day()))"
    }

    private func send() {
        guard let reason else { return }
        let report = ExperienceReport(
            experienceID: experience.id,
            photoLocalIdentifier: experience.sourceAssetID,
            reason: reason,
            details: details.trimmingCharacters(in: .whitespacesAndNewlines),
            // Older experiences don't record who read them: the provider chosen now is the best guess.
            provider: experience.foundBy ?? preferences.aiProvider.rawValue,
            removed: remove,
            thumbnail: ExperienceReport.smallThumbnail(from: experience.thumbnail),
            experienceName: experience.name,
            sharedImageID: experience.sharedImageID
        )
        context.insert(report)
        if remove {
            let name = experience.name
            let snapshot = ExperienceSnapshot(experience)
            // A rescan of the same photo won't add it again.
            let removed = experience.removedFind
            RemovedFindStore().remember(removed)
            context.delete(experience)
            try? context.save()
            model.toast = ToastMessage(text: "Thanks. \(name) was removed.") { [context, model] in
                // Undo: the experience comes back and the report is forgotten.
                context.insert(snapshot.restore())
                context.delete(report)
                RemovedFindStore().forget(removed)
                try? context.save()
                Task { await model.refreshPlans() }
            }
        } else {
            try? context.save()
            model.toast = ToastMessage(text: "Thanks for the report.")
        }
        Task { await model.refreshPlans() }
        dismiss()
        onSent(remove)
    }
}

/// Everything stored on an experience, so a removal can be undone.
struct ExperienceSnapshot {
    private let values: Experience.StoredValues

    init(_ experience: Experience) { values = experience.storedValues }

    func restore() -> Experience { Experience(restoring: values) }
}

extension Experience {
    struct StoredValues {
        var id: UUID, name: String, summary: String, categoryRaw: String, address: String?
        var latitude: Double?, longitude: Double?, openingHours: String?, eventDate: Date?, sourceRaw: String
        var sourceAssetID: String?, moreSourceAssetIDs: [String], sourceURL: URL?, thumbnail: Data?
        var placeID: String?, featurePrint: Data?, createdAt: Date, isDone: Bool, doneAt: Date?
        var sharedImageID: String?, foundBy: String?, kindRaw: String
    }

    var storedValues: StoredValues {
        StoredValues(id: id, name: name, summary: summary, categoryRaw: categoryRaw, address: address,
                     latitude: latitude, longitude: longitude, openingHours: openingHours, eventDate: eventDate,
                     sourceRaw: sourceRaw, sourceAssetID: sourceAssetID, moreSourceAssetIDs: moreSourceAssetIDs,
                     sourceURL: sourceURL, thumbnail: thumbnail, placeID: placeID, featurePrint: featurePrint,
                     createdAt: createdAt, isDone: isDone, doneAt: doneAt, sharedImageID: sharedImageID, foundBy: foundBy,
                     kindRaw: kindRaw)
    }

    convenience init(restoring values: StoredValues) {
        self.init(name: values.name, summary: values.summary, category: ExperienceCategory(stored: values.categoryRaw),
                  source: ExperienceSource(rawValue: values.sourceRaw) ?? .shared)
        id = values.id
        categoryRaw = values.categoryRaw
        address = values.address
        latitude = values.latitude
        longitude = values.longitude
        openingHours = values.openingHours
        eventDate = values.eventDate
        sourceAssetID = values.sourceAssetID
        moreSourceAssetIDs = values.moreSourceAssetIDs
        sourceURL = values.sourceURL
        thumbnail = values.thumbnail
        placeID = values.placeID
        featurePrint = values.featurePrint
        createdAt = values.createdAt
        isDone = values.isDone
        doneAt = values.doneAt
        sharedImageID = values.sharedImageID
        foundBy = values.foundBy
        kindRaw = values.kindRaw
    }
}
