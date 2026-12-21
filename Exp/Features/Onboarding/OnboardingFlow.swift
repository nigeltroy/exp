import SwiftUI

enum OnboardingStep: Int, CaseIterable, Comparable {
    case welcome, howItWorks, privacy, sources, reminders, nearby, done

    static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }

    var next: OnboardingStep { OnboardingStep(rawValue: rawValue + 1) ?? .done }
    var previous: OnboardingStep { OnboardingStep(rawValue: rawValue - 1) ?? .welcome }
    /// Steps 1 to 5 sit on the white sheet; Welcome and You're set are all blue.
    var hasSheet: Bool { self != .welcome && self != .done }
}

/// Welcome plus six numbered steps. Every step has a working back button; permission steps have "Not now".
/// The blue background, header and white sheet are drawn here once so they stay still between steps
/// (see OnboardingMotion for the choreography).
struct OnboardingFlow: View {
    static let space = "onboarding"

    /// Welcome, or in debug builds the step named by `-uitest.onboardingStep N` (for layout tests).
    private static var initialStep: OnboardingStep {
        #if DEBUG
        if let step = OnboardingStep(rawValue: UserDefaults.standard.integer(forKey: "uitest.onboardingStep")), step != .welcome {
            return step
        }
        #endif
        return .welcome
    }

    @State private var step: OnboardingStep = Self.initialStep
    @State private var movingForward = true
    @State private var sheetTops: [Int: CGFloat] = [:]
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .top) {
                Color.cobalt.ignoresSafeArea()
                    .zIndex(0)

                UnevenRoundedRectangle(topLeadingRadius: Radius.sheet, topTrailingRadius: Radius.sheet, style: .continuous)
                    .fill(.white)
                    .ignoresSafeArea(edges: .bottom)
                    // Offset, not padding: moving the sheet must never change the layout. Padding it
                    // off screen (Welcome, You're set) made the stack taller than the screen, which
                    // pushed the bottom button under the home indicator on steps 1 and 6.
                    .offset(y: sheetTop(in: proxy.size))
                    .animation(reduceMotion ? .easeInOut(duration: 0.2) : OnboardingTiming.sheet, value: sheetTop(in: proxy.size))
                    .accessibilityHidden(true)
                    .zIndex(1)

                // Explicit zIndex: without it, SwiftUI draws a step that's leaving behind the
                // background, so it vanished at once instead of fading.
                screen(for: step)
                    .environment(\.onboardingMotion, OnboardingMotion(isShared: true, forward: movingForward, step: step.rawValue))
                    .id(step)
                    .transition(transition)
                    .zIndex(2)

                if step != .welcome {
                    OnboardingSharedHeader(step: step.rawValue, onBack: back)
                        .transition(.opacity.animation(OnboardingTiming.fadeIn))
                        .zIndex(3)
                }
            }
            .coordinateSpace(.named(Self.space))
            .onPreferenceChange(OnboardingSheetTopKey.self) { tops in
                sheetTops.merge(tops) { $1 }
            }
        }
        .preferredColorScheme(.light)
    }

    /// The old step fades out quickly and in place, so the Continue button, which sits in the same spot
    /// on every step, doesn't jump; the new title and content then slide in by themselves.
    private var transition: AnyTransition {
        .asymmetric(insertion: .opacity.animation(OnboardingTiming.fadeIn),
                    removal: .opacity.animation(OnboardingTiming.fadeOut))
    }

    /// The current step's sheet top; until it has been measured, the last step's; off screen without a sheet.
    private func sheetTop(in size: CGSize) -> CGFloat {
        guard step.hasSheet else { return size.height + 60 }
        return sheetTops[step.rawValue] ?? sheetTops[(movingForward ? step.previous : step.next).rawValue] ?? size.height + 60
    }

    @ViewBuilder
    private func screen(for step: OnboardingStep) -> some View {
        switch step {
        case .welcome:
            WelcomeStep(onStart: { go(to: .howItWorks) })
        case .howItWorks:
            HowItWorksStep(onBack: back, onContinue: forward)
        case .privacy:
            PrivacyStep(onBack: back, onContinue: forward)
        case .sources:
            SourcesStep(onBack: back, onContinue: forward)
        case .reminders:
            RemindersStep(onBack: back, onContinue: forward)
        case .nearby:
            NearbyStep(onBack: back, onContinue: forward)
        case .done:
            DoneStep(onBack: back)
        }
    }

    private func forward() { go(to: step.next) }
    private func back() { go(to: step.previous) }

    private func go(to target: OnboardingStep) {
        guard target != step else { return }
        movingForward = target > step
        withAnimation(.snappy(duration: 0.3)) { step = target }
    }
}
