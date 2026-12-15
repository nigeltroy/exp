import ExpCore
import SwiftUI

enum MapSheetDetent: CaseIterable {
    case peek
    case medium
    case large

    func height(in containerHeight: CGFloat) -> CGFloat {
        switch self {
        case .peek: return 148
        case .medium: return max(300, containerHeight * 0.44)
        case .large: return max(460, containerHeight * 0.84)
        }
    }
}

/// Non-modal Apple Maps / Corner draggable bottom sheet keeping the map 100% live and interactive behind it.
struct MapBottomSheetContainer<Content: View>: View {
    @Binding var detent: MapSheetDetent
    @ViewBuilder let content: () -> Content

    @GestureState private var dragTranslation: CGFloat = 0

    var body: some View {
        GeometryReader { proxy in
            let baseHeight = detent.height(in: proxy.size.height)
            let minHeight = MapSheetDetent.peek.height(in: proxy.size.height)
            let maxHeight = MapSheetDetent.large.height(in: proxy.size.height)
            let liveHeight = min(maxHeight, max(minHeight, baseHeight - dragTranslation))

            VStack(spacing: 0) {
                Spacer(minLength: 0)

                VStack(spacing: 0) {
                    dragHandleArea(containerHeight: proxy.size.height)
                    content()
                }
                .frame(height: liveHeight, alignment: .top)
                .frame(maxWidth: .infinity)
                .background(.regularMaterial, in: UnevenRoundedRectangle(
                    topLeadingRadius: 28,
                    bottomLeadingRadius: 0,
                    bottomTrailingRadius: 0,
                    topTrailingRadius: 28,
                    style: .continuous
                ))
                .overlay(alignment: .top) {
                    UnevenRoundedRectangle(
                        topLeadingRadius: 28,
                        bottomLeadingRadius: 0,
                        bottomTrailingRadius: 0,
                        topTrailingRadius: 28,
                        style: .continuous
                    )
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.75)
                }
                .shadow(color: .black.opacity(0.14), radius: 18, x: 0, y: -4)
                .animation(.spring(response: 0.34, dampingFraction: 0.84), value: detent)
            }
            .ignoresSafeArea(edges: .bottom)
        }
    }

    private func dragHandleArea(containerHeight: CGFloat) -> some View {
        VStack(spacing: 0) {
            Capsule()
                .fill(Color.secondary.opacity(0.4))
                .frame(width: 40, height: 5)
                .padding(.top, 10)
                .padding(.bottom, 8)
        }
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 6)
                .updating($dragTranslation) { value, state, _ in
                    state = value.translation.height
                }
                .onEnded { value in
                    let projected = detent.height(in: containerHeight) - value.predictedEndTranslation.height
                    detent = nearestDetent(to: projected, in: containerHeight)
                }
        )
    }

    private func nearestDetent(to targetHeight: CGFloat, in containerHeight: CGFloat) -> MapSheetDetent {
        MapSheetDetent.allCases.min { lhs, rhs in
            abs(lhs.height(in: containerHeight) - targetHeight) < abs(rhs.height(in: containerHeight) - targetHeight)
        } ?? .medium
    }
}

struct ExperienceRowCard: View {
    let match: SearchMatch
    let referenceDate: Date

    private var experience: Experience { match.experience }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(ExpTheme.color(for: experience.category).opacity(0.16))
                    .frame(width: 46, height: 46)
                Image(systemName: experience.category.sfSymbol)
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(ExpTheme.color(for: experience.category))
            }

            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .firstTextBaseline) {
                    Text(experience.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Spacer(minLength: 6)
                    if let distanceText = ExpTheme.formattedDistance(match.distanceMeters) {
                        Text(distanceText)
                            .font(.caption.weight(.medium).monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }

                Text(subtitleLine)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)

                statusAndMetaRow
            }
        }
        .padding(12)
        .background(Color(.secondarySystemBackground).opacity(0.75), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private var subtitleLine: String {
        if let item = experience.highlightedItems.first {
            let price = item.priceText.map { " · \($0)" } ?? ""
            return "Highlighted: \(item.name)\(price)"
        }
        return experience.summary
    }

    private var statusAndMetaRow: some View {
        HStack(spacing: 6) {
            if let isOpen = match.isOpenNow {
                ExperienceStatusPill(
                    text: isOpen ? "Open" : "Closed",
                    icon: isOpen ? "checkmark.circle.fill" : "clock.fill",
                    tint: isOpen ? ExpTheme.statusOpen : ExpTheme.statusClosed
                )
            } else if !experience.hasPhysicalLocation {
                ExperienceStatusPill(
                    text: "Online",
                    icon: "globe",
                    tint: ExpTheme.color(for: .online)
                )
            }

            if let neighborhood = experience.location?.neighborhood {
                Text(neighborhood)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.secondary)
            }

            if let upcoming = experience.nextUpcomingOccurrence(from: referenceDate) {
                ExperienceStatusPill(
                    text: upcoming.startsAt.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()),
                    icon: "sparkles",
                    tint: ExpTheme.badgeUpcoming
                )
            }

            Spacer(minLength: 0)

            Text(experience.provenance.sourceType.displayName)
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
    }
}
