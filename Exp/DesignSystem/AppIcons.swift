import SwiftUI

/// Look-alike icons for the apps exp. reads from, drawn in SwiftUI so they stay sharp at any size.
/// Used on the onboarding source cards and in Settings › Sources.
/// Before an App Store release, check Apple's and Meta's brand guidelines for showing these icons.
enum AppIcon: String {
    case photos, calendar, instagram
}

struct AppIconView: View {
    let icon: AppIcon
    var size: CGFloat = 30

    private var radius: CGFloat { size * 0.225 }

    var body: some View {
        Group {
            switch icon {
            case .photos: PhotosGlyph(size: size)
            case .calendar: CalendarGlyph(size: size)
            case .instagram: InstagramGlyph(size: size)
            }
        }
        .frame(width: size, height: size)
        .clipShape(.rect(cornerRadius: radius, style: .continuous))
        .overlay {
            // Hairline so white tiles don't float on white cards.
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .strokeBorder(Color.black.opacity(icon == .instagram ? 0 : 0.08), lineWidth: 0.5)
        }
        .accessibilityHidden(true)
    }
}

/// Eight overlapping petals in the spectrum, on white.
private struct PhotosGlyph: View {
    let size: CGFloat

    private static let petals: [Color] = [
        Color(hex: 0xFDB827), // yellow (top)
        Color(hex: 0xF68B1F), // orange
        Color(hex: 0xEF4B5F), // red-pink
        Color(hex: 0xC2479A), // magenta
        Color(hex: 0x7F56C5), // purple
        Color(hex: 0x3E8EDE), // blue
        Color(hex: 0x3EBFA5), // teal
        Color(hex: 0x8CCB46)  // green
    ]

    var body: some View {
        ZStack {
            Color.white
            ForEach(0..<8, id: \.self) { index in
                Capsule()
                    .fill(Self.petals[index].opacity(0.82))
                    .frame(width: size * 0.21, height: size * 0.36)
                    .offset(y: -size * 0.16)
                    .rotationEffect(.degrees(Double(index) * 45))
                    .blendMode(.multiply)
            }
        }
        .compositingGroup()
    }
}

/// White tile, today's weekday in red and the date in black, like the Calendar app.
private struct CalendarGlyph: View {
    let size: CGFloat

    var body: some View {
        TimelineView(.everyMinute) { context in
            VStack(spacing: -size * 0.04) {
                Text(context.date.formatted(.dateTime.weekday(.abbreviated)).uppercased())
                    .font(.system(size: size * 0.2, weight: .semibold))
                    .foregroundStyle(Color(hex: 0xFF3B30))
                Text(context.date.formatted(.dateTime.day()))
                    .font(.system(size: size * 0.5, weight: .light))
                    .foregroundStyle(.black)
                    .monospacedDigit()
            }
            .minimumScaleFactor(0.5)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(.white)
        }
    }
}

/// The camera glyph on Instagram's yellow-to-purple gradient.
private struct InstagramGlyph: View {
    let size: CGFloat

    var body: some View {
        ZStack {
            RadialGradient(
                colors: [Color(hex: 0xFED373), Color(hex: 0xF15245), Color(hex: 0xD92E7F), Color(hex: 0x9B36B7), Color(hex: 0x515ECF)],
                center: UnitPoint(x: 0.25, y: 1.05),
                startRadius: 0,
                endRadius: size * 1.3
            )
            RoundedRectangle(cornerRadius: size * 0.17, style: .continuous)
                .strokeBorder(.white, lineWidth: size * 0.075)
                .frame(width: size * 0.62, height: size * 0.62)
            Circle()
                .strokeBorder(.white, lineWidth: size * 0.075)
                .frame(width: size * 0.3, height: size * 0.3)
            Circle()
                .fill(.white)
                .frame(width: size * 0.075, height: size * 0.075)
                .offset(x: size * 0.16, y: -size * 0.16)
        }
    }
}

#Preview {
    HStack(spacing: 16) {
        AppIconView(icon: .photos, size: 60)
        AppIconView(icon: .calendar, size: 60)
        AppIconView(icon: .instagram, size: 60)
    }
    .padding()
    .background(Color.groupedBackground)
}
