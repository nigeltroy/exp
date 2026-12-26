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
                let work = Work(task)
                task.expirationHandler = { @Sendable in
                    Task { @MainActor in
                        // Not after `cancel()`, which waits for the photo being read.
                        scheduleScan()
                        work.finish(success: false)
                        await scanner.cancel()
                    }
                }
                scanner.start()
                Task { @MainActor in
                    while scanner.isScanning { try? await Task.sleep(for: .seconds(2)) }
                    guard !work.isFinished else { return }
                    if scanner.phase != .finished { scheduleScan() }
                    await refresh()
                    work.finish(success: scanner.phase == .finished)
                }
            }
        }
        BGTaskScheduler.shared.register(forTaskWithIdentifier: refreshIdentifier, using: .main) { task in
            MainActor.assumeIsolated {
                scheduleRefresh()
                let work = Work(task)
                task.expirationHandler = { @Sendable in Task { @MainActor in work.finish(success: false) } }
                Task { @MainActor in
                    await refresh()
                    work.finish(success: true)
                }
            }
        }
    }

    /// A background task, reported as completed once: by its work, or by iOS ending it first. Planning can wait on
    /// Apple Maps, and iOS quits an app that runs over.
    private final class Work {
        private let task: BGTask
        private(set) var isFinished = false

        init(_ task: BGTask) { self.task = task }

        func finish(success: Bool) {
            guard !isFinished else { return }
            isFinished = true
            task.setTaskCompleted(success: success)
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
