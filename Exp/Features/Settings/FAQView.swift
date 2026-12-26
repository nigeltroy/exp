import SwiftUI

/// Pushed "FAQ" screen: one white card of expandable rows, one open at a time.
struct FAQView: View {
    @State private var open: Int?

    init(initiallyOpen: Int? = 0) {
        _open = State(initialValue: initiallyOpen)
    }

    static let items: [(question: String, answer: String)] = [
        ("Is my data private?",
         "By default, Apple’s built-in AI reads your photos locally, and your experiences are stored locally. There’s no account and no sign-in. If you add your own Claude, Gemini or OpenAI key, photos are sent to that provider to be read."),
        ("Which photos does exp. scan?",
         "With full access, exp. reads photos and screenshots newest first, from the last 6 months unless you go further in Settings › How far back. Videos are never scanned. With selected photos, it only scans the ones you picked. With no access, nothing is scanned."),
        ("How do I change or remove photo access?",
         "Turn Photos off and on in Settings to choose Off, Selected photos or Full access. iOS decides the final access level, so when a change needs it, exp. opens iOS Settings for you. Turning Photos off only stops exp. reading them; to remove access completely, set Photos to None in iOS Settings."),
        ("Why is a place in the wrong city?",
         "exp. uses where a photo was taken. Photos without a location borrow one from photos you took within a few hours, and are never matched to where you are now. If there are none, exp. looks around the Home location you set in Settings › Photos. Turn on location for Camera in iOS Settings › Privacy & Security › Location Services › Camera so new photos know where they were taken."),
        ("Can I use exp. without photo access?",
         "Yes. In Photos, Instagram or Safari, tap Share and pick exp. to add an experience."),
        ("Can I ask exp. questions?",
         "Yes, on an iPhone with Apple Intelligence turned on. Go to Search and type a question, like “any saved restaurants around here?”. Apple’s built-in AI answers on your iPhone, only from what you’ve saved."),
        ("Why don’t I get any notifications?",
         "They’re all off until you turn them on. Go to Settings › Notifications and pick the ones you want: nearby nudges, or a morning or weekly digest. You choose when and how often."),
        ("Why do nearby nudges need Always?",
         "To nudge you when you walk past a place you saved, exp. needs your location while it’s in the background. It only checks against your saved experiences."),
        ("What does exp. use my calendar for?",
         "Only for digests. If you turn on “Places near your calendar plans”, exp. checks where your plans are and suggests saved places close by. This happens on your iPhone, except that addresses are looked up with Apple Maps.")
    ]

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                ForEach(Array(Self.items.enumerated()), id: \.offset) { index, item in
                    if index > 0 {
                        Rectangle().fill(Color.separatorLine).frame(height: 1)
                    }
                    FAQRow(question: item.question, answer: item.answer, isOpen: open == index) {
                        withAnimation(.snappy) { open = open == index ? nil : index }
                    }
                }
            }
            .background(.white, in: .rect(cornerRadius: Radius.card, style: .continuous))
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 40)
        }
        .background(Color.groupedBackground)
        .navigationTitle("FAQ")
        .navigationBarTitleDisplayMode(.large)
    }
}

private struct FAQRow: View {
    let question: String
    let answer: String
    let isOpen: Bool
    let toggle: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button(action: toggle) {
                HStack(spacing: 12) {
                    Text(question)
                        .font(.rowTitle)
                        .foregroundStyle(Color.ink)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .multilineTextAlignment(.leading)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(Color.cobalt)
                        .rotationEffect(.degrees(isOpen ? 180 : 0))
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
                .frame(minHeight: 56)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityValue(isOpen ? "Expanded" : "Collapsed")
            .accessibilityHint(isOpen ? "Collapses the answer" : "Shows the answer")

            if isOpen {
                Text(answer)
                    .font(.body(15, relativeTo: .body))
                    .lineSpacing(4)
                    .foregroundStyle(Color.slate)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 16)
                    .fixedSize(horizontal: false, vertical: true)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .clipped()
    }
}
