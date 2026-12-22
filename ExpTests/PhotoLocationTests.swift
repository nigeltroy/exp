import CoreLocation
import Foundation
import Testing
@testable import Exp

/// Photos without location data borrow it from photos taken around the same time, never from where the phone is now.
struct PhotoLocationTests {
    private let toronto = CLLocationCoordinate2D(latitude: 43.6532, longitude: -79.3832)
    private let mumbai = CLLocationCoordinate2D(latitude: 19.0760, longitude: 72.8777)
    private let start = Date(timeIntervalSince1970: 1_780_000_000)

    @Test func borrowsTheNearestGeotaggedPhotoInTime() {
        let index = PhotoLocationIndex([
            (start, toronto),
            (start.addingTimeInterval(30 * 24 * 3600), mumbai)
        ])
        // A screenshot taken an hour after the Toronto photo, read a month later in India.
        let borrowed = index.location(near: start.addingTimeInterval(3600))
        #expect(borrowed?.coordinate.latitude == toronto.latitude)
        #expect(borrowed?.coordinate.longitude == toronto.longitude)
    }

    @Test func picksTheCloserOfTheTwoNeighbours() {
        let index = PhotoLocationIndex([(start, toronto), (start.addingTimeInterval(4 * 3600), mumbai)])
        #expect(index.location(near: start.addingTimeInterval(3 * 3600))?.coordinate.latitude == mumbai.latitude)
        #expect(index.location(near: start.addingTimeInterval(1 * 3600))?.coordinate.latitude == toronto.latitude)
    }

    @Test func givesNothingOutsideTheWindow() {
        let index = PhotoLocationIndex([(start, toronto)])
        #expect(index.location(near: start.addingTimeInterval(PhotoLocationIndex.window + 60)) == nil)
        #expect(index.location(near: start.addingTimeInterval(-PhotoLocationIndex.window - 60)) == nil)
        #expect(index.location(near: nil) == nil)
        #expect(PhotoLocationIndex([]).location(near: start) == nil)
    }
}

/// "What it is" uses broad categories, and only dated kinds keep a date.
struct CategoryTests {
    @Test func olderCategoriesMapToGeneralOnes() {
        #expect(ExperienceCategory(stored: "food") == .restaurant)
        #expect(ExperienceCategory(stored: "drink") == .cafe)
        #expect(ExperienceCategory(stored: "Jewellery") == .jewelry)
        #expect(ExperienceCategory(stored: "something new") == .other)
    }

    @Test func onlyDatedKindsKeepAnEventDate() {
        let ring = ExtractedExperience(isExperience: true, name: "Emily Gao", summary: "Ring brand", category: "jewelry",
                                       address: "", openingHours: "", eventDate: "2026-12-14")
        let concert = ExtractedExperience(isExperience: true, name: "Jazz", summary: "Concert", category: "concert",
                                          address: "", openingHours: "", eventDate: "2026-12-14")
        #expect(ring.parsedEventDate == nil)
        #expect(concert.parsedEventDate != nil)
    }
}
