import SwiftUI

/// B3 "3 of 6": Photos, Calendar and a disabled Instagram card. "Allow full access" shows the iOS Photos prompt.
struct SourcesStep: View {
    let onBack: () -> Void
    let onContinue: () -> Void

    @Environment(PermissionCenter.self) private var permissions
    @Environment(Preferences.self) private var preferences
    @Environment(PhotoScanner.self) private var scanner
    @State private var isRequesting = false
    @State private var showGoogleAccounts = false
    @State private var showPhotoAccess = false
    @Environment(\.openURL) private var openURL

    private var photoDecided: Bool { permissions.photos != .notDetermined }

    var body: some View {
        OnboardingStepScaffold(step: 3, title: "Where do your experiences come from?", onBack: onBack, sheetSpacing: 10) {
            SourceCard(
                appIcon: .photos,
                title: "Photos",
                subtitle: photoSubtitle,
                note: permissions.photos == .notDetermined ? "With full access, you choose how far back exp. reads." : nil,
                isSelected: permissions.photos.canScan && preferences.photosEnabled,
                action: photoCardTapped
            )
            if permissions.photos == .full && preferences.photosEnabled {
                LookbackCard()
            }
            if permissions.photos.canScan && preferences.photosEnabled {
                HomeCard()
                CameraLocationTip()
            }
            SourceCard(
                appIcon: .calendar,
                title: "Apple Calendar",
                subtitle: "Plan around your week",
                isSelected: preferences.calendarEnabled && permissions.calendar != .denied,
                action: toggleCalendar
            )
            SourceCard(
                usesGoogleLogo: true,
                title: "Google Calendar",
                subtitle: googleSubtitle,
                isSelected: preferences.googleCalendarEnabled && !preferences.googleAccountIDs.isEmpty && permissions.calendar == .granted,
                action: toggleGoogleCalendar
            )
            InstagramCard()
        } footer: {
            if photoDecided {
                Button("Continue", action: onContinue)
                    .buttonStyle(.primary)
            } else {
                Button("Allow full access") { requestPhotos(advance: true) }
                    .buttonStyle(.primary)
                    .disabled(isRequesting)
                Button("Not now", action: onContinue)
                    .buttonStyle(.secondary)
            }
        }
        .sheet(isPresented: $showPhotoAccess) {
            PhotoAccessSheet()
                .presentationDetents([.height(440)])
        }
        .sheet(isPresented: $showGoogleAccounts) {
            GoogleAccountsSheet()
                .presentationDetents([.medium, .large])
        }
    }

    private var photoSubtitle: String {
        if permissions.photos.canScan && !preferences.photosEnabled { return "Off. Tap to choose selected photos or full access." }
        return switch permissions.photos {
        case .limited: "Only the photos you picked."
        case .none: "No access. You can still share photos into exp."
        default: "Snaps and screenshots, newest first."
        }
    }

    /// `advance` is true from the main button: once iOS's prompt is answered, the flow moves on.
    /// Tapping the Photos card asks too but stays here, so Calendar can still be picked.
    private func requestPhotos(advance: Bool) {
        isRequesting = true
        Task {
            let access = await permissions.requestPhotos()
            isRequesting = false
            preferences.photosEnabled = access.canScan
            // Start reading right away so You're set can show progress.
            if access.canScan { scanner.start() }
            // With full access, stay so "How far back?" can be set; Continue then moves on.
            if advance && access != .full { await OnboardingAdvance.afterPrompt(onContinue) }
        }
    }

    private var googleSubtitle: String {
        if preferences.googleCalendarEnabled, permissions.calendar == .granted,
           let names = preferences.googleAccountNames(in: permissions.calendarAccounts) {
            return names
        }
        return "Through the Google account on your iPhone"
    }

    /// The first time, iOS's own prompt offers Don't Allow / Limit Access / Allow Full Access.
    /// After that (including after a reset), the card asks again with exp.'s Off / Selected / Full sheet,
    /// since iOS only prompts once per install.
    private func photoCardTapped() {
        if permissions.photos == .notDetermined {
            requestPhotos(advance: false)
        } else {
            showPhotoAccess = true
        }
    }

    private func toggleCalendar() {
        toggle(\.calendarEnabled)
    }

    /// Selecting asks for calendar access if needed, then which of the iPhone's accounts are Google.
    private func toggleGoogleCalendar() {
        if preferences.googleCalendarEnabled && !preferences.googleAccountIDs.isEmpty && permissions.calendar == .granted {
            preferences.googleCalendarEnabled = false
            return
        }
        switch permissions.calendar {
        case .granted:
            showGoogleAccounts = true
        case .notDetermined:
            Task {
                if await permissions.requestCalendar() { showGoogleAccounts = true }
            }
        case .denied:
            openURL(UIApplication.settingsURL)
        }
    }

    /// Both calendar cards share one iOS permission (full access to events).
    private func toggle(_ key: ReferenceWritableKeyPath<Preferences, Bool>) {
        if preferences[keyPath: key] && permissions.calendar != .denied {
            preferences[keyPath: key] = false
            return
        }
        switch permissions.calendar {
        case .granted:
            preferences[keyPath: key] = true
            permissions.refreshCalendarSources()
        case .notDetermined:
            preferences[keyPath: key] = true
            Task {
                let granted = await permissions.requestCalendar()
                if !granted { preferences[keyPath: key] = false }
            }
        case .denied:
            openURL(UIApplication.settingsURL)
        }
    }
}

/// Full-width selectable card with a check dot.
private struct SourceCard: View {
    var appIcon: AppIcon?
    var usesGoogleLogo = false
    let title: String
    let subtitle: String
    var note: String?
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    if let appIcon {
                        AppIconView(icon: appIcon, size: 32)
                    } else if usesGoogleLogo {
                        GoogleLogo(size: 20)
                            .frame(width: 32, height: 32)
                            .background(.white, in: .rect(cornerRadius: 32 * 0.225, style: .continuous))
                            .overlay {
                                RoundedRectangle(cornerRadius: 32 * 0.225, style: .continuous)
                                    .strokeBorder(Color.black.opacity(0.08), lineWidth: 0.5)
                            }
                    }
                    Spacer()
                    CheckDot(isOn: isSelected)
                }
                Text(title)
                    .font(.rowTitle)
                    .foregroundStyle(Color.ink)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(Color.slate)
                    .fixedSize(horizontal: false, vertical: true)
                if let note {
                    Text(note)
                        .font(.captionSmall)
                        .foregroundStyle(Color.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .multilineTextAlignment(.leading)
            .padding(14)
            .frame(maxWidth: .infinity, minHeight: 118, alignment: .topLeading)
            .background(isSelected ? Color.tint : .white, in: .rect(cornerRadius: Radius.card, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
                    .strokeBorder(isSelected ? Color.cobalt : .border, lineWidth: 2)
            }
            .contentShape(.rect(cornerRadius: Radius.card))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .animation(.snappy, value: isSelected)
    }
}

private struct CheckDot: View {
    let isOn: Bool

    var body: some View {
        Circle()
            .fill(isOn ? Color.cobalt : .clear)
            .overlay(Circle().strokeBorder(isOn ? Color.cobalt : .unselectedDot, lineWidth: 2))
            .frame(width: 24, height: 24)
            .overlay {
                if isOn {
                    Image(systemName: "checkmark")
                        .font(.system(size: 11, weight: .heavy))
                        .foregroundStyle(.white)
                }
            }
    }
}

/// Greyed out and disabled in v1, with no "coming soon" label.
private struct InstagramCard: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                AppIconView(icon: .instagram, size: 32)
                    .opacity(0.55)
                Spacer()
                Circle()
                    .fill(Color(hex: 0xE9EBF3))
                    .overlay(Circle().strokeBorder(Color(hex: 0xD5D9E8), lineWidth: 2))
                    .frame(width: 24, height: 24)
            }
            Text("Instagram")
                .font(.rowTitle)
            Text("Posts and reels you save or like")
                .font(.caption)
        }
        .foregroundStyle(Color.muted)
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.disabledBackground, in: .rect(cornerRadius: Radius.card, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
                .strokeBorder(Color.border, lineWidth: 2)
        }
        .accessibilityElement(children: .combine)
        .accessibilityValue("Not available")
    }
}
