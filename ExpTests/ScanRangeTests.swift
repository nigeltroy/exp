import Foundation
import Testing
@testable import Exp

/// How far back: onboarding picks any range, Settings only goes further back.
@MainActor
struct ScanRangeTests {
    private let now = ISO8601DateFormatter().date(from: "2026-12-22T12:00:00Z")!

    private func makePreferences(onboarded: Bool = false) -> Preferences {
        let defaults = UserDefaults(suiteName: "ScanRangeTests.\(UUID().uuidString)")!
        defaults.set(onboarded, forKey: "onboarding.completed")
        return Preferences(defaults: defaults)
    }

    @Test func newPeopleStartAtSixMonths() {
        let preferences = makePreferences()
        #expect(preferences.scanRange == .sixMonths)
    }

    @Test func peopleFromBeforeKeepTheYearTheyHad() {
        let preferences = makePreferences(onboarded: true)
        #expect(preferences.scanRange == .oneYear)
    }

    @Test func settingsOnlyGoesFurtherBack() {
        let preferences = makePreferences()
        preferences.chooseScanRange(.sixMonths, now: now)
        let start = preferences.scanStartDate

        preferences.extendScanRange(to: .threeMonths, now: now)
        #expect(preferences.scanRange == .sixMonths)
        #expect(preferences.scanStartDate == start)

        preferences.extendScanRange(to: .oneYear, now: now)
        #expect(preferences.scanRange == .oneYear)
        #expect(preferences.scanStartDate < start)

        preferences.extendScanRange(to: .all, now: now)
        #expect(preferences.scanStartDate == .distantPast)
    }

    /// Going further back months later never moves the start forward past photos already read.
    @Test func startNeverMovesForward() {
        let preferences = makePreferences()
        preferences.chooseScanRange(.sixMonths, now: now)
        let start = preferences.scanStartDate
        let tenMonthsLater = Calendar.current.date(byAdding: .month, value: 10, to: now)!
        preferences.extendScanRange(to: .oneYear, now: tenMonthsLater)
        #expect(preferences.scanStartDate == start)
    }

    @Test func titles() {
        #expect(ScanRange.sixMonths.scanningTitle == "Scanning the last 6 months")
        #expect(ScanRange.oneYear.scanningTitle == "Scanning the last year")
        #expect(ScanRange.all.scanningTitle == "Scanning all your photos")
        #expect(ScanRange.oneYear.goBackTitle == "Go back 1 year")
    }

    @Test func estimates() {
        #expect(ScanEstimate.duration(photos: 10) == "under a minute")
        #expect(ScanEstimate.duration(photos: 1_000) == "about 20 min")
        #expect(ScanEstimate.duration(photos: 6_000) == "about 2 h")
        #expect(ScanEstimate.count(1_243) == "1,240")
        #expect(ScanEstimate.count(42) == "42")
    }
}

/// Starting a scan for newly wanted photos, and Selected photos ignoring the range.
struct ScanStartPolicyTests {
    @Test func goingFurtherBackMidScanQueuesAnotherPass() {
        #expect(ScanStartPolicy.action(isRunning: true) == .anotherPass)
        #expect(ScanStartPolicy.action(isRunning: false) == .start)
    }

    @Test func selectedPhotosAreReadHoweverOld() {
        let chosen = Date(timeIntervalSince1970: 1_780_000_000)
        #expect(ScanStartPolicy.startDate(chosen: chosen, access: .limited) == .distantPast)
        #expect(ScanStartPolicy.startDate(chosen: chosen, access: .full) == chosen)
    }
}
