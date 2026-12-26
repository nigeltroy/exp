import CoreLocation
import Foundation
import Testing
@testable import Exp

/// Made-up places on a line north of here, on fixed days: January 13, 2027 is a Wednesday.
private enum Sample {
    static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Toronto")!
        return calendar
    }()
    static let locale = Locale(identifier: "en_CA")

    static func date(_ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2027, month: 1, day: day, hour: hour, minute: minute))!
    }

    static func item(_ name: String, _ category: ExperienceCategory, meters: Double? = nil, on date: Date? = nil) -> DigestPlanner.Item {
        DigestPlanner.Item(id: UUID(), name: name, category: category, eventDate: date,
                           latitude: meters.map { 43.66 + $0 / 111_195 }, longitude: meters.map { _ in -79.36 })
    }

    static func plan(_ date: Date) -> CalendarPlan { CalendarPlan(start: date, latitude: 43.66, longitude: -79.36) }

    /// iOS writes a narrow no-break space before AM and PM.
    static func plain(_ text: String?) -> String? {
        text?.replacingOccurrences(of: "\u{202F}", with: " ").replacingOccurrences(of: "\u{A0}", with: " ")
            .replacingOccurrences(of: "a.m.", with: "AM").replacingOccurrences(of: "p.m.", with: "PM")
    }
}

struct NotificationSettingsTests {
    @Test func everythingStartsOffWithTheDesignedOptions() {
        let settings = NotificationSettings()
        #expect(!settings.nearby.isOn && !settings.morning.isOn && !settings.weekly.isOn)
        #expect(settings.nearby.distance.meters == 150 && settings.nearby.dailyLimit == .one)
        #expect(settings.nearby.from == ClockTime(9) && settings.nearby.until == ClockTime(21))
        #expect(settings.morning.days == .everyDay && settings.morning.time == ClockTime(8))
        #expect(settings.weekly.day == .sunday && settings.weekly.time == ClockTime(8))
        #expect(settings.digests.events && settings.digests.plansDistance.meters == 1_000)
        #expect(settings.categoriesLabel == "All" && NotificationSettings.nearbyCategories.count == 17)
    }

    @Test func categoriesLabel() {
        var settings = NotificationSettings()
        settings.nearby.skippedCategories = Set(NotificationSettings.nearbyCategories.dropFirst(5))
        #expect(settings.categoriesLabel == "5 of 17")
        settings.nearby.skippedCategories = Set(NotificationSettings.nearbyCategories)
        #expect(settings.categoriesLabel == "None")
    }

    @Test func survivesBeingStored() throws {
        var settings = NotificationSettings()
        settings.nearby.isOn = true
        settings.nearby.skippedCategories = [.bar, .stay]
        settings.weekly.day = .friday
        settings.morning.time = ClockTime(6, 45)
        let stored = try JSONEncoder().encode(settings)
        #expect(try JSONDecoder().decode(NotificationSettings.self, from: stored) == settings)
    }

    /// A part missing from an older version, or one that can't be read, falls back without losing the others.
    @Test func missingAndUnreadablePartsFallBack() throws {
        var expected = NotificationSettings()
        expected.weekly.isOn = true
        expected.weekly.day = .monday
        let json = #"{"weekly":{"isOn":true,"day":2,"time":{"minutes":480}},"morning":{"isOn":"maybe"}}"#
        #expect(try JSONDecoder().decode(NotificationSettings.self, from: Data(json.utf8)) == expected)
    }

    @Test func onlyWhatIOSAllowsIsOn() {
        var settings = NotificationSettings()
        settings.nearby.isOn = true
        settings.morning.isOn = true
        func active(_ notifications: NotificationAccess, _ location: LocationAccess, calendar: Bool = false) -> ActiveNotifications {
            ActiveNotifications(settings, notifications: notifications, location: location, hasCalendar: calendar)
        }
        #expect(active(.granted, .always).label == "2 on")
        #expect(active(.granted, .whenInUse).nearby)
        // Allow Once has run out, or location was turned off.
        #expect(!active(.granted, .notDetermined).nearby && !active(.granted, .denied).nearby)
        #expect(active(.granted, .denied).label == "1 on")
        #expect(active(.denied, .always).label == "Off" && active(.notDetermined, .always).label == "Off")
        #expect(!active(.granted, .always).plans && active(.granted, .always, calendar: true).plans)
    }
}

@MainActor
struct NotificationUpgradeTests {
    private static let oldKeys: [String: Any] = [
        "digest.morning.enabled": true, "digest.morning.hour": 9, "digest.weekly.enabled": true, "digest.weekly.day": "friday",
        "nudges.nearby.enabled": true, "location.askedAlways": true
    ]

    /// From the version with digests and nudges on by default: everything is off, and the old choices are gone.
    @Test func updatingTurnsEverythingOff() {
        let defaults = UserDefaults(suiteName: "NotificationUpgradeTests.\(UUID().uuidString)")!
        defaults.set(true, forKey: "onboarding.completed")
        for (key, value) in Self.oldKeys { defaults.set(value, forKey: key) }

        let preferences = Preferences(defaults: defaults)
        #expect(preferences.hasCompletedOnboarding)
        #expect(preferences.notifications == NotificationSettings())
        for key in Self.oldKeys.keys { #expect(defaults.object(forKey: key) == nil, "\(key) is still stored") }

        // What's turned on after that stays on.
        preferences.notifications.morning.isOn = true
        #expect(Preferences(defaults: defaults).notifications.morning.isOn)
    }

    @Test func resetTurnsEverythingOff() {
        let defaults = UserDefaults(suiteName: "NotificationUpgradeTests.\(UUID().uuidString)")!
        let preferences = Preferences(defaults: defaults)
        preferences.notifications.weekly.isOn = true
        preferences.resetToDefaults()
        #expect(preferences.notifications == NotificationSettings())
        #expect(Preferences(defaults: defaults).notifications == NotificationSettings())
    }
}

struct NearbyRulesTests {
    private let calendar = Sample.calendar
    private let noon = Sample.date(13, 12)

    private func place(_ category: ExperienceCategory = .cafe, meters: Double = 100, on date: Date? = nil, isDone: Bool = false) -> NearbyRules.Place {
        NearbyRules.Place(id: UUID(), category: category, isDone: isDone, eventDate: date, latitude: 43.66 + meters / 111_195, longitude: -79.36)
    }

    private func nudges(_ place: NearbyRules.Place, _ settings: NotificationSettings = .init(), log: NudgeLog = .init(), at now: Date) -> Bool {
        NearbyRules.shouldNudge(place, settings: settings, log: log, now: now, calendar: calendar)
    }

    @Test func theNewestLocationCounts() {
        func reading(_ hour: Int) -> CLLocation {
            CLLocation(coordinate: CLLocationCoordinate2D(latitude: 43.66, longitude: -79.36), altitude: 0, horizontalAccuracy: 10,
                       verticalAccuracy: 10, timestamp: Sample.date(13, hour))
        }
        let old = reading(8), new = reading(12)
        #expect(NearbyRules.newest(old, new) === new && NearbyRules.newest(new, old) === new)
        #expect(NearbyRules.newest(nil, old) === old && NearbyRules.newest(nil, nil) == nil)
    }

    @Test func onlyInsideTheChosenHours() {
        #expect(!nudges(place(), at: Sample.date(13, 8, 59)))
        #expect(nudges(place(), at: Sample.date(13, 9)))
        #expect(nudges(place(), at: Sample.date(13, 20, 59)))
        #expect(!nudges(place(), at: Sample.date(13, 21)))
    }

    @Test func hoursPastMidnightAndAllDay() {
        let evening = ClockTime(18), night = ClockTime(2)
        #expect(NearbyRules.isInHours(ClockTime(23), from: evening, until: night))
        #expect(NearbyRules.isInHours(ClockTime(1, 59), from: evening, until: night))
        #expect(!NearbyRules.isInHours(ClockTime(2), from: evening, until: night))
        #expect(!NearbyRules.isInHours(ClockTime(12), from: evening, until: night))
        #expect(NearbyRules.isInHours(ClockTime(4), from: night, until: night))
    }

    @Test func dailyLimit() {
        var settings = NotificationSettings()
        var log = NudgeLog()
        log.note(UUID(), at: Sample.date(13, 10), calendar: calendar)
        #expect(!nudges(place(), settings, log: log, at: noon))
        #expect(nudges(place(), settings, log: log, at: Sample.date(14, 12)))
        settings.nearby.dailyLimit = .two
        #expect(nudges(place(), settings, log: log, at: noon))
        log.note(UUID(), at: Sample.date(13, 11), calendar: calendar)
        #expect(!nudges(place(), settings, log: log, at: noon))
        settings.nearby.dailyLimit = .none
        #expect(nudges(place(), settings, log: log, at: noon))
    }

    @Test func notTheSamePlaceFor30Days() {
        let place = place()
        var log = NudgeLog()
        log.note(place.id, at: Sample.date(1, 12), calendar: calendar)
        #expect(!nudges(place, log: log, at: Sample.date(31, 11)))
        #expect(nudges(place, log: log, at: Sample.date(31, 12)))
    }

    @Test func onlyPickedCategoriesAndNothingDoneOrPast() {
        var settings = NotificationSettings()
        settings.nearby.skippedCategories = [.bar]
        #expect(!nudges(place(.bar), settings, at: noon))
        #expect(nudges(place(.cafe), settings, at: noon))
        #expect(!nudges(place(.film), at: noon))
        #expect(!nudges(place(isDone: true), at: noon))
        #expect(!nudges(place(.market, on: Sample.date(12, 18)), at: noon))
        #expect(nudges(place(.market, on: Sample.date(13)), at: noon))
        settings.nearby.skippedCategories = Set(NotificationSettings.nearbyCategories)
        #expect(NearbyRules.watched([place()], near: nil, current: [], settings: settings, log: .init(), now: noon, calendar: calendar).isEmpty)
    }

    /// The filters come first, then the closest 20.
    @Test func watchesTheClosest20ThatCouldNudge() {
        let bars = (1...10).map { place(.bar, meters: Double($0)) }
        let cafes = (1...30).map { place(.cafe, meters: Double($0) * 100) }
        var settings = NotificationSettings()
        settings.nearby.skippedCategories = [.bar]
        let here = CLLocation(latitude: 43.66, longitude: -79.36)
        let watched = NearbyRules.watched(bars + cafes.reversed(), near: here, current: [], settings: settings, log: .init(), now: noon, calendar: calendar)
        #expect(watched.map(\.id) == cafes.prefix(20).map(\.id))

        // Not knowing where the iPhone is doesn't drop the ones already watched.
        let current = Set(cafes.suffix(20).map(\.id))
        let kept = NearbyRules.watched(cafes, near: nil, current: current, settings: settings, log: .init(), now: noon, calendar: calendar)
        #expect(Set(kept.map(\.id)) == current)
    }

    @Test func text() {
        #expect(NearbyRules.body(name: "Hollow Oak Furniture", summary: "Furniture store", category: .furniture, verb: "snapped", openingHours: "Mon–Sat 10 AM–7 PM")
            == "You’re close to the furniture store you snapped: Hollow Oak Furniture. Mon–Sat 10 AM–7 PM.")
        #expect(NearbyRules.body(name: "Kiln", summary: " ", category: .cafe, verb: "saved", openingHours: nil) == "You’re close to the café you saved: Kiln.")
    }
}

struct DigestPlannerTests {
    private let market = Sample.item("The Riverside Night Market", .market, on: Sample.date(13, 18))
    private let concert = Sample.item("Paper Lanterns live", .concert, on: Sample.date(14))
    private let coffee = Sample.item("Kiln Coffee", .cafe, meters: 300)
    private let furniture = Sample.item("Hollow Oak Furniture", .furniture, meters: 700)

    private func plan(_ items: [DigestPlanner.Item], _ plans: [CalendarPlan] = [], morning: Bool = false, weekly: Bool = false,
                      now: Date = Sample.date(12, 20), locale: Locale = Sample.locale,
                      _ change: (inout NotificationSettings) -> Void = { _ in }) -> [PlannedNotification] {
        var settings = NotificationSettings()
        settings.morning.isOn = morning
        settings.weekly.isOn = weekly
        change(&settings)
        let active = ActiveNotifications(settings, notifications: .granted, location: .denied, hasCalendar: true)
        return DigestPlanner(settings: settings, active: active, items: items, plans: plans, calendar: Sample.calendar, locale: locale)
            .notifications(now: now)
    }

    // MARK: Morning

    @Test func anEventToday() {
        let sent = plan([market, coffee], morning: true)
        #expect(sent.count == 1)
        #expect(sent.first?.title == "This morning" && sent.first?.date == Sample.date(13, 8))
        #expect(Sample.plain(sent.first?.body) == "The Riverside Night Market you saved is tonight at 6 PM.")
        #expect(sent.first?.experienceID == market.id)
    }

    @Test func aPlanNearASavedPlace() {
        let sent = plan([furniture, coffee], [Sample.plan(Sample.date(13, 13))], morning: true)
        #expect(sent.map { Sample.plain($0.body) } == ["Your 1 PM plan is about a 5 min walk from Kiln Coffee, which you saved."])
        #expect(sent.first?.experienceID == coffee.id)
    }

    @Test func bothSaysTheEventFirstAndOpensTodo() {
        let sent = plan([coffee, market], [Sample.plan(Sample.date(13, 13))], morning: true)
        #expect(Sample.plain(sent.first?.body) == "The Riverside Night Market you saved is tonight at 6 PM. Plus 1 more today.")
        #expect(sent.first?.experienceID == nil)
    }

    @Test func nothingToSayIsNotSent() {
        #expect(plan([coffee, furniture], morning: true, weekly: true).isEmpty)
        #expect(plan([], [Sample.plan(Sample.date(13, 13))], morning: true, weekly: true).isEmpty)
        #expect(plan([market, coffee], [Sample.plan(Sample.date(13, 13))], morning: true) {
            $0.digests.events = false
            $0.digests.plans = false
        }.isEmpty)
    }

    @Test func whatStartsBeforeTheDigestIsLeftOut() {
        let early = Sample.item("Dawn Market", .market, on: Sample.date(13, 6))
        #expect(plan([early, coffee], [Sample.plan(Sample.date(13, 7))], morning: true).isEmpty)
        // A date with no time counts all day.
        #expect(plan([concert], morning: true).map(\.body) == ["The Paper Lanterns live you saved is today."])
    }

    @Test func onlyOnTheChosenDaysAndTime() {
        let saturday = Sample.item("Loft Party", .event, on: Sample.date(16, 14, 30))
        #expect(plan([market, saturday], morning: true) { $0.morning.days = .weekends }.map(\.date) == [Sample.date(16, 8)])
        let weekdays = plan([market, saturday], morning: true) {
            $0.morning.days = .weekdays
            $0.morning.time = ClockTime(6, 45)
        }
        #expect(weekdays.map(\.date) == [Sample.date(13, 6, 45)])
        #expect(plan([market], morning: true, now: Sample.date(13, 9)).isEmpty, "This morning has already passed")
    }

    @Test func placesThatDontFitAPlan() {
        let plans = [Sample.plan(Sample.date(13, 13))]
        #expect(plan([Sample.item("Fernhill Cabins", .stay, meters: 50)], plans, morning: true).isEmpty)
        #expect(plan([Sample.item("The Last Lighthouse", .film, meters: 50)], plans, morning: true).isEmpty)
        #expect(plan([Sample.item("Spring Fair", .market, meters: 50, on: Sample.date(20, 12))], plans, morning: true).isEmpty)
        #expect(plan([Sample.item("Far Café", .cafe, meters: 1_100)], plans, morning: true).isEmpty)
    }

    @Test func aLongWayIsADistance() {
        let far = Sample.item("Far Café", .cafe, meters: 3_000)
        let sent = plan([far], [Sample.plan(Sample.date(13, 13, 30))], morning: true) { $0.digests.plansDistance = DistanceChoice(meters: 5_000) }
        #expect(sent.map { Sample.plain($0.body) } == ["Your 1:30 PM plan is about 3 km from Far Café, which you saved."])
    }

    @Test func a24HourIPhone() {
        let sent = plan([market], morning: true, locale: Locale(identifier: "en_GB"))
        #expect(sent.first?.body == "The Riverside Night Market you saved is tonight at 18:00.")
    }

    // MARK: Weekly

    @Test func theWeekInDateOrder() {
        // Sunday the 10th, for the 10th to the 16th.
        let sent = plan([concert, furniture], [Sample.plan(Sample.date(13, 10))], weekly: true, now: Sample.date(9, 12))
        #expect(sent.count == 1 && sent.first?.title == "Your week ahead" && sent.first?.date == Sample.date(10, 8))
        #expect(Sample.plain(sent.first?.body)
            == "On Wednesday, your 10 AM plan is about a 10 min walk from Hollow Oak Furniture. Paper Lanterns live is on Thursday.")
        #expect(sent.first?.experienceID == nil)
    }

    @Test func atMostTwoThenACount() {
        let more = [Sample.item("Loft Party", .event, on: Sample.date(15, 20)), Sample.item("Kite Day", .event, on: Sample.date(16))]
        let next = Sample.item("Next Week", .event, on: Sample.date(17, 12))
        let sent = plan([concert, market, next] + more, weekly: true, now: Sample.date(9, 12))
        #expect(sent.map(\.body) == [
            "The Riverside Night Market is on Wednesday. Paper Lanterns live is on Thursday. Plus 2 more.",
            sent.last?.body
        ])
        #expect(Sample.plain(sent.last?.body) == "Next Week is today at 12 PM.")
        #expect(sent.last?.experienceID == next.id)
    }

    @Test func thePlaceNearSeveralPlansIsSaidOnce() {
        let sent = plan([coffee], [Sample.plan(Sample.date(12, 10)), Sample.plan(Sample.date(13, 10))], weekly: true, now: Sample.date(9, 12))
        #expect(sent.map { Sample.plain($0.body) } == ["On Tuesday, your 10 AM plan is about a 5 min walk from Kiln Coffee."])
    }

    @Test func theWeeklyReplacesAMorningWithinAnHour() {
        let sunday = Sample.item("Loft Party", .event, on: Sample.date(17, 14))
        func prefixes(weeklyAt time: ClockTime) -> [String] {
            plan([sunday], morning: true, weekly: true) { $0.weekly.time = time }.map { String($0.identifier.prefix(10)) }
        }
        #expect(prefixes(weeklyAt: ClockTime(8)) == ["digest.wee"])
        #expect(prefixes(weeklyAt: ClockTime(9)) == ["digest.wee"])
        #expect(prefixes(weeklyAt: ClockTime(9, 1)) == ["digest.mor", "digest.wee"])
    }

    @Test func everyIdentifierIsItsOwn() {
        let days = (13...30).map { Sample.item("Event \($0)", .event, on: Sample.date($0, 20)) }
        let sent = plan(days, morning: true, weekly: true) { $0.weekly.time = ClockTime(18) }
        #expect(sent.count == 8 && Set(sent.map(\.identifier)).count == 8)
    }
}

struct DistanceTextTests {
    @Test func followsTheRegionsUnits() {
        let us = Locale(identifier: "en_US"), canada = Locale(identifier: "en_CA")
        #expect([150, 500, 1_000, 5_000].map { DistanceChoice.text($0, locale: us) } == ["500 ft", "0.3 mi", "0.6 mi", "3.1 mi"])
        #expect([150, 1_000].map { DistanceChoice.text($0, locale: canada) } == ["150 m", "1 km"])
    }
}

struct PlaceLookupsTests {
    @Test(arguments: ["https://example.com/join", "Zoom", "Microsoft Teams Meeting", "Room 4", "+1 416 555 0100", " ", "Online",
                      "Meeting ID 123 456, passcode abc", "Dial-in 416 555 0100, 1234#", "Teams", "Virtual", "Video call", "Phone: 416 555 0100",
                      "sam@example.com", "TBD"])
    func notSomewhereOnAMap(_ text: String) { #expect(PlaceLookups.address(in: text) == nil) }

    @Test func addressesArePutOnOneLine() {
        #expect(PlaceLookups.address(in: "Juniper Table\n12 Pier Rd, Northgate") == "Juniper Table, 12 Pier Rd, Northgate")
        #expect(PlaceLookups.address(in: "Room 4, 80 Mill St") == "Room 4, 80 Mill St")
        #expect(PlaceLookups.address(in: "12 Pier Rd\nhttps://example.com/join\nPasscode: abc") == "12 Pier Rd")
        #expect(PlaceLookups.address(in: "Telford Hall") == "Telford Hall")
    }

    @Test func eachAddressIsLookedUpOnceAndAMissAgainTheNextDay() {
        var lookups = PlaceLookups()
        let now = Sample.date(13, 12)
        lookups.note(CLLocationCoordinate2D(latitude: 43.66, longitude: -79.36), for: "12 Pier Rd", now: now)
        lookups.note(nil, for: "Nowhere", now: now)
        #expect(lookups.isKnown("12 Pier Rd", now: Sample.date(31)) && lookups.place(for: "12 Pier Rd")?.latitude == 43.66)
        #expect(lookups.isKnown("Nowhere", now: Sample.date(13, 20)) && lookups.place(for: "Nowhere") == nil)
        #expect(!lookups.isKnown("Nowhere", now: Sample.date(14, 13)))
        #expect(!lookups.isKnown("80 Mill St", now: now))
    }
}
