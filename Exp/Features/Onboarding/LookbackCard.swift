import Photos
import SwiftUI

/// Onboarding step 3, under Photos with full access: "How far back?" with 1 mo … All (default 6 mo).
struct LookbackCard: View {
    @Environment(Preferences.self) private var preferences
    @Environment(PhotoScanner.self) private var scanner
    @State private var photoCount: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Image(systemName: "clock.arrow.circlepath")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 32, height: 32)
                    .background(Color.navy, in: .rect(cornerRadius: 8, style: .continuous))
                Text("How far back?")
                    .font(.rowTitle)
                    .foregroundStyle(Color.ink)
            }
            Text("exp. reads your photos newest first, back to here. You can go further back later in Settings.")
                .font(.caption)
                .foregroundStyle(Color.slate)
                .fixedSize(horizontal: false, vertical: true)
            RangeSegments(selection: Binding(
                get: { preferences.scanRange },
                set: { choose($0) }
            ))
            Text(estimate)
                .font(.caption)
                .foregroundStyle(Color.muted)
                .contentTransition(.numericText())
                .accessibilityIdentifier("lookback.estimate")
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.white, in: .rect(cornerRadius: Radius.card, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
                .strokeBorder(Color.border, lineWidth: 2)
        }
        .task(id: preferences.scanRange) {
            let since = preferences.scanStartDate
            photoCount = await Task.detached { PhotoScanner.photoCount(since: since) }.value
        }
    }

    /// "About 1,240 photos · about 25 min"
    private var estimate: String {
        guard let photoCount else { return " " }
        return "About \(ScanEstimate.count(photoCount)) photos · \(ScanEstimate.duration(photos: photoCount, secondsPerPhoto: Pricing.secondsPerPhoto(preferences.aiProvider)))"
    }

    /// A new range restarts the read with the new window; photos already read are skipped.
    private func choose(_ range: ScanRange) {
        guard range != preferences.scanRange else { return }
        withAnimation(.snappy) { preferences.chooseScanRange(range) }
        Task {
            await scanner.cancel()
            scanner.start()
        }
    }
}

/// Six equal segments on a grouped track; the selected one is a white pill.
private struct RangeSegments: View {
    @Binding var selection: ScanRange

    var body: some View {
        HStack(spacing: 0) {
            ForEach(ScanRange.allCases) { range in
                let isOn = selection == range
                Button { selection = range } label: {
                    Text(range.shortLabel)
                        .font(.body(14, weight: isOn ? .semibold : .medium, relativeTo: .subheadline))
                        .foregroundStyle(isOn ? Color.ink : Color.slate)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .frame(maxWidth: .infinity, minHeight: 34)
                        .background {
                            if isOn {
                                RoundedRectangle(cornerRadius: 9, style: .continuous)
                                    .fill(.white)
                                    .shadow(color: Color.ink.opacity(0.14), radius: 1.5, y: 1)
                            }
                        }
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(range.label)
                .accessibilityAddTraits(isOn ? [.isSelected] : [])
                .accessibilityIdentifier("lookback.\(range.rawValue)")
            }
        }
        .padding(3)
        .background(Color.groupedBackground, in: .rect(cornerRadius: 12, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("How far back")
    }
}
