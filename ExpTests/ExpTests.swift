import Testing
import Foundation
@testable import Exp

@MainActor
struct ExtractionParsingTests {
    @Test func decodesProviderJSON() throws {
        let json = """
        {"experiences": [
          {"isExperience": true, "name": "Hay", "summary": "Furniture store", "category": "furniture",
           "address": "", "openingHours": "Mon-Sat 10 AM-6 PM", "eventDate": ""},
          {"isExperience": true, "name": "Corduroy Lounge", "summary": "Dessert bar", "category": "restaurant",
           "address": "1012 Queen St E", "openingHours": "", "eventDate": ""}
        ]}
        """
        let results = try ProviderHTTP.decode(json)
        #expect(results.count == 2)
        let allUsable = results.allSatisfy { $0.isUsable }
        #expect(allUsable)
        #expect(results[0].name == "Hay")
        #expect(results[0].resolvedCategory == .furniture)
        #expect(results[0].parsedEventDate == nil)
        #expect(results[0].address.nilIfEmpty == nil)
        #expect(results[1].address == "1012 Queen St E")
    }

    /// A poster with one name on two dates is two experiences; the same name, date and address twice is one.
    @Test func keepsTheSameNameOnDifferentDates() {
        func item(_ date: String, _ address: String = "") -> ExtractedExperience {
            ExtractedExperience(isExperience: true, name: "Jazz Night", summary: "", category: "concert",
                                address: address, openingHours: "", eventDate: date)
        }
        #expect(ExtractedExperience.usable([item("2027-01-09"), item("2027-01-16")]).count == 2)
        #expect(ExtractedExperience.usable([item("2027-01-09", "Rex"), item("2027-01-09", "Rex")]).count == 1)
        #expect(ExtractedExperience.usable([item("2027-01-09", "Rex"), item("2027-01-09", "Massey Hall")]).count == 2)
    }

    @Test func decodesAnEmptyList() throws {
        #expect(try ProviderHTTP.decode(#"{"experiences": []}"#).isEmpty)
    }

    @Test func keepsFiveUsableFindsEachOnce() {
        func item(_ name: String, _ isExperience: Bool = true) -> ExtractedExperience {
            ExtractedExperience(isExperience: isExperience, name: name, summary: "", category: "restaurant",
                                address: "", openingHours: "", eventDate: "")
        }
        let list = [item("Dog", false), item("A Bakery One"), item("Two"), item("TWO"), item(""), item("Three"),
                    item("Four"), item("Five"), item("Six"), item("Seven")]
        let kept = ExtractedExperience.usable(list).map(\.name)
        #expect(kept == ["A Bakery One", "Two", "Three", "Four", "Five"])
    }

    @Test func rejectsNonExperiences() {
        let result = ExtractedExperience(isExperience: false, name: "Dog", summary: "", category: "other",
                                         address: "", openingHours: "", eventDate: "")
        #expect(!result.isUsable)
    }

    @Test(arguments: ["2026-12-20", "2026-12-20T18:00", "2026-12-20T18:00:00"])
    func parsesEventDates(_ value: String) throws {
        let result = ExtractedExperience(isExperience: true, name: "Night market", summary: "Market", category: "market",
                                         address: "", openingHours: "", eventDate: value)
        let date = try #require(result.parsedEventDate)
        let parts = Calendar.current.dateComponents([.year, .month, .day], from: date)
        #expect(parts.year == 2026 && parts.month == 12 && parts.day == 20)
    }

    @Test func unknownCategoryFallsBackToOther() {
        let result = ExtractedExperience(isExperience: true, name: "X", summary: "", category: "spaceship",
                                         address: "", openingHours: "", eventDate: "")
        #expect(result.resolvedCategory == .other)
    }
}

@MainActor
struct PhotoAccessTests {
    @Test func settingsLabels() {
        #expect(PhotoAccess.full.settingsLabel == "Full access")
        #expect(PhotoAccess.limited.settingsLabel == "Selected photos")
        #expect(PhotoAccess.none.settingsLabel == "No access")
        #expect(PhotoAccess.full.canScan && PhotoAccess.limited.canScan && !PhotoAccess.none.canScan)
    }

    @Test func googleAccountsAreRecognisedWhenRenamed() {
        // Google accounts renamed in iOS ("Work", "Personal") are spotted by their calendars.
        #expect(CalendarSources.looksLikeGoogle(title: "Work", calendarTitles: ["Launches", "someone@company.com", "Holidays in Canada"]))
        #expect(CalendarSources.looksLikeGoogle(title: "Gmail", calendarTitles: ["Home"]))
        #expect(CalendarSources.looksLikeGoogle(title: "Personal", calendarTitles: ["Holidays in India"]))
        #expect(!CalendarSources.looksLikeGoogle(title: "Fastmail", calendarTitles: ["Calendar", "Family"]))
        #expect(CalendarSources.isEmailAddress("a.b@example.co"))
        #expect(!CalendarSources.isEmailAddress("Team @ work"))
    }
}
