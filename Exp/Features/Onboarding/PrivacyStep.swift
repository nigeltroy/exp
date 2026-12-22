import SwiftUI

/// B2 "2 of 6": four rows with 40 pt cobalt icon tiles. No Skip.
struct PrivacyStep: View {
    let onBack: () -> Void
    let onContinue: () -> Void

    var body: some View {
        OnboardingStepScaffold(step: 2, title: "Your experiences stay on your iPhone", onBack: onBack) {
            PrivacyRow(
                systemImage: "iphone",
                title: "Read locally",
                text: "By default, Apple’s built-in AI reads your photos locally.",
                more: "You can add your own Claude, Gemini or OpenAI key in Settings. Photos are then sent to that provider to be read."
            )
            PrivacyRow(systemImage: "lock", title: "Stored locally", text: "Your experiences are saved locally.")
            PrivacyRow(systemImage: "person.slash", title: "No account", text: "No sign-up and no sign-in.")
            PrivacyRow(
                systemImage: "slider.horizontal.3",
                title: "You choose the sources",
                text: "Pick what exp. can see. Change it any time in Settings."
            )
        } footer: {
            Button("Continue", action: onContinue)
                .buttonStyle(.primary)
        }
    }
}

private struct PrivacyRow: View {
    let systemImage: String
    let title: String
    let text: String
    var more: String?

    var body: some View {
        SheetCard(alignment: .top) {
            IconTile(systemImage: systemImage, glyphSize: 18)
            VStack(alignment: .leading, spacing: 0) {
                Text(title)
                    .font(.rowTitle)
                    .foregroundStyle(Color.ink)
                Text(text)
                    .font(.bodySmall)
                    .lineSpacing(2)
                    .foregroundStyle(Color.slate)
                    .padding(.top, 3)
                if let more {
                    Text(more)
                        .font(.bodySmall)
                        .lineSpacing(2)
                        .foregroundStyle(Color.slate)
                        .padding(.top, 8)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}
