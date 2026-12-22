import SwiftUI
import UIKit

/// Bundled typefaces. PostScript names come from the TTFs in Resources/Fonts.
enum FontName {
    static let displayBold = "SpaceGrotesk-Bold"
    static let displayMedium = "SpaceGrotesk-Medium"
    static let regular = "Inter-Regular"
    static let medium = "Inter-Medium"
    static let semibold = "Inter-SemiBold"
}

extension Font {
    /// Space Grotesk Bold. Scales with Dynamic Type relative to `style`.
    static func display(_ size: CGFloat, relativeTo style: Font.TextStyle = .largeTitle) -> Font {
        .custom(FontName.displayBold, size: size, relativeTo: style)
    }

    /// Inter at one of the three bundled weights. Scales with Dynamic Type.
    static func body(_ size: CGFloat, weight: Font.Weight = .regular, relativeTo style: Font.TextStyle = .body) -> Font {
        let name: String
        switch weight {
        case .semibold, .bold, .heavy, .black: name = FontName.semibold
        case .medium: name = FontName.medium
        default: name = FontName.regular
        }
        return .custom(name, size: size, relativeTo: style)
    }

    // Named styles used across the app (sizes are the default Dynamic Type size).
    static let titleWelcome = display(46)
    static let titleOnboarding = display(36)
    static let titleTab = display(34)
    static let wordmark = display(22, relativeTo: .title2)

    static let buttonLabel = body(17, weight: .semibold, relativeTo: .headline)
    static let cardTitle = body(17, weight: .semibold, relativeTo: .headline)
    static let rowTitle = body(16, weight: .semibold, relativeTo: .headline)
    static let bodyLarge = body(17, relativeTo: .body)
    static let bodyMedium = body(16, relativeTo: .callout)
    static let bodySmall = body(14, relativeTo: .subheadline)
    static let caption = body(13, relativeTo: .footnote)
    static let captionSmall = body(12, relativeTo: .caption)
}

extension View {
    /// -3% tracking used on every display title.
    func displayTracking(_ size: CGFloat) -> some View {
        tracking(-0.03 * size)
    }
}

/// UIKit appearance for the parts SwiftUI doesn't expose (large navigation titles).
enum AppAppearance {
    static func configure() {
        let large = UIFont(name: FontName.displayBold, size: 34) ?? .systemFont(ofSize: 34, weight: .bold)
        let inline = UIFont(name: FontName.semibold, size: 17) ?? .systemFont(ofSize: 17, weight: .semibold)
        let metrics = UIFontMetrics(forTextStyle: .largeTitle)
        let ink = UIColor(red: 11 / 255, green: 15 / 255, blue: 46 / 255, alpha: 1)

        let appearance = UINavigationBar.appearance()
        appearance.largeTitleTextAttributes = [
            .font: metrics.scaledFont(for: large),
            .foregroundColor: ink,
            .kern: -1.0
        ]
        appearance.titleTextAttributes = [
            .font: UIFontMetrics(forTextStyle: .headline).scaledFont(for: inline),
            .foregroundColor: ink
        ]
    }
}
