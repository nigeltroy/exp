import AppIntents
import SwiftUI
import SwiftData
import UserNotifications

@main
struct ExpApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var model: AppModel
    @Environment(\.scenePhase) private var scenePhase

    init() {
        let container: ModelContainer
        do {
            #if DEBUG
            container = try ModelContainer(for: Experience.self, ScannedPhoto.self, ExperienceReport.self,
                                           PhotoTag.self, PhotoTrace.self)
            #else
            container = try ModelContainer(for: Experience.self, ScannedPhoto.self, ExperienceReport.self)
            #endif
        } catch {
            fatalError("Could not open the experiences store: \(error)")
        }
        // Before anything can scan, share or show: new finds must not be moved too.
        CategoryMove.runOnce(in: container.mainContext)
        let model = AppModel(container: container)
        _model = State(initialValue: model)
        // Siri can start exp. without showing it, so its intents get the model here rather than from a view.
        AppDependencyManager.shared.add(dependency: model)
        ExpShortcuts.updateAppShortcutParameters()

        AppAppearance.configure()
        BackgroundWork.register(
            scanner: { model.scanner },
            refresh: { await model.refreshPlans() }
        )
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .appEnvironment(model)
                .task { await model.bootstrap() }
        }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .active: Task { await model.sceneDidBecomeActive() }
            case .background: model.sceneDidEnterBackground()
            default: break
            }
        }
    }
}

/// Shows nudges and digests while exp. is open.
final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        return true
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }
}
