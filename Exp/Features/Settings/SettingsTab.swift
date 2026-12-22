import SwiftUI

/// Grouped list on #F2F3F8 with white cards and a 30 pt coloured tile on each row.
/// Every permission from onboarding can be changed here.
struct SettingsTab: View {
    @Environment(AppModel.self) private var model
    @Environment(Preferences.self) private var preferences
    @Environment(PermissionCenter.self) private var permissions
    @Environment(LocationService.self) private var location
    @Environment(PhotoScanner.self) private var scanner
    @Environment(UsageLedger.self) private var usage
    @Environment(\.openURL) private var openURL

    @State private var showPhotoAccess = false
    @State private var showGoogleAccounts = false
    @State private var confirmReset = false
    @State private var settingsPrompt: SettingsPrompt?
    @State private var keysVersion = 0
    @State private var confirmRescan = false
    @State private var rescanCounts = (nothingFound: 0, all: 0)

    var body: some View {
        @Bindable var preferences = preferences

        NavigationStack {
            List {
                sourcesSection
                notificationsSection(preferences: $preferences)
                aiSection
                helpSection
                #if DEBUG
                Section {
                    SettingsRow(systemImage: "tag", tint: .tileWeekly, title: "Photo tagging", subtitle: "Correct what exp. reads") {
                        Toggle("Photo tagging", isOn: Bindable(model.tagging).isOn)
                            .labelsHidden()
                            .accessibilityIdentifier("settings.photoTagging")
                    }
                    if model.tagging.isOn {
                        NavigationLink(value: SettingsRoute.tagPhotos) {
                            SubSettingRow(title: "Tag photos") {
                                PillLabel(text: "\(model.tagging.entries.count) tagged", symbol: "chevron.right")
                            }
                        }
                        .navigationLinkIndicatorVisibility(.hidden)
                        .accessibilityIdentifier("settings.tagPhotos")
                    }
                    Button(role: .destructive) { confirmReset = true } label: {
                        Text("Reset app")
                            .font(.bodyMedium)
                            .frame(maxWidth: .infinity)
                    }
                    .accessibilityIdentifier("settings.resetApp")
                    // Attached to the button so the iOS 27 popover points at it.
                    .confirmationDialog("Reset exp.?", isPresented: $confirmReset, titleVisibility: .visible) {
                        Button("Reset and start onboarding", role: .destructive) {
                            Task { await model.resetForDevelopment() }
                        }
                    } message: {
                        Text("Deletes your experiences, photo tags, API keys and settings, and starts onboarding again, where exp. asks about each source again. iOS remembers its own permission answers until the app is deleted.")
                    }
                } header: {
                    SectionHeader("Developer")
                } footer: {
                    SectionFooter("Only in developer builds. Photo tagging adds tools to every photo, so you can correct exp. and export the result for Claude. Reset app starts again from onboarding.")
                }
                #endif
                Section {
                    Text("exp. \(Bundle.main.shortVersion)")
                        .font(.caption)
                        .foregroundStyle(Color.muted)
                        .frame(maxWidth: .infinity)
                        .listRowBackground(Color.clear)
                }
            }
            .scrollContentBackground(.hidden)
            .background(Color.groupedBackground)
            .navigationTitle("Settings")
            // Large title in the toolbar row: sits higher than the default large title, which iOS 27 pushes down.
            .toolbarTitleDisplayMode(.inlineLarge)
            .navigationDestination(for: SettingsRoute.self) { route in
                switch route {
                case .faq(let open): FAQView(initiallyOpen: open)
                case .provider: ProviderPickerView()
                case .keys: APIKeysView(onChange: { provider in
                    keysVersion += 1
                    // A new key for the provider in use carries on what a rejected one stopped.
                    if provider == preferences.aiProvider { model.resumeReading() }
                })
                case .home: HomeLocationView()
                case .lookback: LookbackView()
                case .failed: FailedPhotosView()
                case .usage: UsageView()
                #if DEBUG
                case .tagPhotos: TagPhotosView()
                #endif
                }
            }
            .sheet(isPresented: $showPhotoAccess) {
                PhotoAccessSheet()
                    .presentationDetents([.height(440)])
            }
            .alert(
                settingsPrompt?.title ?? "",
                isPresented: Binding(get: { settingsPrompt != nil }, set: { if !$0 { settingsPrompt = nil } }),
                presenting: settingsPrompt
            ) { prompt in
                Button("Open iOS Settings") { openURL(UIApplication.settingsURL) }
                Button(prompt.isRemoval ? "Keep access" : "Not now", role: .cancel) {}
            } message: { prompt in
                Text(prompt.message)
            }
            .onAppear {
                scanner.refreshFailedCount()
                model.refreshFailedShares()
            }
            .onChange(of: preferences.morningDigestEnabled) { replan() }
            .onChange(of: preferences.morningHour) { replan() }
            .onChange(of: preferences.weeklyDigestEnabled) { replan() }
            .onChange(of: preferences.weeklyDay) { replan() }
            .onChange(of: preferences.nearbyNudgesEnabled) { replan() }
            .onChange(of: preferences.calendarEnabled) { replan() }
            .onChange(of: preferences.googleCalendarEnabled) { replan() }
            .onChange(of: preferences.googleAccountIDs) { replan() }
            .sheet(isPresented: $showGoogleAccounts) {
                GoogleAccountsSheet()
                    .presentationDetents([.medium, .large])
            }
        }
        .tabTitleDrop(background: Color.groupedBackground)
    }

    // MARK: Sources

    private var sourcesSection: some View {
        Section {
            SettingsRow(systemImage: SettingsIcon.photos, tint: .white, title: "Photos", subtitle: photoAccessSubtitle) {
                Toggle("Photos", isOn: Binding(
                    get: { preferences.photosEnabled && permissions.photos.canScan },
                    set: setPhotos
                ))
                .labelsHidden()
            }
            if preferences.photosEnabled && permissions.photos.canScan {
                Button { showPhotoAccess = true } label: {
                    SubSettingRow(title: "Access") {
                        PillLabel(text: permissions.photos == .limited ? "Selected photos" : "Full access")
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("settings.photoAccess")

                NavigationLink(value: SettingsRoute.home) {
                    SubSettingRow(title: "Home") {
                        PillLabel(text: preferences.homeLocation?.name ?? "Not set", symbol: "chevron.right")
                    }
                }
                .navigationLinkIndicatorVisibility(.hidden)
                .accessibilityIdentifier("settings.homeLocation")
            }

            SettingsRow(systemImage: SettingsIcon.calendar, tint: .white, title: "Apple Calendar") {
                Toggle("Apple Calendar", isOn: Binding(
                    get: { preferences.calendarEnabled && permissions.calendar == .granted },
                    set: { setCalendar($0, key: \.calendarEnabled) }
                ))
                .labelsHidden()
            }

            SettingsRow(systemImage: SettingsIcon.google, tint: .white, title: "Google Calendar") {
                Toggle("Google Calendar", isOn: Binding(
                    get: { preferences.googleCalendarEnabled && !preferences.googleAccountIDs.isEmpty && permissions.calendar == .granted },
                    set: setGoogleCalendar
                ))
                .labelsHidden()
            }
            if preferences.googleCalendarEnabled && !preferences.googleAccountIDs.isEmpty && permissions.calendar == .granted {
                Button { showGoogleAccounts = true } label: {
                    SubSettingRow(title: "Accounts") {
                        HStack(spacing: 6) {
                            Text(preferences.googleAccountNames(in: permissions.calendarAccounts) ?? "None")
                                .font(.body(13, relativeTo: .footnote))
                                .foregroundStyle(Color.cobalt)
                                .lineLimit(1)
                            Image(systemName: "chevron.right")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(Color.muted)
                        }
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
            }

            SettingsRow(systemImage: SettingsIcon.instagram, tint: .white, title: "Instagram") {
                Toggle("Instagram", isOn: .constant(false))
                    .labelsHidden()
                    .disabled(true)
            }
            .opacity(0.45)
            .accessibilityValue("Not available")
        } header: {
            SectionHeader("Sources")
        } footer: {
            SectionFooter("exp. reads photos newest first, back to the time set under Reading photos › How far back. For better places, turn on location for Camera in iOS Settings › Privacy & Security › Location Services › Camera, and set Home for photos that have no location. Google Calendar is read through the Google accounts added in iOS Settings › Apps › Calendar › Calendar Accounts.")
        }
    }

    /// Access level under the Photos title.
    private var photoAccessSubtitle: String? {
        switch permissions.photos {
        case .notDetermined: nil
        case .none: "No access in iOS"
        case .full, .limited: preferences.photosEnabled ? nil : "Off"
        }
    }

    private func setGoogleCalendar(_ on: Bool) {
        guard on else {
            preferences.googleCalendarEnabled = false
            offerToRemoveCalendarAccess()
            return
        }
        switch permissions.calendar {
        case .granted:
            showGoogleAccounts = true
        case .notDetermined:
            Task { if await permissions.requestCalendar() { showGoogleAccounts = true } }
        case .denied:
            settingsPrompt = .calendar
        }
    }

    /// Turning Photos on always asks which level (Off / Selected / Full). The first time that's
    /// iOS's own prompt; after that it's exp.'s sheet, which sends you to iOS Settings when iOS has to change.
    /// Turning it off stops exp. reading photos and offers to remove iOS access too.
    private func setPhotos(_ on: Bool) {
        guard on else {
            preferences.photosEnabled = false
            Task { await model.scanner.cancel() }
            if permissions.photos.canScan { settingsPrompt = .removePhotos }
            return
        }
        switch permissions.photos {
        case .notDetermined:
            Task {
                let access = await permissions.requestPhotos()
                preferences.photosEnabled = access.canScan
                if access.canScan { model.scanner.start() }
            }
        case .full, .limited, .none:
            showPhotoAccess = true
        }
    }

    private func setCalendar(_ on: Bool, key: ReferenceWritableKeyPath<Preferences, Bool>) {
        guard on else {
            preferences[keyPath: key] = false
            offerToRemoveCalendarAccess()
            return
        }
        switch permissions.calendar {
        case .granted:
            preferences[keyPath: key] = true
            permissions.refreshCalendarSources()
        case .notDetermined:
            Task { preferences[keyPath: key] = await permissions.requestCalendar() }
        case .denied:
            settingsPrompt = .calendar
        }
    }

    // MARK: Notifications

    private func notificationsSection(preferences: Bindable<Preferences>) -> some View {
        Section {
            SettingsRow(systemImage: "sun.max", tint: .tileMorning, title: "Morning digest") {
                Toggle("Morning digest", isOn: notificationBinding(preferences.morningDigestEnabled))
                    .labelsHidden()
            }
            if notificationBinding(preferences.morningDigestEnabled).wrappedValue {
                CompactMenuRow(
                    "Time",
                    accessibilityTitle: "Morning digest time",
                    identifier: "settings.morningTime",
                    selection: preferences.morningHour,
                    options: DigestHour.allCases,
                    label: \.label
                )
            }

            SettingsRow(systemImage: "calendar.badge.clock", tint: .tileWeekly, title: "Weekly digest") {
                Toggle("Weekly digest", isOn: notificationBinding(preferences.weeklyDigestEnabled))
                    .labelsHidden()
            }
            if notificationBinding(preferences.weeklyDigestEnabled).wrappedValue {
                CompactMenuRow(
                    "Day",
                    accessibilityTitle: "Weekly digest day",
                    identifier: "settings.weeklyDay",
                    selection: preferences.weeklyDay,
                    options: DigestDay.allCases,
                    label: \.fullLabel
                )
            }

            SettingsRow(systemImage: "mappin", tint: .tileNearby, title: "Nearby nudges", subtitle: location.access.settingsLabel) {
                Toggle("Nearby nudges", isOn: Binding(
                    get: { preferences.wrappedValue.nearbyNudgesEnabled && location.access.isAuthorized },
                    set: setNearby
                ))
                .labelsHidden()
            }
        } header: {
            SectionHeader("Notifications")
        } footer: {
            if permissions.notifications == .denied {
                SectionFooter("Notifications are off for exp. Turn them on in iOS Settings to get digests and nudges.")
            }
        }
    }

    /// A digest toggle that asks for notification permission the first time, or points to iOS Settings.
    private func notificationBinding(_ binding: Binding<Bool>) -> Binding<Bool> {
        Binding(
            get: { binding.wrappedValue && permissions.notifications == .granted },
            set: { on in
                guard on else { binding.wrappedValue = false; return }
                switch permissions.notifications {
                case .granted: binding.wrappedValue = true
                case .notDetermined: Task { binding.wrappedValue = await permissions.requestNotifications() }
                case .denied: settingsPrompt = .notifications
                }
            }
        )
    }

    /// Both calendar rows share one iOS permission: offer to remove it once neither uses it.
    private func offerToRemoveCalendarAccess() {
        if !preferences.calendarEnabled && !preferences.googleCalendarEnabled && permissions.calendar == .granted {
            settingsPrompt = .removeCalendar
        }
    }

    private func setNearby(_ on: Bool) {
        guard on else {
            preferences.nearbyNudgesEnabled = false
            if location.access.isAuthorized { settingsPrompt = .removeLocation }
            return
        }
        switch location.access {
        case .whenInUse, .always:
            preferences.nearbyNudgesEnabled = true
            if permissions.notifications == .notDetermined {
                Task { await permissions.requestNotifications() }
            }
        case .notDetermined:
            Task { preferences.nearbyNudgesEnabled = await location.requestWhenInUse().isAuthorized }
        case .denied:
            settingsPrompt = .location
        }
    }

    // MARK: Reading photos

    private var aiSection: some View {
        Section {
            NavigationLink(value: SettingsRoute.provider) {
                SettingsRow(systemImage: "sparkle", tint: .ink, title: "Read photos with") {
                    Text(preferences.aiProvider.displayName)
                        .font(.body(15, relativeTo: .subheadline))
                        .foregroundStyle(Color.muted)
                }
            }
            NavigationLink(value: SettingsRoute.keys) {
                SettingsRow(systemImage: "key", tint: .slate, title: "Your API keys") {
                    Text(keysSummary)
                        .font(.body(15, relativeTo: .subheadline))
                        .foregroundStyle(Color.muted)
                }
            }
            if usage.hasPaidUsage {
                NavigationLink(value: SettingsRoute.usage) {
                    SettingsRow(systemImage: "gauge", tint: .tileNearby, title: "Usage this month") {
                        Text(Money.approx(usage.spentThisMonth()))
                            .font(.body(15, relativeTo: .subheadline))
                            .foregroundStyle(Color.muted)
                    }
                }
                .accessibilityIdentifier("settings.usage")
            }
            // Only with full access: Selected photos reads every picked photo however old, and without access
            // there's nothing to count.
            if permissions.photos == .full {
                NavigationLink(value: SettingsRoute.lookback) {
                    SettingsRow(systemImage: "clock.arrow.circlepath", tint: .navy, title: "How far back") {
                        Text(preferences.scanRange.label)
                            .font(.body(15, relativeTo: .subheadline))
                            .foregroundStyle(Color.muted)
                    }
                }
                .accessibilityIdentifier("settings.lookback")
            }
            if scanner.failedCount + model.failedShares.count > 0 {
                NavigationLink(value: SettingsRoute.failed) {
                    SettingsRow(systemImage: "exclamationmark.triangle.fill", tint: .alertOrange, title: "Couldn’t read") {
                        Text(FailedCount.label(photos: scanner.failedCount, shares: model.failedShares.count))
                            .font(.body(15, relativeTo: .subheadline))
                            .foregroundStyle(Color.muted)
                    }
                }
                .accessibilityIdentifier("settings.failed")
            }
            Button {
                Task {
                    rescanCounts = (await scanner.rescanCount(.nothingFound), await scanner.rescanCount(.all))
                    #if DEBUG
                    // UI tests: `-uitest.rescanCounts "100,1240"` stands in for a library (tests keep Photos off).
                    let seeded = (UserDefaults.standard.string(forKey: "uitest.rescanCounts") ?? "")
                        .split(separator: ",").compactMap { Int($0) }
                    if seeded.count == 2 { rescanCounts = (seeded[0], seeded[1]) }
                    #endif
                    confirmRescan = true
                }
            } label: {
                SettingsRow(systemImage: "arrow.clockwise", tint: .cobalt, title: "Rescan photos") { EmptyView() }
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("settings.rescan")
            .confirmationDialog("Rescan photos?", isPresented: $confirmRescan, titleVisibility: .visible) {
                // One-line titles: iOS draws only a button's first line here, so the estimates go in the message.
                Button("Photos with nothing found") {
                    Task { await scanner.rescan(.nothingFound) }
                }
                Button("All photos") {
                    Task { await scanner.rescan(.all) }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(rescanMessage)
            }
        } header: {
            SectionHeader("Reading photos")
        } footer: {
            SectionFooter("Apple reads photos on your iPhone for free. With your own Claude, Gemini or OpenAI key, each photo is sent to that provider and billed to your key.")
        }
    }

    /// "Photos with nothing found: 420 photos · ≈ $5.21 · about 21 min" (no cost with Apple), one line in the
    /// dialog's message per choice.
    private func rescanEstimate(_ title: String, photos: Int) -> String {
        let provider = preferences.aiProvider
        var parts = ["\(ScanEstimate.count(photos)) photos"]
        if provider.needsKey { parts.append(Money.approx(usage.estimate(photos: photos, provider: provider))) }
        parts.append(ScanEstimate.duration(photos: photos, secondsPerPhoto: Pricing.secondsPerPhoto(provider)))
        var line = parts.joined(separator: " · ")
        // Only one scope over what's left: say so on that one.
        let over = overLimit(rescanCounts.nothingFound) != overLimit(rescanCounts.all) && overLimit(photos)
        if over, let left = usage.leftThisMonth(), let limit = usage.monthlyLimit {
            line += "\nThis costs more than the \(Money.plain(left)) left of your \(Money.limit(limit)) monthly limit. exp. pauses at the limit and carries on \(usage.nextResetLabel())."
        }
        return "\(title): \(line)"
    }

    private func overLimit(_ photos: Int) -> Bool {
        let provider = preferences.aiProvider
        guard provider.needsKey, let left = usage.leftThisMonth() else { return false }
        return usage.estimate(photos: photos, provider: provider) > left
    }

    private var rescanMessage: String {
        let provider = preferences.aiProvider
        var text = "exp. reads your last \(preferences.scanRange.phrase ?? "") of photos again with \(provider.displayName). Your experiences stay; anything new is added and repeats are merged."
        if preferences.scanRange == .all {
            text = "exp. reads all your photos again with \(provider.displayName). Your experiences stay; anything new is added and repeats are merged."
        }
        if overLimit(rescanCounts.nothingFound) && overLimit(rescanCounts.all), let left = usage.leftThisMonth(), let limit = usage.monthlyLimit {
            text += " Both cost more than the \(Money.plain(left)) left of your \(Money.limit(limit)) monthly limit. exp. pauses at the limit and carries on \(usage.nextResetLabel())."
        }
        text += "\n\n" + rescanEstimate("Photos with nothing found", photos: rescanCounts.nothingFound)
        text += "\n" + rescanEstimate("All photos", photos: rescanCounts.all)
        return text
    }

    private var keysSummary: String {
        _ = keysVersion
        let names = AIProvider.keyed.filter { KeychainStore.shared.hasKey(for: $0) }.map(\.displayName)
        return names.isEmpty ? "None" : names.formatted(.list(type: .and, width: .narrow))
    }

    // MARK: Help

    private var helpSection: some View {
        Section {
            // Privacy is covered in the FAQ ("Is my data private?"), so there's one place for help.
            NavigationLink(value: SettingsRoute.faq(open: nil)) {
                SettingsRow(systemImage: "questionmark.circle", tint: .cobalt, title: "FAQ") { EmptyView() }
            }
        } header: {
            SectionHeader("Help")
        }
    }

    private func replan() {
        Task { await model.refreshPlans() }
    }
}

enum SettingsRoute: Hashable {
    case faq(open: Int?)
    case provider
    case keys
    case home
    case lookback
    case failed
    case usage
    #if DEBUG
    case tagPhotos
    #endif
}

private enum SettingsPrompt: String, Identifiable {
    case calendar, notifications, location
    /// After turning a source off while iOS still allows it: iOS only lets the person remove access.
    case removePhotos, removeCalendar, removeLocation

    var id: String { rawValue }

    var isRemoval: Bool { [.removePhotos, .removeCalendar, .removeLocation].contains(self) }

    var title: String {
        switch self {
        case .calendar: "Calendar access is off"
        case .notifications: "Notifications are off"
        case .location: "Location is off"
        case .removePhotos: "Remove photo access too?"
        case .removeCalendar: "Remove calendar access too?"
        case .removeLocation: "Remove location access too?"
        }
    }

    var message: String {
        switch self {
        case .calendar: "Allow exp. to see your calendar in iOS Settings so digests can plan around your free time."
        case .notifications: "Allow notifications for exp. in iOS Settings to get your digests and nearby nudges."
        case .location: "Allow location for exp. in iOS Settings, then choose Always so nudges work with the app closed."
        case .removePhotos: "exp. has stopped reading your photos. iOS still allows access; set Photos to None in iOS Settings to remove it, and iOS will ask again next time."
        case .removeCalendar: "exp. has stopped reading your calendars. To remove access completely, turn off Calendars for exp. in iOS Settings."
        case .removeLocation: "Nearby nudges are off. To remove location access completely, set Location to Never in iOS Settings."
        }
    }
}

// MARK: - Row building blocks

/// Icon tile, title (with optional subtitle) and a trailing accessory. With `menu`, tapping the title opens it.
struct SettingsRow<Accessory: View, MenuContent: View>: View {
    let systemImage: String
    let tint: Color
    let title: String
    var subtitle: String?
    var menu: (() -> MenuContent)?
    @ViewBuilder var accessory: Accessory

    init(
        systemImage: String,
        tint: Color,
        title: String,
        subtitle: String? = nil,
        menu: (() -> MenuContent)?,
        @ViewBuilder accessory: () -> Accessory
    ) {
        self.systemImage = systemImage
        self.tint = tint
        self.title = title
        self.subtitle = subtitle
        self.menu = menu
        self.accessory = accessory()
    }

    var body: some View {
        HStack(spacing: 12) {
            if systemImage == SettingsIcon.google {
                // Google's own colours on a white tile, outlined so it doesn't float on the white card.
                GoogleLogo(size: 18)
                    .frame(width: 30, height: 30)
                    .background(.white, in: .rect(cornerRadius: Radius.settingsIcon, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: Radius.settingsIcon, style: .continuous)
                            .strokeBorder(Color.border, lineWidth: 1)
                    }
            } else if let app = SettingsIcon.app(systemImage) {
                AppIconView(icon: app, size: 30)
            } else {
                IconTile(systemImage: systemImage, background: tint, size: 30, cornerRadius: Radius.settingsIcon, glyphSize: 15)
            }
            if let menu {
                Menu {
                    menu()
                } label: {
                    labels.contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityHint("Changes the \(title.lowercased()) schedule")
            } else {
                labels
            }
            accessory
        }
        .frame(minHeight: 44)
        .contentShape(.rect)
    }

    private var labels: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title)
                .font(.bodyMedium)
                .foregroundStyle(Color.ink)
            if let subtitle {
                Text(subtitle)
                    .font(.captionSmall)
                    .foregroundStyle(Color.muted)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // Separators start under the title, whatever the icon draws (the calendar icon has text).
        .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
    }
}

enum SettingsIcon {
    /// Pass as `systemImage` to draw the Google "G" tile instead of an SF Symbol.
    static let google = "exp.google.logo"
    static let photos = "exp.app.photos"
    static let calendar = "exp.app.calendar"
    static let instagram = "exp.app.instagram"

    static func app(_ name: String) -> AppIcon? {
        name.hasPrefix("exp.app.") ? AppIcon(rawValue: String(name.dropFirst("exp.app.".count))) : nil
    }
}

/// A setting that belongs to the row above it (a digest's time or day, Google's accounts):
/// indented to the parent's title, with the current value and a dropdown.
private struct SubSettingRow<Value: View>: View {
    let title: String
    @ViewBuilder var value: Value

    var body: some View {
        HStack(spacing: 8) {
            Text(title)
                .font(.body(13, relativeTo: .footnote))
                .foregroundStyle(Color.muted)
            Spacer()
            value
        }
        .padding(.leading, 45)
        .frame(minHeight: 30)
        .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 6, trailing: 16))
    }
}

/// The pill a sub-setting shows its value in.
private struct PillLabel: View {
    let text: String
    var symbol = "chevron.up.chevron.down"

    var body: some View {
        HStack(spacing: 4) {
            Text(text)
                .font(.body(13, relativeTo: .footnote).weight(.medium))
                .lineLimit(1)
            Image(systemName: symbol)
                .font(.system(size: 9, weight: .semibold))
        }
        .foregroundStyle(Color.cobalt)
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(Color.tint, in: .capsule)
        .contentShape(.capsule)
    }
}

/// A sub-row whose whole width opens a menu of options (Time, Day), like the Access, Home and
/// Accounts rows: the label on the left, the current value in a compact pill on the right.
private struct CompactMenuRow<Option: Hashable & Identifiable>: View {
    let title: String
    let accessibilityTitle: String
    let identifier: String
    @Binding var selection: Option
    let options: [Option]
    let label: KeyPath<Option, String>

    init(_ title: String, accessibilityTitle: String, identifier: String, selection: Binding<Option>, options: [Option], label: KeyPath<Option, String>) {
        self.title = title
        self.accessibilityTitle = accessibilityTitle
        self.identifier = identifier
        self._selection = selection
        self.options = options
        self.label = label
    }

    var body: some View {
        // The visible row stays a plain SubSettingRow (so its list insets and its "Time"/"Day" text are
        // unchanged); a clear Menu laid over the whole row makes all of it the tap target.
        SubSettingRow(title: title) {
            // The Menu below already reads the value out; don't read it twice.
            PillLabel(text: selection[keyPath: label]).accessibilityHidden(true)
        }
        .overlay {
            Menu {
                Picker(accessibilityTitle, selection: $selection) {
                    ForEach(options) { Text($0[keyPath: label]).tag($0) }
                }
            } label: {
                Color.clear.contentShape(.rect)
            }
            .accessibilityLabel(accessibilityTitle)
            .accessibilityValue(selection[keyPath: label])
            .accessibilityIdentifier(identifier)
            // Reach over SubSettingRow's list insets (4 pt above, 6 pt below) so the whole row is the target.
            .padding(.top, -4)
            .padding(.bottom, -6)
        }
    }
}

extension SettingsRow where MenuContent == EmptyView {
    init(
        systemImage: String,
        tint: Color,
        title: String,
        subtitle: String? = nil,
        @ViewBuilder accessory: () -> Accessory
    ) {
        self.init(systemImage: systemImage, tint: tint, title: title, subtitle: subtitle, menu: nil, accessory: accessory)
    }
}

private struct ValueChevron: View {
    let value: String

    var body: some View {
        HStack(spacing: 8) {
            Text(value)
                .font(.body(15, relativeTo: .subheadline))
                .foregroundStyle(Color.muted)
            Image(systemName: "chevron.right")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color.disabledForeground)
        }
    }
}

struct SectionHeader: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.body(13, weight: .semibold, relativeTo: .footnote))
            .tracking(0.5)
            .textCase(.uppercase)
            .foregroundStyle(Color.muted)
    }
}

struct SectionFooter: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(Color.muted)
    }
}

extension Bundle {
    var shortVersion: String {
        object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
    }
}
