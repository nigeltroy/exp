#if DEBUG
import SwiftData
import SwiftUI
import UIKit

/// "Export for Claude": which tagged photos to share, what else goes in the file, and the share sheet. Photos count as
/// shared only when iOS says the share finished.
struct TagExportSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var exporter = TagExporter()
    @State private var onlyUnshared = true
    @State private var includesReports = true
    @State private var includesLocation = false
    @State private var sources: [TagExportSource] = []
    @State private var reportCount = 0

    private var tagging: PhotoTagging { model.tagging }

    private var isPreparing: Bool {
        if case .preparing = exporter.state { true } else { false }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    SegmentTray(background: .border, label: "Which photos") {
                        SegmentButton(title: "Not shared yet (\(tagging.notShared))", isSelected: onlyUnshared) { onlyUnshared = true }
                            .disabled(tagging.notShared == 0)
                        SegmentButton(title: "All tagged (\(tagging.entries.count))", isSelected: !onlyUnshared) { onlyUnshared = false }
                            .accessibilityIdentifier("export.all")
                    }
                    preview.padding(.top, 16)
                    SectionHeader("Also include")
                        .padding(.horizontal, 16)
                        .padding(.top, 22)
                        .padding(.bottom, 8)
                    options
                    SectionFooter("The file holds the photos themselves, with any faces or documents in them, plus your tags and notes and what exp. read. Anyone you share it with can open it.")
                        .padding(.horizontal, 16)
                        .padding(.top, 8)
                    warning
                }
                .disabled(isPreparing)
                .padding(.horizontal, 16)
                .padding(.top, 14)
                .padding(.bottom, 24)
            }
            .background(Color.groupedBackground)
            .safeAreaInset(edge: .bottom) { buttons }
            .navigationTitle("Export for Claude")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .interactiveDismissDisabled(isPreparing)
        .onAppear {
            onlyUnshared = tagging.notShared > 0
            reportCount = (try? model.container.mainContext.fetchCount(FetchDescriptor<ExperienceReport>())) ?? 0
            reload()
        }
        .onChange(of: onlyUnshared) { reset() }
        .onChange(of: includesReports) { reset() }
        .onChange(of: includesLocation) { reset() }
        .onDisappear { exporter.cancel() }
    }

    private func reload() {
        sources = tagging.exportSources(onlyUnshared: onlyUnshared, reports: includesReports, context: model.container.mainContext)
    }

    /// Another choice: what was prepared no longer matches.
    private func reset() {
        exporter.cancel()
        reload()
    }

    // MARK: Contents

    private var preview: some View {
        VStack(alignment: .leading, spacing: 10) {
            ScrollView(.horizontal) {
                LazyHStack(spacing: 8) {
                    ForEach(sources, id: \.info.key) { source in
                        SourcePhotoImage(photo: SourcePhoto(assetID: source.savedCopy == nil ? source.info.key : nil,
                                                            thumbnail: source.savedCopy, groupID: source.info.key),
                                         placeholderStyle: .small)
                            .frame(width: 64, height: 64)
                            .clipShape(.rect(cornerRadius: Radius.iconTile, style: .continuous))
                    }
                }
                .padding(.horizontal, 16)
            }
            .scrollIndicators(.hidden)
            .frame(height: 64)
            .accessibilityHidden(true)
            Text(TagExportText.size(photos: sources.count))
                .font(.caption)
                .foregroundStyle(Color.slate)
                .padding(.horizontal, 16)
                .accessibilityIdentifier("export.size")
        }
        .padding(.vertical, 14)
        .background(.white, in: .rect(cornerRadius: Radius.card, style: .continuous))
    }

    private var options: some View {
        VStack(spacing: 0) {
            if reportCount > 0 {
                option("Reported issues", "\(reportCount) \(reportCount == 1 ? "report, with its photo" : "reports, with their photos")",
                       isOn: $includesReports)
                Divider().overlay(Color.separatorLine)
            }
            option("Where photos were taken", "Helps fix wrong places on the map", isOn: $includesLocation)
                .accessibilityIdentifier("export.location")
        }
        .background(.white, in: .rect(cornerRadius: Radius.card, style: .continuous))
    }

    private func option(_ title: String, _ subtitle: String, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.bodyMedium).foregroundStyle(Color.ink)
                Text(subtitle).font(.captionSmall).foregroundStyle(Color.muted)
            }
        }
        .tint(.cobalt)
        .padding(.vertical, 8)
        .padding(.horizontal, 16)
        .frame(minHeight: 60)
    }

    @ViewBuilder
    private var warning: some View {
        switch exporter.state {
        case .missingPhotos(let count):
            warningCard("\(count) \(count == 1 ? "photo" : "photos") couldn’t download from iCloud.",
                        "Try again on Wi-Fi, or share without \(count == 1 ? "its picture" : "their pictures").")
        case .failed:
            warningCard("The file couldn’t be made.", "Check there’s free space on this iPhone and try again.")
        case .ready, .preparing:
            EmptyView()
        }
    }

    private func warningCard(_ title: String, _ message: String) -> some View {
        HStack(spacing: 12) {
            IconTile(systemImage: "exclamationmark.triangle", background: Color(hex: 0xFFEDE5), foreground: .alertOrange)
            Text("\(Text(title).font(.body(14, weight: .semibold, relativeTo: .subheadline)).foregroundStyle(Color.ink)) \(message)")
                .font(.bodySmall)
                .foregroundStyle(Color.slate)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 12)
        .padding(.horizontal, 16)
        .background(.white, in: .rect(cornerRadius: Radius.card, style: .continuous))
        .padding(.top, 16)
        .accessibilityElement(children: .combine)
    }

    // MARK: Buttons

    private var buttons: some View {
        VStack(spacing: 0) {
            switch exporter.state {
            case .ready:
                Button(action: share) { Label("Share", systemImage: "square.and.arrow.up") }
                    .buttonStyle(.primary)
                    .disabled(sources.isEmpty)
                    .accessibilityIdentifier("export.share")
            case .preparing(let done, let total):
                Text("Preparing \(done) of \(total)")
                    .font(.body(16, weight: .semibold, relativeTo: .headline))
                    .foregroundStyle(Color.navy)
                    .frame(maxWidth: .infinity, minHeight: Metrics.primaryButtonHeight)
                    .background {
                        GeometryReader { proxy in
                            Color(hex: 0xC9D1FF)
                                .frame(width: proxy.size.width * Double(done) / Double(max(total, 1)))
                        }
                        .background(Color.tintStrong)
                    }
                    .clipShape(.capsule)
                    .accessibilityAddTraits(.updatesFrequently)
            case .failed:
                Button("Try again", action: share).buttonStyle(.primary)
            case .missingPhotos:
                Button("Try again") { exporter.retryMissing() }.buttonStyle(.primary)
                Button("Share without them") { exporter.shareWithoutMissing() }.buttonStyle(.secondary)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 8)
        .background(Color.groupedBackground)
    }

    private func share() {
        // Edits after this moment aren't in the file.
        let date = Date.now
        let keys = sources.map(\.info.key).filter { tagging.entries[$0] != nil }
        exporter.start(sources, includesLocation: includesLocation) { url in
            ShareSheet.present(url) { completed in
                exporter.removeFiles()
                guard completed else { return }  // Back to Export, nothing changed.
                tagging.markShared(keys, at: date)
                model.toast = ToastMessage(text: "Shared \(keys.count) tagged \(keys.count == 1 ? "photo" : "photos").")
                dismiss()
            }
        }
    }
}

/// iOS's share sheet. `ShareLink` doesn't say whether the share finished; this does.
@MainActor
enum ShareSheet {
    static func present(_ url: URL, onClose: @escaping (Bool) -> Void) {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first { $0.activationState == .foregroundActive }
        guard var top = scene?.keyWindow?.rootViewController else { return onClose(false) }
        while let presented = top.presentedViewController { top = presented }
        let sheet = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        sheet.completionWithItemsHandler = { activity, completed, _, _ in
            // Backing out of one app's screen keeps the share sheet open: it's called again when that closes.
            guard completed || activity == nil else { return }
            onClose(completed)
        }
        sheet.popoverPresentationController?.sourceView = top.view
        top.present(sheet, animated: true)
    }
}
#endif
