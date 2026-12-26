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
        // Here, not in a view: iOS starts exp. with no window when the iPhone nears a watched place.
        model.nearby.start()
        AppDelegate.onNotificationTap = { [weak model] in model?.openNotification(experienceID: $0) }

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

/// Shows notifications while exp. is open, and opens what a tapped one names.
final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    /// Set in `ExpApp.init`, before iOS can deliver a tap.
    static var onNotificationTap: ((UUID?) -> Void)?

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

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        guard response.actionIdentifier == UNNotificationDefaultActionIdentifier else { return }
        let id = (response.notification.request.content.userInfo[NotificationSender.experienceKey] as? String).flatMap(UUID.init(uuidString:))
        await MainActor.run { Self.onNotificationTap?(id) }
    }
}
