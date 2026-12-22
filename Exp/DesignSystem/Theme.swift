import SwiftUI

// MARK: - Colour tokens (exp-design/tokens.css)

nonisolated extension Color {
    /// Builds a colour from a 0xRRGGBB literal in the sRGB space.
    init(hex: UInt32, opacity: Double = 1) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            opacity: opacity
        )
    }

    static let cobalt = Color(hex: 0x1F3BFF)
    static let cobaltPressed = Color(hex: 0x1630D0)
    /// Street lines drawn on the cobalt background.
    static let cobaltStreet = Color(hex: 0x3B55FF)
    static let ink = Color(hex: 0x0B0F2E)
    static let slate = Color(hex: 0x4B5180)
    /// Body copy on the Nearby step.
    static let slateDeep = Color(hex: 0x2B3160)
    static let muted = Color(hex: 0x5F6590)
    static let headerLabel = Color(hex: 0xD9DFFF)
    static let tint = Color(hex: 0xF1F3FF)
    static let tintStrong = Color(hex: 0xE1E5FF)
    static let groupedBackground = Color(hex: 0xF2F3F8)
    static let separatorLine = Color(hex: 0xECEEF5)
    static let border = Color(hex: 0xE3E6F5)
    static let disabledBackground = Color(hex: 0xF4F5F9)
    static let disabledForeground = Color(hex: 0x9AA0C4)
    static let alertOrange = Color(hex: 0xC2380B)
    static let accentOrange = Color(hex: 0xFF6A3D)
    static let navy = Color(hex: 0x111A66)
    /// Unselected check dot ring (3:1 against white).
    static let unselectedDot = Color(hex: 0x878DB3)
    /// Neutral placeholder app tile in the You're set share illustration.
    static let placeholderTile = Color(hex: 0xC9CDE6)

    // Settings icon tiles
    static let tileCalendar = Color(hex: 0xE5484D)
    static let tileMorning = Color(hex: 0xF59E0B)
    static let tileWeekly = Color(hex: 0x7C5CFF)
    static let tileNearby = Color(hex: 0x16A34A)
}

// MARK: - Radii and metrics

enum Radius {
    static let sheet: CGFloat = 32
    static let card: CGFloat = 22
    static let button: CGFloat = 28
    static let tile: CGFloat = 16
    static let iconTile: CGFloat = 12
    static let settingsIcon: CGFloat = 8
}

enum Metrics {
    static let primaryButtonHeight: CGFloat = 56
    static let minTapTarget: CGFloat = 44
    static let sheetHorizontalPadding: CGFloat = 18
    static let sheetTopPadding: CGFloat = 22
}

extension View {
    /// The floating-card shadow from the mocks: 0 10 34 rgba(11,15,46,0.16).
    func cardShadow() -> some View {
        shadow(color: Color.ink.opacity(0.16), radius: 17, x: 0, y: 10)
    }
}
