import SwiftUI

/// The alerts that point to iOS Settings, on Settings and Settings › Notifications.
enum SettingsPrompt: String, Identifiable {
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
        case .calendar: "Allow exp. to see your calendar in iOS Settings so digests can suggest saved places near your plans."
        case .notifications: "Allow notifications for exp. in iOS Settings, then turn on the ones you want."
        case .location: "Allow location for exp. in iOS Settings, then choose Always so nudges work with the app closed."
        case .removePhotos: "exp. has stopped reading your photos. iOS still allows access; set Photos to None in iOS Settings to remove it, and iOS will ask again next time."
        case .removeCalendar: "exp. has stopped reading your calendars. To remove access completely, turn off Calendars for exp. in iOS Settings."
        case .removeLocation: "Nearby nudges are off. To remove location access completely, set Location to Never in iOS Settings."
        }
    }
}

extension View {
    func settingsPrompt(_ prompt: Binding<SettingsPrompt?>) -> some View { modifier(SettingsPromptAlert(prompt: prompt)) }
}

private struct SettingsPromptAlert: ViewModifier {
    @Binding var prompt: SettingsPrompt?
    @Environment(\.openURL) private var openURL

    func body(content: Content) -> some View {
        content.alert(
            prompt?.title ?? "",
            isPresented: Binding(get: { prompt != nil }, set: { if !$0 { prompt = nil } }),
            presenting: prompt
        ) { prompt in
            Button("Open iOS Settings") { openURL(UIApplication.settingsURL) }
            Button(prompt.isRemoval ? "Keep access" : "Not now", role: .cancel) {}
        } message: { prompt in
            Text(prompt.message)
        }
    }
}
