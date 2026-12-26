import SwiftUI

// MARK: - Buttons

/// 56 pt fully rounded button. Cobalt fill by default; inverted (white fill) on the cobalt Welcome and You're set screens.
struct PrimaryButtonStyle: ButtonStyle {
    var inverted = false

    func makeBody(configuration: Configuration) -> some View {
        let fill: Color = inverted ? .white : (configuration.isPressed ? .cobaltPressed : .cobalt)
        configuration.label
            .font(.buttonLabel)
            .foregroundStyle(inverted ? Color.cobalt : .white)
            .frame(maxWidth: .infinity, minHeight: Metrics.primaryButtonHeight)
            .padding(.horizontal, 16)
            .background(fill, in: .capsule)
            .opacity(inverted && configuration.isPressed ? 0.88 : 1)
            .contentShape(.capsule)
    }
}

/// "Not now": 44 pt tall text button in slate.
struct SecondaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body(16, weight: .medium, relativeTo: .callout))
            .foregroundStyle(Color.slate)
            .frame(maxWidth: .infinity, minHeight: Metrics.minTapTarget)
            .opacity(configuration.isPressed ? 0.6 : 1)
            .contentShape(.rect)
    }
}

extension ButtonStyle where Self == PrimaryButtonStyle {
    static var primary: PrimaryButtonStyle { PrimaryButtonStyle() }
    static var primaryInverted: PrimaryButtonStyle { PrimaryButtonStyle(inverted: true) }
}

extension ButtonStyle where Self == SecondaryButtonStyle {
    static var secondary: SecondaryButtonStyle { SecondaryButtonStyle() }
}

// MARK: - Tiles and badges

/// A rounded square with a centred glyph (privacy rows, Settings rows, empty states).
struct IconTile: View {
    let systemImage: String
    var background: Color = .cobalt
    var foreground: Color = .white
    var size: CGFloat = 40
    var cornerRadius: CGFloat = Radius.iconTile
    var glyphSize: CGFloat = 20

    var body: some View {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .fill(background)
            .frame(width: size, height: size)
            .overlay {
                Image(systemName: systemImage)
                    .font(.system(size: glyphSize, weight: .semibold))
                    .foregroundStyle(foreground)
            }
            .accessibilityHidden(true)
    }
}

/// The app icon in miniature: cobalt rounded square with the "exp." wordmark.
struct AppBadge: View {
    var size: CGFloat = 34
    var cornerRadius: CGFloat = 9

    var body: some View {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .fill(Color.cobalt)
            .frame(width: size, height: size)
            .overlay {
                Wordmark(size: size * 0.38)
            }
            .accessibilityHidden(true)
    }
}

/// A round coloured disc with a white glyph, used for experience categories.
struct CategoryDot: View {
    let category: ExperienceCategory
    var size: CGFloat = 32

    var body: some View {
        Circle()
            .fill(category.color)
            .frame(width: size, height: size)
            .overlay {
                CategoryGlyph(category: category, font: .system(size: size * 0.47, weight: .semibold), assetSize: size * 0.5)
            }
            .accessibilityHidden(true)
    }
}

/// A category's white glyph: an SF Symbol in `font`, or an image of its own in a square of `assetSize`.
struct CategoryGlyph: View {
    let category: ExperienceCategory
    let font: Font
    let assetSize: CGFloat

    var body: some View {
        Group {
            if let asset = category.glyphAsset {
                Image(asset)
                    .resizable()
                    .scaledToFit()
                    .frame(width: assetSize, height: assetSize)
            } else if let symbol = category.systemImage {
                Image(systemName: symbol).font(font)
            }
        }
        .foregroundStyle(.white)
    }
}

// MARK: - Progress

/// Rounded progress bar: cobalt fill on a #E1E5FF track.
struct ProgressBar: View {
    var value: Double
    var height: CGFloat = 10

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.tintStrong)
                Capsule()
                    .fill(Color.cobalt)
                    .frame(width: max(height, proxy.size.width * min(max(value, 0), 1)))
            }
        }
        .frame(height: height)
        .animation(.smooth, value: value)
        .accessibilityElement()
        .accessibilityLabel("Progress")
        .accessibilityValue(Text(value, format: .percent.precision(.fractionLength(0))))
    }
}

// MARK: - Chips

/// Two-state pill used for the digest time and day pickers.
struct ChoiceChip: View {
    let title: String
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.body(15, weight: .semibold, relativeTo: .subheadline))
                .foregroundStyle(isSelected ? .white : Color.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(isSelected ? Color.cobalt : .white, in: .capsule)
                .overlay(Capsule().strokeBorder(isSelected ? Color.cobalt : .border, lineWidth: 2))
                .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// Filter pill used on To-do ("To try" / "Done").
struct FilterChip: View {
    let title: String
    var systemImage: String?
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label {
                Text(title)
            } icon: {
                if let systemImage { Image(systemName: systemImage) }
            }
            .labelStyle(ChipLabelStyle(hasIcon: systemImage != nil))
                .font(.body(14, weight: .semibold, relativeTo: .subheadline))
                .foregroundStyle(isSelected ? .white : Color.slate)
                .padding(.horizontal, 16)
                .frame(minHeight: 36)
                .background(isSelected ? Color.cobalt : .tint, in: .capsule)
                .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .frame(minHeight: Metrics.minTapTarget)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

private struct ChipLabelStyle: LabelStyle {
    let hasIcon: Bool
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 5) {
            if hasIcon { configuration.icon.imageScale(.small) }
            configuration.title
        }
    }
}

// MARK: - Empty state

/// Centred empty state from the To-do and Search mocks: 72 pt icon tile, title and body.
struct EmptyStateView: View {
    let systemImage: String
    let title: String
    let message: String

    var body: some View {
        VStack(spacing: 0) {
            IconTile(
                systemImage: systemImage,
                background: .tintStrong,
                foreground: .cobalt,
                size: 72,
                cornerRadius: Radius.card,
                glyphSize: 30
            )
            Text(title)
                .font(.body(20, weight: .semibold, relativeTo: .title3))
                .foregroundStyle(Color.ink)
                .padding(.top, 18)
            Text(message)
                .font(.body(15, relativeTo: .body))
                .foregroundStyle(Color.slate)
                .lineSpacing(3)
                .padding(.top, 6)
        }
        .multilineTextAlignment(.center)
        .padding(.horizontal, 32)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Sample notification

/// The white sample notification on Reminders and Nearby nudges.
struct SampleNotificationCard<Content: View>: View {
    var badgeSize: CGFloat = 34
    var cornerRadius: CGFloat = Radius.card
    @ViewBuilder var content: Content

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            AppBadge(size: badgeSize, cornerRadius: badgeSize * 0.26)
            VStack(alignment: .leading, spacing: 2) { content }
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .foregroundStyle(Color.ink)
        .padding(.vertical, 12)
        .padding(.horizontal, 14)
        .background(.white.opacity(0.94), in: .rect(cornerRadius: cornerRadius, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Sample notification")
    }
}

// MARK: - Tab titles

extension View {
    /// Lowers a tab's inline-large title to halfway between iOS 27's toolbar row (62 pt from the top
    /// of an iPhone 18 Pro) and the default large-title position (119 pt), which Nigel found too high
    /// and too low respectively. Apply outside the tab's NavigationStack. Checked by
    /// `TabTitleUITests` in ExpUITests.
    ///
    /// The navigation controller's own safe area, not padding: its bar moves down, and every screen in the stack still
    /// runs up behind the status bar.
    func tabTitleDrop(background: Color) -> some View {
        self.background(NavigationBarDrop(drop: TabTitle.drop).accessibilityHidden(true))
            .background(background.ignoresSafeArea())
    }
}

/// Finds the tab's navigation controller next to it and lowers its bar. SwiftUI's `safeAreaPadding` doesn't reach the bar.
private struct NavigationBarDrop: UIViewControllerRepresentable {
    let drop: CGFloat

    func makeUIViewController(context: Context) -> Finder { Finder(drop: drop) }
    func updateUIViewController(_ finder: Finder, context: Context) { finder.apply() }

    final class Finder: UIViewController {
        private let drop: CGFloat

        init(drop: CGFloat) {
            self.drop = drop
            super.init(nibName: nil, bundle: nil)
        }

        @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

        override func loadView() {
            view = UIView()
            view.isUserInteractionEnabled = false
        }

        override func viewIsAppearing(_ animated: Bool) {
            super.viewIsAppearing(animated)
            apply()
        }

        override func viewDidLayoutSubviews() {
            super.viewDidLayoutSubviews()
            apply()
        }

        func apply() {
            guard let parent, let navigation = Self.navigation(in: parent), navigation.additionalSafeAreaInsets.top != drop else { return }
            navigation.additionalSafeAreaInsets.top = drop
        }

        private static func navigation(in controller: UIViewController) -> UINavigationController? {
            if let found = controller as? UINavigationController { return found }
            for child in controller.children {
                if let found = navigation(in: child) { return found }
            }
            return nil
        }
    }
}

enum TabTitle {
    /// From the toolbar row's 62 pt to 90 pt.
    static let drop: CGFloat = 28
}
