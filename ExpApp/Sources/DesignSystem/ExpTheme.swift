import ExpCore
import SwiftUI

/// Centralized visual tokens, category colors, and reusable pills inspired by Corner Maps & Apple Maps.
enum ExpTheme {
    static let brandAccent = Color(red: 0.98, green: 0.35, blue: 0.21)
    static let statusOpen = Color(red: 0.09, green: 0.64, blue: 0.29)
    static let statusClosed = Color(red: 0.86, green: 0.15, blue: 0.15)
    static let badgeUpcoming = Color(red: 0.49, green: 0.23, blue: 0.93)

    static func color(for category: ExperienceCategory) -> Color {
        switch category {
        case .shopping: return Color(red: 0.90, green: 0.49, blue: 0.13)
        case .fashion: return Color(red: 0.93, green: 0.28, blue: 0.60)
        case .foodAndDrink: return Color(red: 0.94, green: 0.27, blue: 0.27)
        case .event: return Color(red: 0.55, green: 0.36, blue: 0.96)
        case .culture: return Color(red: 0.05, green: 0.65, blue: 0.91)
        case .outdoors: return Color(red: 0.06, green: 0.73, blue: 0.51)
        case .meetup: return Color(red: 0.96, green: 0.62, blue: 0.04)
        case .online: return Color(red: 0.39, green: 0.40, blue: 0.95)
        case .other: return Color(red: 0.39, green: 0.45, blue: 0.55)
        }
    }

    static func formattedDistance(_ meters: Double?) -> String? {
        guard let meters else { return nil }
        if meters < 1_000 {
            return "\(Int(meters.rounded())) m"
        }
        return String(format: "%.1f km", meters / 1_000.0)
    }
}

struct GlassPillModifier: ViewModifier {
    var cornerRadius: CGFloat = 20

    func body(content: Content) -> some View {
        content
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.75)
            )
            .shadow(color: .black.opacity(0.10), radius: 12, x: 0, y: 4)
    }
}

extension View {
    func expGlassSurface(cornerRadius: CGFloat = 20) -> some View {
        modifier(GlassPillModifier(cornerRadius: cornerRadius))
    }
}

struct CategoryBadgeView: View {
    let category: ExperienceCategory

    var body: some View {
        let tint = ExpTheme.color(for: category)
        HStack(spacing: 4) {
            Image(systemName: category.sfSymbol)
                .font(.caption2.weight(.semibold))
            Text(category.displayName)
                .font(.caption2.weight(.semibold))
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .foregroundStyle(tint)
        .background(tint.opacity(0.14), in: Capsule())
    }
}

struct ExperienceStatusPill: View {
    let text: String
    let icon: String
    let tint: Color

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: icon)
                .font(.caption2.weight(.bold))
            Text(text)
                .font(.caption2.weight(.semibold))
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .foregroundStyle(tint)
        .background(tint.opacity(0.14), in: Capsule())
    }
}
