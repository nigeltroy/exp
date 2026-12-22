import Photos
import SwiftUI

/// Settings › Couldn’t read: photos and shared items exp. tried 3 times and stopped on. Retry one or all; swipe to
/// Skip a photo or Delete a shared item.
struct FailedPhotosView: View {
    @Environment(PhotoScanner.self) private var scanner
    @Environment(AppModel.self) private var model
    @Environment(Preferences.self) private var preferences
    @Environment(UsageLedger.self) private var usage
    /// Plain values, not the SwiftData rows: a row can be deleted (Skip, a photo gone from the library) while a
    /// list cell still holds it.
    @State private var rows: [FailedPhotoItem] = []

    @State private var deleting: ShareInbox.Item?
    /// Opened from the Map's Review: Retry all on the left and Done on the right.
    var onDone: (() -> Void)?

    private var shares: [ShareInbox.Item] { model.failedShares }
    private var isEmpty: Bool { rows.isEmpty && shares.isEmpty }

    var body: some View {
        List {
            if !rows.isEmpty {
                Section {
                    ForEach(rows) { row in
                        FailedPhotoRow(
                            identifier: row.localIdentifier,
                            reason: row.reason,
                            isRetrying: scanner.retrying.contains(row.localIdentifier)
                        ) {
                            retry([row.localIdentifier])
                        }
                        // The row sets its own 72 pt height; the List adds no vertical inset.
                        .listRowInsets(.vertical, 0)
                        .swipeActions(edge: .trailing) {
                            Button("Skip") {
                                scanner.skipFailed(row.localIdentifier)
                                reload()
                            }
                            .tint(.slate)
                        }
                    }
                } header: {
                    VStack(alignment: .leading, spacing: 16) {
                        intro
                        if !shares.isEmpty { SectionHeader("Photos") }
                    }
                } footer: {
                    SectionFooter("Swipe left on a photo and tap Skip to stop trying it. Photos you delete from your library leave this list.")
                }
            }
            if !shares.isEmpty {
                Section {
                    ForEach(shares) { item in
                        FailedShareRow(
                            item: item,
                            reason: shareReason(item),
                            isRetrying: model.retryingShares.contains(item.id)
                        ) {
                            retryShares([item.id])
                        }
                        // The row sets its own 72 pt height; the List adds no vertical inset.
                        .listRowInsets(.vertical, 0)
                        .swipeActions(edge: .trailing) {
                            Button("Delete", role: .destructive) { deleting = item }
                        }
                    }
                } header: {
                    VStack(alignment: .leading, spacing: 16) {
                        if rows.isEmpty { intro }
                        SectionHeader("Shared with exp.")
                    }
                } footer: {
                    SectionFooter("Shared items stay until they’re read or you delete them. Swipe left to delete one.")
                }
            }
        }
        .overlay {
            if isEmpty {
                ContentUnavailableView(
                    "Nothing left to retry",
                    systemImage: "checkmark",
                    description: Text("Every photo has been read. New ones that fail 3 times show up here.")
                )
            }
        }
        .scrollContentBackground(.hidden)
        .background(Color.groupedBackground)
        .navigationTitle("Couldn’t read")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let onDone {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done", action: onDone)
                        .fontWeight(.semibold)
                        .tint(.cobalt)
                }
            }
            ToolbarItem(placement: onDone == nil ? .primaryAction : .topBarLeading) {
                Button("Retry all") {
                    guard !pausedAtLimit() else { return }
                    retry(rows.map(\.localIdentifier))
                    retryShares(shares.map(\.id))
                }
                .disabled(isEmpty || allRetrying)
                .tint(isEmpty ? Color(hex: 0x9AA0C4) : .cobalt)
                .accessibilityIdentifier("failed.retryAll")
            }
        }
        .confirmationDialog(
            deleting.map { "Delete this \(Self.noun(for: $0))?" } ?? "",
            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
            titleVisibility: .visible,
            presenting: deleting
        ) { item in
            Button("Delete", role: .destructive) { model.deleteShare(item) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("exp. may have the only copy. It’s removed for good.")
        }
        .onAppear {
            reload()
            model.refreshFailedShares()
        }
        .onChange(of: scanner.failedCount) { reload() }
    }

    private var intro: some View {
        Text("exp. tried these 3 times and stopped. Try again now, or leave them here.")
            .font(.body(15, relativeTo: .subheadline))
            .foregroundStyle(Color.slate)
            .textCase(nil)
            .padding(.bottom, 8)
    }

    private var allRetrying: Bool {
        rows.allSatisfy { scanner.retrying.contains($0.localIdentifier) }
            && shares.allSatisfy { model.retryingShares.contains($0.id) }
    }

    /// "Couldn’t open the link", or for a photo or text the provider that was asked.
    private func shareReason(_ item: ShareInbox.Item) -> String {
        if ShareInbox.kind(item) == .link { return "Couldn’t open the link" }
        let provider = DefaultsShareRecordStore().record(for: item.id).provider.flatMap(AIProvider.init(rawValue:))
            ?? preferences.aiProvider
        return "\(provider.displayName) didn’t answer"
    }

    /// "shared photo", "shared link" or "shared text".
    static func noun(for item: ShareInbox.Item) -> String {
        switch ShareInbox.kind(item) {
        case .photo: "shared photo"
        case .link: "shared link"
        case .text: "shared text"
        }
    }

    /// At the monthly limit nothing is sent: say so instead of trying (the pipeline refuses too).
    private func pausedAtLimit() -> Bool {
        guard let until = usage.pausedUntil(for: preferences.aiProvider) else { return false }
        let date = until.formatted(.dateTime.month(.wide).day())
        let limit = usage.monthlyLimit.map { Money.limit($0) + " " } ?? ""
        model.toast = ToastMessage(text: "Paused at your \(limit)limit. exp. carries on \(date), or raise the limit in Settings > Usage.")
        return true
    }

    private func retryShares(_ ids: [UUID]) {
        guard !pausedAtLimit() else { return }
        model.retryShares(ids) { [model] names in
            guard let names else { return }
            model.toast = ToastMessage(text: Self.toastText(names))
        }
    }

    private func reload() {
        // Photos deleted from the library already left (`refreshFailedCount`), so the list and the count agree.
        rows = scanner.failedPhotos().map {
            FailedPhotoItem(localIdentifier: $0.localIdentifier, reason: $0.failureReason(fallback: preferences.aiProvider))
        }
    }

    private func retry(_ identifiers: [String]) {
        guard !pausedAtLimit() else { return }
        scanner.retryNow(identifiers) { [model] _, result in
            // Every result, so a failed retry shows its new reason.
            reload()
            guard case .read(let names) = result else { return }
            model.toast = ToastMessage(text: Self.toastText(names))
        }
    }

    /// "Found 2 experiences: Hay, Corduroy Lounge" or "Read. Nothing to add."
    static func toastText(_ names: [String]) -> String {
        guard !names.isEmpty else { return "Read. Nothing to add." }
        let noun = names.count == 1 ? "experience" : "experiences"
        return "Found \(names.count) \(noun): \(names.formatted(.list(type: .and, width: .narrow)))"
    }
}

/// 48 pt thumbnail, "Screenshot, Dec 3", the reason in orange, and a Retry capsule (a spinner while retrying).
struct FailedPhotoItem: Identifiable, Equatable {
    var localIdentifier: String
    var reason: String
    var id: String { localIdentifier }
}

private struct FailedPhotoRow: View {
    let identifier: String
    let reason: String
    let isRetrying: Bool
    let onRetry: () -> Void
    @State private var thumbnail: UIImage?
    @State private var title = "Photo"

    var body: some View {
        HStack(spacing: 12) {
            Group {
                if let thumbnail {
                    Image(uiImage: thumbnail).resizable().scaledToFill()
                } else {
                    Color.missingPhotoBackground
                }
            }
            .frame(width: 48, height: 48)
            .clipShape(.rect(cornerRadius: 10, style: .continuous))
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.rowTitle)
                    .foregroundStyle(Color.ink)
                Text(isRetrying ? "Trying again…" : reason)
                    .font(.caption)
                    .foregroundStyle(isRetrying ? Color.slate : .alertOrange)
            }
            Spacer(minLength: 8)
            if isRetrying {
                ProgressView()
                    .frame(width: 70, height: 34)
            } else {
                Button("Retry", action: onRetry)
                    .font(.body(15, weight: .semibold, relativeTo: .subheadline))
                    .foregroundStyle(Color.cobalt)
                    .padding(.horizontal, 14)
                    .frame(height: 34)
                    .background(Color.tint, in: .capsule)
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("failed.retry")
            }
        }
        .padding(.vertical, 8)
        .frame(minHeight: 72)
        .task(id: identifier) {
            if let asset = PhotoLibraryImages.asset(identifier) {
                let kind = asset.mediaSubtypes.contains(.photoScreenshot) ? "Screenshot" : "Photo"
                let date = asset.creationDate.map { ", " + $0.formatted(.dateTime.month(.abbreviated).day()) } ?? ""
                title = kind + date
            }
            thumbnail = await PhotoLibraryImages.image(identifier, maxDimension: 144)
        }
    }
}

/// A shared photo's thumbnail or a link tile, "Shared photo, Dec 3", the reason, and Retry.
private struct FailedShareRow: View {
    let item: ShareInbox.Item
    let reason: String
    let isRetrying: Bool
    let onRetry: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Group {
                if let data = ShareInbox.imageData(for: item), let image = UIImage(data: data) {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    Image(systemName: ShareInbox.kind(item) == .link ? "link" : "text.quote")
                        .font(.system(size: 22, weight: .medium))
                        .foregroundStyle(Color.cobalt)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Color.tint)
                }
            }
            .frame(width: 48, height: 48)
            .clipShape(.rect(cornerRadius: 10, style: .continuous))
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("\(FailedPhotosView.noun(for: item).capitalizedFirst), \(item.createdAt.formatted(.dateTime.month(.abbreviated).day()))")
                    .font(.rowTitle)
                    .foregroundStyle(Color.ink)
                Text(isRetrying ? "Trying again…" : reason)
                    .font(.caption)
                    .foregroundStyle(isRetrying ? Color.slate : .alertOrange)
            }
            Spacer(minLength: 8)
            if isRetrying {
                ProgressView()
                    .frame(width: 70, height: 34)
            } else {
                Button("Retry", action: onRetry)
                    .font(.body(15, weight: .semibold, relativeTo: .subheadline))
                    .foregroundStyle(Color.cobalt)
                    .padding(.horizontal, 14)
                    .frame(height: 34)
                    .background(Color.tint, in: .capsule)
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("failed.share.retry")
            }
        }
        .padding(.vertical, 8)
        .frame(minHeight: 72)
    }
}

/// "3 photos", or "4 items" when shared items are among them.
enum FailedCount {
    static func label(photos: Int, shares: Int) -> String {
        let total = photos + shares
        if shares > 0 { return "\(total) \(total == 1 ? "item" : "items")" }
        return "\(total) \(total == 1 ? "photo" : "photos")"
    }
}
