import SwiftUI

/// B1 "1 of 6": three cards with 76 pt illustration tiles.
struct HowItWorksStep: View {
    let onBack: () -> Void
    let onContinue: () -> Void

    var body: some View {
        OnboardingStepScaffold(step: 1, title: "How exp. works", onBack: onBack) {
            HowCard(
                title: "Snap or screenshot it",
                text: "A closed furniture store. A t-shirt brand on Instagram. Or tap Share and pick exp."
            ) {
                Image("HowSnap").resizable()
            }
            HowCard(
                title: "exp. works out what it is",
                text: "The name, what it sells, where it is and when it's open."
            ) {
                ZStack(alignment: .topLeading) {
                    Image("HowExtract").resizable()
                    // The "Furniture" chip label, centred on the chip at (47, 60.5) in the 76 pt tile.
                    Text("Furniture")
                        .font(.custom(FontName.semibold, fixedSize: 9))
                        .foregroundStyle(.white)
                        .fixedSize()
                        .frame(width: 46, height: 17)
                        .offset(x: 24, y: 52)
                }
            }
            HowCard(
                title: "Get nudged at the right time",
                text: "When you're nearby, or in your morning or weekly digest."
            ) {
                ZStack(alignment: .topLeading) {
                    Image("HowNudge").resizable()
                    // The "1" badge label, centred on the badge at (58, 18).
                    Text("1")
                        .font(.custom(FontName.semibold, fixedSize: 11))
                        .foregroundStyle(.white)
                        .frame(width: 20, height: 20)
                        .offset(x: 48, y: 8)
                }
            }
        } footer: {
            Button("Continue", action: onContinue)
                .buttonStyle(.primary)
        }
    }
}

private struct HowCard<Illustration: View>: View {
    let title: String
    let text: String
    @ViewBuilder var illustration: Illustration

    var body: some View {
        SheetCard {
            illustration
                .frame(width: 76, height: 76)
                .background(Color.tintStrong)
                .clipShape(.rect(cornerRadius: Radius.tile, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.cardTitle)
                    .foregroundStyle(Color.ink)
                Text(text)
                    .font(.bodySmall)
                    .lineSpacing(2)
                    .foregroundStyle(Color.slate)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }
}
