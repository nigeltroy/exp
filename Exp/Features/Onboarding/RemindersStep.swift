import SwiftUI

/// B4 "4 of 6": sample notification, morning time chips, weekly day chips. "Turn on reminders" shows the iOS prompt.
struct RemindersStep: View {
    let onBack: () -> Void
    let onContinue: () -> Void

    @Environment(PermissionCenter.self) private var permissions
    @Environment(Preferences.self) private var preferences
    @State private var isRequesting = false

    var body: some View {
        @Bindable var preferences = preferences

        OnboardingStepScaffold(
            step: 4,
            title: "Get notified of experiences on a schedule",
            onBack: onBack,
            headerBottomPadding: 20,
            sheetSpacing: 16
        ) {
            SampleNotificationCard {
                HStack {
                    Text("This morning").font(.body(13, weight: .semibold, relativeTo: .footnote))
                    Spacer()
                    Text(preferences.morningHour.clockLabel)
                        .font(.caption)
                        .foregroundStyle(Color.muted)
                        .contentTransition(.numericText())
                }
                Text("The night market you saved is tonight at 6 PM. You're free after 5.")
                    .font(.bodySmall)
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.top, 16)
        } content: {
            DigestPicker(
                title: "Morning digest",
                subtitle: "What's on today, and dated things coming up",
                options: DigestHour.allCases,
                selection: $preferences.morningHour,
                label: \.label
            )
            DigestPicker(
                title: "Weekly digest",
                subtitle: "Your saved places and events for the week ahead",
                options: DigestDay.allCases,
                selection: $preferences.weeklyDay,
                label: \.shortLabel
            )
        } footer: {
            if permissions.notifications == .notDetermined {
                Button("Turn on reminders", action: request)
                    .buttonStyle(.primary)
                    .disabled(isRequesting)
            } else {
                Button("Continue", action: onContinue)
                    .buttonStyle(.primary)
            }
            if permissions.notifications == .notDetermined {
                Button("Not now", action: onContinue)
                    .buttonStyle(.secondary)
            }
        }
    }

    private func request() {
        isRequesting = true
        Task {
            let granted = await permissions.requestNotifications()
            preferences.morningDigestEnabled = granted
            preferences.weeklyDigestEnabled = granted
            isRequesting = false
            await OnboardingAdvance.afterPrompt(onContinue)
        }
    }
}

struct DigestPicker<Option: Hashable & Identifiable>: View {
    let title: String
    let subtitle: String
    let options: [Option]
    @Binding var selection: Option
    let label: KeyPath<Option, String>

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .font(.cardTitle)
                .foregroundStyle(Color.ink)
                .accessibilityAddTraits(.isHeader)
            Text(subtitle)
                .font(.bodySmall)
                .foregroundStyle(Color.slate)
                .padding(.top, 2)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                ForEach(options) { option in
                    ChoiceChip(title: option[keyPath: label], isSelected: option == selection) {
                        withAnimation(.snappy) { selection = option }
                    }
                }
            }
            .padding(.top, 10)
        }
    }
}
