import CoreLocation
import Foundation
import Testing
@testable import Exp

/// Names compare the way a person would read them.
struct NameMatchTests {
    @Test(arguments: [
        ("Hollow Oak Furniture", "HOLLOW OAK FURNITURE CO."),
        ("Café Pamenar", "Cafe Pamenar"),
        ("Hay", "HAY Furniture"),
        ("Bread & Butter", "Bread and Butter"),
        ("The Corduroy Lounge", "Corduroy Lounge"),
        ("Corduroy Lounge", "Corduroy Loungue"),
        ("Joe's Pizza", "Joes Pizza")
    ])
    func sameNames(_ pair: (String, String)) {
        #expect(NameMatch.isSameName(pair.0, pair.1), "\(pair.0) vs \(pair.1): \(NameMatch.similarity(pair.0, pair.1))")
    }

    @Test(arguments: [
        ("Hollow Oak Furniture", "Oak & Iron Furniture"),
        ("Corduroy Lounge", "Velvet Lounge"),
        ("Joe's Pizza", "Pizza Pizza"),
        ("Hay", "Hayward Bakery")
    ])
    func differentNames(_ pair: (String, String)) {
        #expect(!NameMatch.isSameName(pair.0, pair.1), "\(pair.0) vs \(pair.1): \(NameMatch.similarity(pair.0, pair.1))")
    }

    @Test func mapKitResultsMustCarryTheNameThatWasRead() {
        // A nearby furniture store MapKit offers for a shop it doesn't know.
        #expect(NameMatch.similarity("Oak & Iron Furniture", "Hollow Oak Furniture") < PlaceResolver.nameThreshold)
        #expect(NameMatch.similarity("Hollow Oak Furniture Co", "Hollow Oak Furniture") >= PlaceResolver.nameThreshold)
    }
}

/// When a new find is one already saved.
struct DuplicateRulesTests {
    private let queenStreet = CLLocationCoordinate2D(latitude: 43.6626, longitude: -79.3375)
    private let fiftyMetresOn = CLLocationCoordinate2D(latitude: 43.6630, longitude: -79.3375)
    private let acrossTown = CLLocationCoordinate2D(latitude: 43.7000, longitude: -79.4000)

    private func key(_ name: String, _ category: ExperienceCategory = .restaurant, at coordinate: CLLocationCoordinate2D? = nil,
                     place: String? = nil, date: Date? = nil, image: Float? = nil) -> DuplicateKey {
        DuplicateKey(name: name, category: category, coordinate: coordinate, placeID: place, eventDate: date, imageDistance: image)
    }

    @Test func sameMapKitPlaceIsADuplicateWhateverTheName() {
        #expect(DuplicateRules.isDuplicate(key("Corduroy", place: "I1"), of: key("Corduroy Lounge & Bar", place: "I1")))
    }

    @Test func sameNameCloseByIsADuplicate() {
        #expect(DuplicateRules.isDuplicate(key("Corduroy Lounge", at: queenStreet), of: key("Corduroy Lounge", at: fiftyMetresOn)))
    }

    @Test func sameNameWithoutAPlaceIsADuplicate() {
        // A brand with no shop: read twice from two screenshots.
        #expect(DuplicateRules.isDuplicate(key("Emily Gao", .jewelry), of: key("EMILY GAO", .jewelry, at: queenStreet)))
    }

    @Test func sameNameAcrossTownIsAnotherBranch() {
        #expect(!DuplicateRules.isDuplicate(key("Pizza Nova", at: queenStreet), of: key("Pizza Nova", at: acrossTown)))
    }

    @Test func sameEventOnAnotherDayIsKept() {
        let day = Date(timeIntervalSince1970: 1_780_000_000)
        let nextWeek = day.addingTimeInterval(7 * 24 * 3600)
        #expect(!DuplicateRules.isDuplicate(key("Night Market", .market, date: day), of: key("Night Market", .market, date: nextWeek)))
        #expect(DuplicateRules.isDuplicate(key("Night Market", .market, date: day), of: key("Night Market", .market, date: day.addingTimeInterval(3600))))
    }

    @Test func aSimilarPhotoForgivesAMisreadName() {
        // The same sign read as "Hollow Oak" and "Holow Oak Furn.".
        #expect(!DuplicateRules.isDuplicate(key("Hollow Oak"), of: key("Holow Oak Furn")))
        #expect(DuplicateRules.isDuplicate(key("Hollow Oak", image: 0.1), of: key("Holow Oak Furn", image: 0.1)))
    }

    @Test func aSimilarPhotoAloneIsNotEnough() {
        // Two screenshots of the same app showing different places look alike.
        #expect(!DuplicateRules.isDuplicate(key("Corduroy Lounge", image: 0.05), of: key("Harbourfront Jazz", image: 0.05)))
    }
}
