import SwiftUI

/// Settings › Reading photos › How far back. Only further back: shorter ranges are already read.
struct LookbackView: View {
    @Environment(Preferences.self) private var preferences
    @Environment(PhotoScanner.self) private var scanner
    @Environment(UsageLedger.self) private var usage
    /// Photos in the library since each range's start.
    @State private var counts: [ScanRange: Int] = [:]
    @State private var confirming: ScanRange?

    var body: some View {
        List {
            Section {
                ForEach(ScanRange.allCases) { range in
                    row(range)
                }
            } footer: {
                SectionFooter("exp. only goes further back from here; photos it has read stay on your map. Going back reads more photos, which takes a while, and with Claude, Gemini or OpenAI it’s billed to your key.")
            }
        }
        .scrollContentBackground(.hidden)
        .background(Color.groupedBackground)
        .navigationTitle("How far back")
        .navigationBarTitleDisplayMode(.inline)
        .task { await loadCounts() }
        .alert(
            confirming?.goBackTitle.appending("?") ?? "",
            isPresented: Binding(get: { confirming != nil }, set: { if !$0 { confirming = nil } }),
            presenting: confirming
        ) { range in
            // No .defaultAction: its filled style put cobalt text on a system-blue fill.
            Button(range.goBackTitle) { goBack(to: range) }
            Button("Cancel", role: .cancel) {}
        } message: { range in
            Text(confirmMessage(for: range))
        }
    }

    private func row(_ range: ScanRange) -> some View {
        let current = preferences.scanRange
        let isCurrent = range == current
        let isRead = range < current
        return Button {
            confirming = range
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(range.label)
                        .font(.bodyMedium)
                        .foregroundStyle(Color.ink)
                    Text(subtitle(for: range))
                        .font(.captionSmall)
                        .foregroundStyle(Color.muted)
                }
                Spacer()
                if isCurrent {
                    Image(systemName: "checkmark")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(Color.cobalt)
                }
            }
            .padding(.vertical, 8)
            .frame(minHeight: 60)
            .contentShape(.rect)
        }
        // Disabled rows aren't faded by the style: the current one is full strength, read ones 45%.
        .buttonStyle(UnfadedRowButtonStyle())
        // Until the counts are in, the alert would say "about 0 more photos".
        .disabled(isRead || isCurrent || counts[range] == nil)
        .opacity(isRead ? 0.45 : 1)
        // The row sets its own 60 pt height; the List adds no vertical inset.
        .listRowInsets(.vertical, 0)
        .accessibilityAddTraits(isCurrent ? [.isSelected] : [])
        .accessibilityIdentifier("lookback.row.\(range.rawValue)")
    }

    private func subtitle(for range: ScanRange) -> String {
        let current = preferences.scanRange
        if range < current { return "Already read" }
        if range == current {
            return counts[range].map { "Now · \(ScanEstimate.count($0)) photos" } ?? "Now"
        }
        return more(for: range).map { "About \(ScanEstimate.count($0)) more photos" } ?? " "
    }

    /// Photos between the current start and the new one.
    private func more(for range: ScanRange) -> Int? {
        guard let total = counts[range], let now = counts[preferences.scanRange] else { return nil }
        return max(0, total - now)
    }

    /// "exp. reads about 1,200 more photos, newest first. That takes about 25 min, and it keeps going in the background."
    /// With a paid provider it adds the cost, and the limit when the cost goes past what's left of it.
    private func confirmMessage(for range: ScanRange) -> String {
        let photos = more(for: range) ?? 0
        let provider = preferences.aiProvider
        return ScanEstimate.goBackMessage(
            photos: photos,
            provider: provider,
            cost: usage.estimate(photos: photos, provider: provider),
            left: usage.leftThisMonth(),
            limit: usage.monthlyLimit,
            resetLabel: usage.nextResetLabel()
        )
    }

    private func goBack(to range: ScanRange) {
        preferences.extendScanRange(to: range)
        Task { await loadCounts() }
        // The Map shows the scan card while it reads the older photos.
        scanner.startOrQueuePass()
    }

    private func loadCounts() async {
        let current = preferences.scanStartDate
        let starts = Dictionary(uniqueKeysWithValues: ScanRange.allCases.map { range in
            (range, range == preferences.scanRange ? current : min(current, range.startDate()))
        })
        counts = await Task.detached {
            starts.compactMapValues { PhotoScanner.photoCount(since: $0) }
        }.value
    }
}

/// A List row button with no automatic fade when disabled (the row sets its own look) and no press effect;
/// it stays disabled for taps and VoiceOver.
struct UnfadedRowButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
    }
}
