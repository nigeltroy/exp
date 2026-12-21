import SwiftUI

/// How onboarding moves between steps (patterned on Nike's and Pillow's onboarding on Mobbin):
/// the blue background, the back button with "N of 6" and the white sheet stay put. Only what
/// changes moves. The old step fades out quickly, the sheet glides to its new height, and once it's
/// gone the new title and sheet content slide a short way in from the side you're heading, one after the other.
struct OnboardingMotion {
    /// True inside OnboardingFlow, which draws the shared background, header and sheet.
    var isShared = false
    var forward = true
    var step = 0
}

extension EnvironmentValues {
    @Entry var onboardingMotion = OnboardingMotion()
}

/// Where each step's white sheet starts, so the flow can draw one sheet and move it.
struct OnboardingSheetTopKey: PreferenceKey {
    static let defaultValue: [Int: CGFloat] = [:]
    static func reduce(value: inout [Int: CGFloat], nextValue: () -> [Int: CGFloat]) {
        value.merge(nextValue()) { $1 }
    }
}

enum OnboardingTiming {
    static let fadeOut = Animation.easeIn(duration: 0.12)
    static let fadeIn = Animation.easeOut(duration: 0.2)
    static let sheet = Animation.smooth(duration: 0.45, extraBounce: 0.04)
    static func entrance(_ order: Int) -> Animation { .smooth(duration: 0.4).delay(0.1 + Double(order) * 0.05) }
    static let entranceDistance: CGFloat = 36
}

private struct OnboardingEntrance: ViewModifier {
    let order: Int
    @Environment(\.onboardingMotion) private var motion
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false

    func body(content: Content) -> some View {
        let hidden = motion.isShared && !shown
        content
            .opacity(hidden ? 0 : 1)
            .offset(x: hidden && !reduceMotion ? (motion.forward ? 1 : -1) * OnboardingTiming.entranceDistance : 0)
            .onAppear {
                guard motion.isShared, !shown else { return }
                withAnimation(OnboardingTiming.entrance(order)) { shown = true }
            }
    }
}

extension View {
    /// Slides in from the direction of travel when a step appears. order 0 is the title, 1 the sheet content.
    func onboardingEntrance(_ order: Int) -> some View { modifier(OnboardingEntrance(order: order)) }

    /// Blue behind a step when it's shown on its own (previews); inside the flow the flow draws it.
    func onboardingBackground() -> some View { modifier(OnboardingBackground()) }
}

private struct OnboardingBackground: ViewModifier {
    @Environment(\.onboardingMotion) private var motion
    func body(content: Content) -> some View {
        content.background { if !motion.isShared { Color.cobalt.ignoresSafeArea() } }
    }
}

/// The back button and "N of 6" that stay on screen from step 1 to step 6. The number rolls to the next one.
struct OnboardingSharedHeader: View {
    let step: Int
    let onBack: () -> Void

    var body: some View {
        ZStack {
            Text("\(step) of 6")
                .font(.body(14, weight: .semibold, relativeTo: .subheadline))
                .foregroundStyle(Color.headerLabel)
                .contentTransition(.numericText(value: Double(step)))
                .accessibilityLabel("Step \(step) of 6")
            HStack {
                OnboardingBackButton(action: onBack)
                Spacer()
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 8)
    }
}

struct OnboardingBackButton: View {
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: "chevron.left")
                .font(.system(size: 17, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 44, height: 44)
                .background(.white.opacity(0.16), in: .circle)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Back")
    }
}
