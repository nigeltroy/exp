import SwiftUI

/// Google's four-colour "G", drawn from the vector in the asset catalog (GoogleG.svg).
/// Used only to mark the Google Calendar source, as Google's brand guidelines allow for integrations.
struct GoogleLogo: View {
    var size: CGFloat = 22

    var body: some View {
        Image("GoogleG")
            .resizable()
            .renderingMode(.original)
            .interpolation(.high)
            .scaledToFit()
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}
