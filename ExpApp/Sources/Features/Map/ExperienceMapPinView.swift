import ExpCore
import SwiftUI

/// Corner Maps-inspired expressive map marker with category accent, date badge, and spring selection.
struct ExperienceMapPinView: View {
    let experience: Experience
    let isSelected: Bool
    let referenceDate: Date

    private var accentColor: Color {
        ExpTheme.color(for: experience.category)
    }

    private var hasUpcomingEvent: Bool {
        experience.nextUpcomingOccurrence(from: referenceDate) != nil
    }

    var body: some View {
        VStack(spacing: 4) {
            ZStack(alignment: .topTrailing) {
                ZStack {
                    Circle()
                        .fill(accentColor.gradient)
                        .frame(width: isSelected ? 44 : 36, height: isSelected ? 44 : 36)
                        .overlay(
                            Circle()
                                .strokeBorder(.white, lineWidth: isSelected ? 3 : 2)
                        )
                        .shadow(color: accentColor.opacity(0.45), radius: isSelected ? 10 : 5, x: 0, y: 4)

                    Image(systemName: experience.category.sfSymbol)
                        .font(.system(size: isSelected ? 18 : 15, weight: .semibold))
                        .foregroundStyle(.white)
                }

                if hasUpcomingEvent {
                    Circle()
                        .fill(ExpTheme.badgeUpcoming)
                        .frame(width: 14, height: 14)
                        .overlay(
                            Image(systemName: "calendar")
                                .font(.system(size: 8, weight: .bold))
                                .foregroundStyle(.white)
                        )
                        .overlay(Circle().strokeBorder(.white, lineWidth: 1.5))
                        .offset(x: 3, y: -3)
                }
            }

            if isSelected {
                Text(experience.title)
                    .font(.caption2.weight(.semibold))
                    .lineLimit(1)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .expGlassSurface(cornerRadius: 10)
                    .transition(.scale(scale: 0.85).combined(with: .opacity))
            }
        }
        .frame(minWidth: 44, minHeight: 44)
        .scaleEffect(isSelected ? 1.12 : 1.0)
        .animation(.spring(response: 0.32, dampingFraction: 0.72), value: isSelected)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityDescription)
    }

    private var accessibilityDescription: String {
        var parts = [experience.title, experience.category.displayName]
        if let neighborhood = experience.location?.neighborhood {
            parts.append("in \(neighborhood)")
        }
        if hasUpcomingEvent {
            parts.append("upcoming event")
        }
        return parts.joined(separator: ", ")
    }
}
