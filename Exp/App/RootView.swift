import SwiftUI

/// Onboarding runs once, on first launch, then the tab app takes over.
struct RootView: View {
    @Environment(Preferences.self) private var preferences

    var body: some View {
        Group {
            if preferences.hasCompletedOnboarding {
                MainTabView()
                    .toastOverlay()
                    .transition(.opacity)
            } else {
                OnboardingFlow()
                    .transition(.opacity)
            }
        }
        .animation(.smooth(duration: 0.35), value: preferences.hasCompletedOnboarding)
    }
}

enum AppTab: Hashable {
    case map, todo, settings, search
}

/// Native iOS 27 TabView: Map, To-do and Settings in the glass bar, Search as the separate round search tab.
struct MainTabView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        TabView(selection: $model.tab) {
            Tab("Map", systemImage: "map", value: AppTab.map) {
                MapTab()
            }
            Tab("To-do", systemImage: "checklist", value: AppTab.todo) {
                TodoTab()
            }
            Tab("Settings", systemImage: "slider.horizontal.3", value: AppTab.settings) {
                SettingsTab()
            }
            Tab("Search", systemImage: "magnifyingglass", value: AppTab.search, role: Self.searchRole) {
                SearchTab()
            }
        }
        .tint(.cobalt)
    }

    /// On iOS 27 the search role alone sits inline with the other tabs. `.prominent` gives the
    /// separate round button on the trailing edge of the bar that the spec asks for.
    private static let searchRole: TabRole = .prominent
}
