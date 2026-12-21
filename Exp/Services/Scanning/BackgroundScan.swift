import Foundation
import BackgroundTasks

/// Keeps the photo scan going while exp. is in the background, and refreshes digests.
enum BackgroundWork {
    static let scanIdentifier = "com.nigeltroy.exp.photoscan"
    static let refreshIdentifier = "com.nigeltroy.exp.refresh"

    /// Must run before the app finishes launching.
    static func register(scanner: @escaping @MainActor () -> PhotoScanner, refresh: @escaping @MainActor () async -> Void) {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: scanIdentifier, using: .main) { task in
            MainActor.assumeIsolated {
                let scanner = scanner()
                task.expirationHandler = { @Sendable in
                    Task { @MainActor in await scanner.cancel() }
                }
                scanner.start()
                Task { @MainActor in
                    while scanner.isScanning { try? await Task.sleep(for: .seconds(2)) }
                    task.setTaskCompleted(success: scanner.phase == .finished)
                    if scanner.phase != .finished { scheduleScan() }
                }
            }
        }
        BGTaskScheduler.shared.register(forTaskWithIdentifier: refreshIdentifier, using: .main) { task in
            MainActor.assumeIsolated {
                scheduleRefresh()
                Task { @MainActor in
                    await refresh()
                    task.setTaskCompleted(success: true)
                }
            }
        }
    }

    /// Asks iOS for processing time to continue an unfinished scan (typically overnight while charging).
    static func scheduleScan() {
        let request = BGProcessingTaskRequest(identifier: scanIdentifier)
        request.requiresNetworkConnectivity = false
        request.requiresExternalPower = false
        try? BGTaskScheduler.shared.submit(request)
    }

    /// Re-plans digests and nudges about once a day.
    static func scheduleRefresh() {
        let request = BGAppRefreshTaskRequest(identifier: refreshIdentifier)
        request.earliestBeginDate = Calendar.current.date(byAdding: .hour, value: 12, to: .now)
        try? BGTaskScheduler.shared.submit(request)
    }
}
