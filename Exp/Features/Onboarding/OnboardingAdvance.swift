import Foundation

/// Moves onboarding on once an iOS permission prompt has been answered, whatever the answer.
/// The short pause lets the step show its new state (a tick, the updated note) before it slides away.
/// The Continue button stays on the step as a fallback, for when the user comes back to it.
@MainActor
enum OnboardingAdvance {
    static let pause: Duration = .milliseconds(450)

    static func afterPrompt(_ onContinue: @escaping () -> Void) async {
        try? await Task.sleep(for: pause)
        onContinue()
    }
}
