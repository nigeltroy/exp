import SwiftUI

/// The last row while typing in Search: asks what's typed. Same geometry as `ExperienceRow`.
struct AskRow: View {
    let query: String

    var body: some View {
        HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: Radius.iconTile, style: .continuous)
                .fill(Color.tintStrong)
                .frame(width: 48, height: 48)
                .overlay {
                    Image(systemName: "sparkle")
                        .font(.system(size: 22, weight: .medium))
                        .foregroundStyle(Color.cobalt)
                }
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("Ask “\(query)”")
                    .font(.rowTitle)
                    .foregroundStyle(Color.ink)
                    .lineLimit(2)
                Text("Answers from what you’ve saved")
                    .font(.caption)
                    .foregroundStyle(Color.slate)
            }
            .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
            AskChevron()
        }
        .padding(.vertical, 4)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}

/// The arrow of a row that isn't in a List, which draws its own.
struct AskChevron: View {
    var body: some View {
        Image(systemName: "chevron.right")
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(Color.disabledForeground)
            .accessibilityHidden(true)
    }
}

/// A suggested question: a pale capsule with a sparkle.
struct AskSuggestionButton: View {
    let question: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: "sparkle")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Color.cobalt)
                    .accessibilityHidden(true)
                Text(question)
                    .font(.body(15, weight: .medium, relativeTo: .subheadline))
                    .foregroundStyle(Color.ink)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .frame(minHeight: Metrics.minTapTarget)
            .background(Color.tint, in: .rect(cornerRadius: Metrics.minTapTarget / 2, style: .continuous))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("ask.suggestion")
    }
}

/// Why questions aren't available, under Search's empty state.
struct AskUnavailableNote: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.bodySmall)
            .lineSpacing(3)
            .foregroundStyle(Color.slate)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .frame(maxWidth: 326)
            .background(Color.tint, in: .rect(cornerRadius: Radius.tile, style: .continuous))
            .padding(.horizontal, 20)
    }
}

/// The person's question, on the right.
struct AskQuestionBubble: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.bodyMedium)
            .lineSpacing(16 * 0.19)
            .foregroundStyle(Color.ink)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(Color.tintStrong, in: .rect(cornerRadius: 20, style: .continuous))
            .containerRelativeFrame(.horizontal, alignment: .trailing) { width, _ in
                // The text is at most 83% of the width inside the gutters, 290 of 350, plus its padding.
                (width - 40) * 0.83 + 32
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
            .accessibilityLabel("You asked: \(text)")
    }
}

/// "Looking through what you’ve saved…"
struct AskThinkingLine: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private static let text = "Looking through what you’ve saved…"

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "sparkle")
                .font(.system(size: 18))
                .foregroundStyle(Color.cobalt)
                .symbolEffect(.pulse, isActive: !reduceMotion)
                .accessibilityHidden(true)
            Text(Self.text)
                .font(.bodyMedium)
                .foregroundStyle(Color.slate)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("ask.thinking")
        .onAppear { AccessibilityNotification.Announcement(Self.text).post() }
    }
}

/// The button in an answer: a cobalt capsule as wide as its title.
struct AskActionButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body(16, weight: .semibold, relativeTo: .callout))
            .foregroundStyle(.white)
            .padding(.horizontal, 20)
            .padding(.vertical, 10)
            .frame(minHeight: Metrics.minTapTarget)
            .background(configuration.isPressed ? Color.cobaltPressed : .cobalt, in: .capsule)
            .contentShape(.capsule)
    }
}
