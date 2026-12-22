import Foundation

/// "About 25 min left": a moving average of how long the last photos took, times the photos left.
nonisolated struct ScanClock: Equatable, Sendable {
    /// Photos timed before an estimate is shown, and the window of the moving average.
    static let window = 20

    private(set) var recent: [TimeInterval] = []
    /// Photos timed since this pass started.
    private(set) var timed = 0

    mutating func reset() {
        recent = []
        timed = 0
    }

    mutating func record(_ seconds: TimeInterval) {
        recent.append(max(0, seconds))
        if recent.count > Self.window { recent.removeFirst(recent.count - Self.window) }
        timed += 1
    }

    /// Seconds left for `remaining` photos, once `window` photos have been timed.
    func secondsLeft(remaining: Int) -> TimeInterval? {
        guard timed >= Self.window, !recent.isEmpty else { return nil }
        let average = recent.reduce(0, +) / Double(recent.count)
        return average * Double(max(0, remaining))
    }

    /// The scan card's time line.
    func label(remaining: Int) -> String {
        guard let seconds = secondsLeft(remaining: remaining) else { return "Working out time left" }
        return Self.label(seconds: seconds)
    }

    /// "Almost done" under a minute; minutes, rounded to 5 above 10; hours from an hour.
    static func label(seconds: TimeInterval) -> String {
        let minutes = seconds / 60
        if minutes < 1 { return "Almost done" }
        if minutes >= 60 {
            let hours = max(1, Int((minutes / 60).rounded()))
            return "About \(hours) hr left"
        }
        if minutes > 10 {
            let rounded = min(55, max(10, Int((minutes / 5).rounded()) * 5))
            return "About \(rounded) min left"
        }
        return "About \(max(1, Int(minutes.rounded()))) min left"
    }
}
