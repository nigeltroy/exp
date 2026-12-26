import SwiftUI

/// Two screens: Welcome, then Photos, whose iOS prompt is the only one shown. Everything else is in Settings.
struct OnboardingFlow: View {
    @State private var showsPhotos = false

    var body: some View {
        ZStack {
            Color.cobalt.ignoresSafeArea()
            if showsPhotos {
                PhotosStep()
                    .transition(.opacity)
            } else {
                WelcomeStep { withAnimation(.smooth(duration: 0.3)) { showsPhotos = true } }
                    .transition(.opacity)
            }
        }
        .preferredColorScheme(.light)
    }
}
