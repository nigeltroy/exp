import Foundation

/// How far back exp. reads photos, chosen in onboarding and later in Settings (only further back).
nonisolated enum ScanRange: String, CaseIterable, Identifiable, Codable, Sendable, Comparable {
    case oneMonth, threeMonths, sixMonths, oneYear, twoYears, all

    var id: String { rawValue }

    static let `default` = ScanRange.sixMonths

    /// Segmented control: "1 mo" … "All".
    var shortLabel: String {
        switch self {
        case .oneMonth: "1 mo"
        case .threeMonths: "3 mo"
        case .sixMonths: "6 mo"
        case .oneYear: "1 yr"
        case .twoYears: "2 yr"
        case .all: "All"
        }
    }

    /// Settings rows and VoiceOver: "1 month" … "All photos".
    var label: String {
        switch self {
        case .oneMonth: "1 month"
        case .threeMonths: "3 months"
        case .sixMonths: "6 months"
        case .oneYear: "1 year"
        case .twoYears: "2 years"
        case .all: "All photos"
        }
    }

    /// "the last 6 months", "the last year"; nil for All.
    var phrase: String? {
        switch self {
        case .oneMonth: "month"
        case .threeMonths: "3 months"
        case .sixMonths: "6 months"
        case .oneYear: "year"
        case .twoYears: "2 years"
        case .all: nil
        }
    }

    /// You're set: "Scanning the last 6 months", "Scanning all your photos".
    var scanningTitle: String {
        phrase.map { "Scanning the last \($0)" } ?? "Scanning all your photos"
    }

    /// Alert title and button: "Go back 1 year", "Go back to all photos".
    var goBackTitle: String {
        self == .all ? "Go back to all photos" : "Go back \(label)"
    }

    private var months: Int? {
        switch self {
        case .oneMonth: 1
        case .threeMonths: 3
        case .sixMonths: 6
        case .oneYear: 12
        case .twoYears: 24
        case .all: nil
        }
    }

    /// The oldest photo date to read, counted back from `now`. `.distantPast` for All.
    func startDate(from now: Date = .now, calendar: Calendar = .current) -> Date {
        guard let months else { return .distantPast }
        return calendar.date(byAdding: .month, value: -months, to: now) ?? .distantPast
    }

    private var order: Int { Self.allCases.firstIndex(of: self) ?? 0 }

    static func < (lhs: ScanRange, rhs: ScanRange) -> Bool { lhs.order < rhs.order }

    /// Settings only offers ranges longer than the current one.
    func canGoBack(to other: ScanRange) -> Bool { other > self }
}

/// "about 25 min", "about 3 h", "under a minute".
nonisolated enum ScanEstimate {
    /// Average seconds to read one photo on-device. Remote providers use their own figure (see pricing).
    static let appleSecondsPerPhoto = 1.2

    static func duration(photos: Int, secondsPerPhoto: Double = appleSecondsPerPhoto) -> String {
        let seconds = Double(photos) * secondsPerPhoto
        if seconds < 60 { return "under a minute" }
        let minutes = Int((seconds / 60).rounded())
        if minutes < 60 { return "about \(minutes) min" }
        let hours = seconds / 3600
        if hours < 10 {
            let rounded = (hours * 2).rounded() / 2
            return "about \(rounded.formatted(.number.precision(.fractionLength(0...1)))) h"
        }
        return "about \(Int(hours.rounded())) h"
    }

    /// "1,240", rounded to tens above 100 so the estimate doesn't look exact.
    static func count(_ photos: Int) -> String {
        let rounded = photos > 100 ? (photos + 5) / 10 * 10 : photos
        return rounded.formatted(.number)
    }
}

/// Decisions about starting a scan, apart from PhotoKit so they can be tested.
nonisolated enum ScanStartPolicy {
    enum Action: Equatable { case start, anotherPass }

    /// A running pass fetched its photos already, so newly wanted ones need another pass.
    static func action(isRunning: Bool) -> Action { isRunning ? .anotherPass : .start }

    /// With "Selected photos", every photo the person picked is read, however old: the date range applies only
    /// to full access.
    static func startDate(chosen: Date, access: PhotoAccess) -> Date {
        access == .limited ? .distantPast : chosen
    }
}
