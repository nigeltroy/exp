import SwiftUI

/// Settings › Notifications. Every switch starts off; its options show under it while it's on. iOS is asked for what a
/// switch needs when it's turned on, never before.
struct NotificationsView: View {
    @Environment(AppModel.self) private var model
    @Environment(Preferences.self) private var preferences
    @Environment(PermissionCenter.self) private var permissions
    @Environment(LocationService.self) private var location
    @Environment(\.openURL) private var openURL
    @State private var prompt: SettingsPrompt?

    private var active: ActiveNotifications { model.activeNotifications }

    var body: some View {
        @Bindable var preferences = preferences

        List {
            if permissions.notifications == .denied { deniedCard } else { intro }
            nearbySection($preferences.notifications)
            digestsSection($preferences.notifications)
            if active.anyDigest { includeSection($preferences.notifications) }
        }
        .animation(.snappy, value: active)
        .contentMargins(.top, 10, for: .scrollContent)
        .scrollContentBackground(.hidden)
        .background(Color.groupedBackground)
        .navigationTitle("Notifications")
        .navigationBarTitleDisplayMode(.inline)
        .settingsPrompt($prompt)
    }

    // MARK: Top

    private var intro: some View {
        Section {
            Text("exp. only sends what you turn on here.")
                .font(.body(15, relativeTo: .subheadline))
                .foregroundStyle(Color.slate)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 0, leading: 20, bottom: 0, trailing: 20))
        }
        .environment(\.defaultMinListRowHeight, 0)
        .listSectionSpacing(0)
    }

    private var deniedCard: some View {
        Section {
            VStack(alignment: .leading, spacing: 4) {
                Text("Notifications are off in iOS")
                    .font(.rowTitle)
                    .foregroundStyle(Color.ink)
                Text("Allow them for exp. in iOS Settings, then turn on the ones you want here.")
                    .font(.bodySmall)
                    .foregroundStyle(Color.slate)
                Button("Open iOS Settings") { openURL(UIApplication.settingsURL) }
                    .font(.body(16, weight: .medium, relativeTo: .callout))
                    .foregroundStyle(Color.cobalt)
                    .buttonStyle(.plain)
                    .frame(minHeight: 44)
                    .contentShape(.rect)
                    .padding(.bottom, -8)
            }
            .padding(.vertical, 4)
        }
    }

    // MARK: Nearby

    private func nearbySection(_ settings: Binding<NotificationSettings>) -> some View {
        Section {
            SettingsRow(systemImage: "mappin", tint: .tileNearby, title: "Nearby nudges", subtitle: "When you’re close to a saved place") {
                Toggle("Nearby nudges", isOn: Binding(get: { active.nearby }, set: setNearby)).labelsHidden()
            }
            if active.nearby {
                NavigationLink(value: SettingsRoute.nudgeCategories) {
                    SubSettingRow(title: "Categories") {
                        PillLabel(text: settings.wrappedValue.categoriesLabel, symbol: "chevron.right")
                    }
                }
                .navigationLinkIndicatorVisibility(.hidden)
                .subSettingInsets()
                .accessibilityIdentifier("notifications.categories")
                CompactMenuRow("Distance", accessibilityTitle: "Nearby nudges distance", identifier: "notifications.nearby.distance",
                               selection: settings.nearby.distance, options: DistanceChoice.nearby, label: \.label)
                TimeRow("From", accessibilityTitle: "Nearby nudges from", identifier: "notifications.nearby.from", time: settings.nearby.from)
                TimeRow("Until", accessibilityTitle: "Nearby nudges until", identifier: "notifications.nearby.until", time: settings.nearby.until)
                CompactMenuRow("At most", accessibilityTitle: "Most nearby nudges a day", identifier: "notifications.nearby.limit",
                               selection: settings.nearby.dailyLimit, options: DailyLimit.allCases, label: \.label)
                if locationWarning != nil {
                    Button { openURL(UIApplication.settingsURL) } label: {
                        SubSettingRow(title: "Location") {
                            PillLabel(text: location.isApproximate ? "Approximate" : "While Using", symbol: "chevron.right")
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .subSettingInsets()
                    .accessibilityHint("Opens iOS Settings")
                    .accessibilityIdentifier("notifications.location")
                }
            }
        } header: {
            SectionHeader("Nearby")
        } footer: {
            if active.nearby {
                if let locationWarning {
                    SectionFooter(locationWarning, color: .alertOrange)
                } else if settings.wrappedValue.pickedCategories.isEmpty {
                    SectionFooter("No categories are picked, so no nudges are sent.")
                } else {
                    SectionFooter("The same place never nudges you twice in 30 days.")
                }
            }
        }
    }

    /// What keeps nudges from arriving. Without the exact location none do, so that comes first.
    private var locationWarning: String? {
        if location.isApproximate { return "Nudges need your exact location. Turn on Precise Location for exp. in iOS Settings." }
        if location.access == .whenInUse {
            return "Nudges only arrive while exp. is open. Set Location to Always in iOS Settings to get them any time."
        }
        return nil
    }

    private func setNearby(_ on: Bool) {
        guard on else {
            preferences.notifications.nearby.isOn = false
            if location.access.isAuthorized { prompt = .removeLocation }
            return
        }
        Task {
            guard await allowNotifications() else { return }
            if location.access == .notDetermined {
                // Don't Allow in iOS's own prompt just leaves the switch off.
                guard await location.requestWhenInUse().isAuthorized else { return }
                location.startUpdating()
            }
            guard location.access.isAuthorized else { prompt = .location; return }
            preferences.notifications.nearby.isOn = true
            // The switch stays on whatever the answer: with While Using, nudges arrive while exp. is open.
            location.requestAlways()
        }
    }

    // MARK: Digests

    private func digestsSection(_ settings: Binding<NotificationSettings>) -> some View {
        Section {
            SettingsRow(systemImage: "sun.max", tint: .tileMorning, title: "Morning digest", subtitle: "What’s on today") {
                Toggle("Morning digest", isOn: isOn(active.morning, settings.morning.isOn)).labelsHidden()
            }
            if active.morning {
                CompactMenuRow("Days", accessibilityTitle: "Morning digest days", identifier: "notifications.morning.days",
                               selection: settings.morning.days, options: DigestDays.allCases, label: \.label)
                TimeRow("Time", accessibilityTitle: "Morning digest time", identifier: "notifications.morning.time", time: settings.morning.time)
            }
            SettingsRow(systemImage: "calendar", tint: .tileWeekly, title: "Weekly digest", subtitle: "What’s on this week") {
                Toggle("Weekly digest", isOn: isOn(active.weekly, settings.weekly.isOn)).labelsHidden()
            }
            if active.weekly {
                CompactMenuRow("Day", accessibilityTitle: "Weekly digest day", identifier: "notifications.weekly.day",
                               selection: settings.weekly.day, options: Weekday.allCases, label: \.label)
                TimeRow("Time", accessibilityTitle: "Weekly digest time", identifier: "notifications.weekly.time", time: settings.weekly.time)
            }
        } header: {
            SectionHeader("Digests")
        }
        .listSectionSpacing(12)
    }

    private func includeSection(_ settings: Binding<NotificationSettings>) -> some View {
        Section {
            Text("Digests include")
                .font(.bodyMedium)
                .foregroundStyle(Color.ink)
                .listRowSeparator(.hidden)
                .accessibilityAddTraits(.isHeader)
            SubSettingRow(title: "Events you saved", indent: 0) {
                Toggle("Events you saved", isOn: settings.digests.events).labelsHidden()
            }
            SubSettingRow(title: "Places near your calendar plans", indent: 0) {
                Toggle("Places near your calendar plans", isOn: Binding(get: { active.plans }, set: setPlans)).labelsHidden()
            }
            if active.plans {
                CompactMenuRow("Distance", accessibilityTitle: "Distance from your plans", identifier: "notifications.plans.distance",
                               selection: settings.digests.plansDistance, options: DistanceChoice.plans, label: \.label, indent: 0)
            }
        } footer: {
            SectionFooter(settings.wrappedValue.digests.events || active.plans
                ? "A digest is only sent when there’s something to say."
                : "There’s nothing to include, so no digest is sent. Turn one on.")
        }
    }

    private func setPlans(_ on: Bool) {
        guard on else { preferences.notifications.digests.plans = false; return }
        if model.hasCalendarSource {
            preferences.notifications.digests.plans = true
            return
        }
        guard permissions.calendar != .denied else { prompt = .calendar; return }
        Task {
            if permissions.calendar == .notDetermined {
                // Don't Allow in iOS's own prompt just leaves the switch off.
                guard await permissions.requestCalendar() else { return }
            }
            preferences.calendarEnabled = true
            preferences.notifications.digests.plans = true
        }
    }

    // MARK: Turning on

    /// A switch that needs only notifications.
    private func isOn(_ isActive: Bool, _ choice: Binding<Bool>) -> Binding<Bool> {
        Binding(get: { isActive }, set: { on in
            guard on else { choice.wrappedValue = false; return }
            Task { if await allowNotifications() { choice.wrappedValue = true } }
        })
    }

    /// iOS's prompt the first time, and the way to iOS Settings when it was refused before.
    private func allowNotifications() async -> Bool {
        switch permissions.notifications {
        case .granted: return true
        case .notDetermined: return await permissions.requestNotifications()
        case .denied:
            prompt = .notifications
            return false
        }
    }
}

/// Which kinds nudge: every kind with a place, all picked at first.
struct NudgeCategoriesView: View {
    @Environment(Preferences.self) private var preferences

    private var picked: Set<ExperienceCategory> { preferences.notifications.pickedCategories }
    private var allPicked: Bool { picked.count == NotificationSettings.nearbyCategories.count }

    var body: some View {
        List {
            Section {
                ForEach(NotificationSettings.nearbyCategories, id: \.self) { category in
                    row(category)
                }
            } header: {
                HStack {
                    Text("Nudge me about")
                        .font(.body(15, relativeTo: .subheadline))
                        .foregroundStyle(Color.slate)
                    Spacer()
                    Button(allPicked ? "Clear all" : "Select all") {
                        preferences.notifications.nearby.skippedCategories = allPicked ? Set(NotificationSettings.nearbyCategories) : []
                    }
                    .font(.body(15, weight: .medium, relativeTo: .subheadline))
                    .foregroundStyle(Color.cobalt)
                    .frame(minHeight: 44)
                }
                .textCase(nil)
            } footer: {
                if picked.isEmpty { SectionFooter("With none picked, no nearby nudges are sent.") }
            }
        }
        .scrollContentBackground(.hidden)
        .background(Color.groupedBackground)
        .navigationTitle("Categories")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func row(_ category: ExperienceCategory) -> some View {
        let isPicked = picked.contains(category)
        return Button {
            if isPicked {
                preferences.notifications.nearby.skippedCategories.insert(category)
            } else {
                preferences.notifications.nearby.skippedCategories.remove(category)
            }
        } label: {
            HStack(spacing: 12) {
                CategoryDot(category: category)
                Text(category.label)
                    .font(.bodyMedium)
                    .foregroundStyle(Color.ink)
                Spacer()
                Image(systemName: "checkmark")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Color.cobalt)
                    .opacity(isPicked ? 1 : 0)
                    .accessibilityHidden(true)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isPicked ? .isSelected : [])
        .accessibilityIdentifier("notifications.category.\(category.rawValue)")
    }
}
