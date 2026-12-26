import AppIntents
import CoreLocation
import Foundation
import SwiftUI
import Testing
@testable import Exp

/// Siri's answers: made-up places around one spot, on a Wednesday two days before Christmas 2026.
@MainActor
struct SiriAnswerTests {
    private static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Toronto")!
        return calendar
    }()
    private static let here = CLLocation(latitude: 43.66, longitude: -79.36)

    private static func date(_ day: Int, hour: Int = 12) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour))!
    }

    private static func place(_ name: String, _ category: ExperienceCategory, _ meters: Double? = nil, date: Date? = nil, savedDaysAgo: Double = 0,
                              hours: String? = nil, done: Bool = false) -> Experience {
        let experience = Experience(name: name, summary: "", category: category, address: nil,
                                    coordinate: meters.map { .init(latitude: 43.66 + $0 / 111_111, longitude: -79.36) },
                                    openingHours: hours, eventDate: date, source: .photo)
        experience.isDone = done
        experience.createdAt = Self.date(23).addingTimeInterval(-savedDaysAgo * 86_400)
        return experience
    }

    private static let places = [
        place("Saltwick Kitchen", .restaurant, 350, savedDaysAgo: 5, hours: "Tue–Sun 5–11 PM"),
        place("Juniper Table", .restaurant, 900, savedDaysAgo: 1),
        place("Marrow Kitchen", .restaurant, 3_400, savedDaysAgo: 2),
        place("Old Mill Diner", .restaurant, 2_600, done: true),
        place("The Copper Swan", .bar, 4_200),
        place("Low Tide Wine Bar", .bar, 6_800),
        place("Kiln Coffee", .cafe, 1_800),
        place("Harbour Lights Fair", .market, 800, date: date(26, hour: 18))
    ]

    private static func writer(_ places: [Experience] = places, here: CLLocation? = here, locale: String = "en_CA") -> SiriWriter {
        SiriWriter(AskFinder(experiences: places, here: here, now: date(23), calendar: calendar, locale: Locale(identifier: locale)))
    }

    private static func ask(_ question: String, _ draft: AskDraft = AskDraft(), missing: SiriWriter.Missing? = nil) -> SiriAnswer {
        writer(here: missing == nil ? here : nil).answer(AskQuery(draft: draft, question: question, saved: places.map { ($0.id, $0.name) }),
                                                         question: question, missing: missing)
    }

    @Test func nearby() {
        let several = Self.writer().nearby(.restaurant)
        #expect(several.spoken == "You saved 2 restaurants nearby. The closest is Saltwick Kitchen, 350 metres away.")
        #expect(several.heading == "Restaurants near you")
        #expect(several.rows.map(\.name) == ["Saltwick Kitchen", "Juniper Table"])
        #expect(several.total == 2)
        #expect(Self.writer().nearby(.cafe).spoken == "You saved 1 café nearby: Kiln Coffee, 1.8 kilometres away.")
        #expect(Self.writer(locale: "en_US").nearby(.cafe).spoken.hasSuffix("miles away."), "Units are never shortened")
    }

    @Test func noneNearby() {
        let answer = Self.writer().nearby(.bar)
        #expect(answer.spoken == "You have no saved bars nearby. The closest is The Copper Swan, 4.2 kilometres away.")
        #expect(answer.heading == "Closest saved bars")
        #expect(answer.rows.count == 2)
    }

    @Test func noneSaved() {
        let answer = Self.writer().nearby(.stay)
        #expect(answer == SiriAnswer(spoken: "You haven’t saved any places to stay."))
    }

    @Test func withoutALocationTheMostRecentComeFirst() {
        let off = Self.writer(here: nil).nearby(.restaurant, missing: .off)
        #expect(off.spoken == "Location is off, so here are the restaurants you saved most recently.")
        #expect(off.heading == "Your restaurants")
        #expect(off.rows.map(\.name) == ["Juniper Table", "Marrow Kitchen", "Saltwick Kitchen"], "Done ones last")
        #expect(off.total == 4)
        #expect(off.showAll == .question("Show me all my restaurants", words: "Restaurant"))
        #expect(Self.writer(here: nil).nearby(.cafe, missing: .unknown).spoken == "Couldn’t get your location, so here’s the café you saved.")
        #expect(Self.ask("Any saved bars around here?", missing: .off).spoken == "Location is off, so here are the bars you saved most recently.")
    }

    @Test func thisWeek() {
        let one = Self.writer().thisWeek()
        #expect(one.spoken == "1 thing you saved is on this week: Harbour Lights Fair, on Saturday.")
        #expect(one.heading == "On this week")
        let two = Self.writer(Self.places + [Self.place("Lantern Walk", .event, date: Self.date(24))]).thisWeek()
        #expect(two.spoken == "2 things you saved are on this week. The first is Lantern Walk, on Thursday.")
        #expect(two.rows.map(\.name) == ["Lantern Walk", "Harbour Lights Fair"])
        #expect(Self.writer([]).thisWeek() == SiriAnswer(spoken: "Nothing you saved is on this week."))
    }

    @Test func questions() {
        let all = Self.ask("Show me all my restaurants")
        #expect(all.spoken == "You’ve saved 4 restaurants, and you’ve been to 1. The closest is Saltwick Kitchen, 350 metres away.")
        #expect(all.rows.count == 3)
        #expect(all.total == 4)
        #expect(all.showAll == .question("Show me all my restaurants", words: "Show me all my restaurants"))
        #expect(Self.ask("Any saved cafés around here?").spoken == "1 saved café within 2 kilometres: Kiln Coffee, 1.8 kilometres away.")
        #expect(Self.ask("What’s on this weekend?").heading == "On this weekend")
    }

    @Test func siriNeverSaysTheAppsName() {
        #expect(Self.ask("What’s the weather tomorrow?", AskDraft(subject: .other)).spoken == "You can ask about places, events and films you’ve saved.")
        #expect(Self.ask("Any saved hotels?").spoken == "You haven’t saved any places to stay.")
        #expect(Self.ask("When does Saltwick Kitchen open?", AskDraft(subject: .hours, words: "Saltwick Kitchen")).spoken
            == "The hours you saved for Saltwick Kitchen are Tue–Sun 5–11 PM. They were read from your photo, so check before you go.")
        #expect(Self.ask("When does Kiln Coffee open?", AskDraft(subject: .hours, words: "Kiln Coffee")).spoken == "There are no hours saved for Kiln Coffee.")
        #expect(Self.ask("Is Saltwick Kitchen open now?", AskDraft(subject: .hours, words: "Saltwick Kitchen")).spoken
            .hasSuffix("They were read from your photo, so check before you go."), "One place gets its hours")
        #expect(Self.ask("Which restaurants are open near me?", AskDraft(subject: .hours)).spoken
            .hasSuffix("These are saved places, not live hours, so check before you go."))
    }

    // MARK: Waiting for the location and the model

    private struct Interpreter: AskInterpreter {
        var delay = Duration.zero
        func draft(for question: String, after earlier: String?) async throws -> AskDraft {
            try await Task.sleep(for: delay)
            return AskDraft()
        }
    }

    private func service(_ access: LocationAccess, here: CLLocation? = nil, availability: AskAvailability = .available, delay: Duration = .zero) -> SiriService {
        SiriService(interpreter: Interpreter(delay: delay), availability: { availability }, location: AskChat.Location(
            access: { access }, current: { here }, start: {},
            request: { Issue.record("Siri never brings up the location prompt"); return access }, patience: .milliseconds(150)
        ), modelPatience: .milliseconds(300)) { Self.places }
    }

    @Test func locationIsNeverAskedFor() async {
        #expect(await service(.notDetermined).nearby(.restaurant).spoken.hasPrefix("Couldn’t get your location"))
        #expect(await service(.denied).nearby(.restaurant).spoken.hasPrefix("Location is off"))
        #expect(await service(.whenInUse).nearby(.restaurant).spoken.hasPrefix("Couldn’t get your location"), "No fix in time")
        #expect(await service(.whenInUse, here: Self.here).nearby(.restaurant).spoken.hasPrefix("You saved 2 restaurants nearby"))
        #expect(await service(.denied).nearby(.stay).spoken == "You haven’t saved any places to stay.")
        #expect(await service(.notDetermined).answer("Any saved bars near me?")?.spoken.hasPrefix("Couldn’t get your location") == true)
    }

    @Test func whatSiriCantAnswerInTimeOpensTheApp() async {
        #expect(await service(.denied).answer("Show me all my restaurants") != nil)
        #expect(await service(.denied, availability: .unavailable).answer("Show me all my restaurants") == nil)
        #expect(await service(.denied, delay: .seconds(30)).answer("Show me all my restaurants") == nil)
    }
}

@MainActor
struct SiriShortcutTests {
    @Test func theKindsAreTheAppsOwn() {
        let expected = ExperienceCategory.allCases.filter { $0.hasPlace && $0 != .other }
        #expect(SiriKind.allCases.map(\.category) == expected)
        for kind in SiriKind.allCases {
            #expect(SiriKind.caseDisplayRepresentations[kind].map { String(localized: $0.title) } == kind.category.plural)
        }
    }

    @Test func linksAndAnswersSurviveTheTripToTheSnippet() throws {
        for link in [SiriLink.experience(UUID()), .question("Any “bars” here?", words: "Bar"), .week(question: "What’s on this week?")] {
            #expect(try JSONDecoder().decode(SiriLink.self, from: Data(OpenFromSiriIntent(link).link.utf8)) == link)
        }
        let answer = Self.answer()
        #expect(try JSONDecoder().decode(SiriAnswer.self, from: Data(SiriListIntent(answer).answer.utf8)) == answer)
    }

    private static func answer(longDetails: Bool = false) -> SiriAnswer {
        let rows = [("Saltwick Kitchen", "350 m"), ("Juniper Table", "900 m"), ("Marrow Kitchen", "3.4 km")].map {
            longDetails ? SiriAnswer.Row(id: UUID(), name: $0.0, category: .concert, detail: "Concert & stage · Fri, Jan 8 · \($0.1)")
                : SiriAnswer.Row(id: UUID(), name: $0.0, category: .restaurant, detail: "Restaurant · \($0.1)")
        }
        return SiriAnswer(spoken: "You’ve saved 8 restaurants.", heading: "Your restaurants", rows: rows, total: 8,
                          showAll: .question("Show me all my restaurants", words: "Restaurant"))
    }

    /// Siri cuts a snippet off at 400 pt. The pictures go in the test results.
    @Test(arguments: [("light", ColorScheme.light, DynamicTypeSize.large), ("dark", .dark, .large), ("AX1", .light, .accessibility1), ("AX2", .light, .accessibility2),
                      ("AX4", .light, .accessibility4), ("AX5", .light, .accessibility5)])
    func theListFits(name: String, scheme: ColorScheme, size: DynamicTypeSize) throws {
        try draw(Self.answer(), named: name, scheme, size)
        try draw(Self.answer(longDetails: true), named: "\(name), long details", scheme, size)
    }

    private func draw(_ answer: SiriAnswer, named name: String, _ scheme: ColorScheme, _ size: DynamicTypeSize) throws {
        let view = SiriListView(answer: answer)
            .frame(width: 370)
            .fixedSize(horizontal: false, vertical: true)
            .background(scheme == .dark ? Color(white: 0.11) : Color(white: 0.96))
            .environment(\.colorScheme, scheme)
            .environment(\.dynamicTypeSize, size)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2
        let image = try #require(renderer.uiImage)
        #expect(image.size.height <= 400, "\(name)")
        #expect(image.size.height > 150)
        Attachment.record(try #require(image.pngData()), named: "Siri list – \(name).png")
    }
}
