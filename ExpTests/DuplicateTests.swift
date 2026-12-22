import CoreLocation
import Foundation
import SwiftData
import Testing
@testable import Exp

/// Names compare by their distinctive words, the way a person would read them.
struct NameMatchTests {
    @Test(arguments: [
        ("Hollow Oak Furniture", "HOLLOW OAK FURNITURE CO."),
        ("Café Pamenar", "Cafe Pamenar"),
        ("Hay", "HAY Furniture"),
        ("Bread & Butter", "Bread and Butter"),
        ("The Corduroy Lounge", "Corduroy Lounge"),
        ("Corduroy Lounge", "Corduroy Loungue"),
        ("Joe's Pizza", "Joes Pizza"),
        ("The Shop", "The Shop"),
        ("Corduroy", "Corduroy Lounge"),
        ("Corduroy Lounge", "Corduroy Lounge & Bar")
    ])
    func sameNames(_ pair: (String, String)) {
        #expect(NameMatch.isSameName(pair.0, pair.1), "\(pair.0) vs \(pair.1)")
    }

    @Test(arguments: [
        ("Hollow Oak Furniture", "Oak & Iron Furniture"),
        ("Corduroy Lounge", "Velvet Lounge"),
        ("Joe's Pizza", "Pizza Pizza"),
        ("Hay", "Hayward Bakery"),
        ("Pizza", "Pizza Nova"),
        ("Toronto", "Toronto Zoo"),
        ("Bar", "Bar Raval"),
        ("Art Gallery of Ontario", "Art Gallery of Hamilton"),
        ("Summer Night Market", "Summer Light Market"),
        ("Thai Express", "Sushi Express"),
        ("The Shop", "The Other Shop"),
        ("Hollow Oak Cafe", "Hollow Oak Furniture"),
        ("Royal Bar", "Royal Bakery"),
        ("Ontario Cafe", "Art Gallery of Ontario")
    ])
    func differentNames(_ pair: (String, String)) {
        #expect(!NameMatch.isSameName(pair.0, pair.1), "\(pair.0) vs \(pair.1)")
    }

    @Test(arguments: [
        ("Oak & Iron Furniture", "Hollow Oak Furniture"),
        ("Pizza Nova", "Pizza"),
        ("Art Gallery of Hamilton", "Art Gallery of Ontario"),
        ("Massey College", "Massey Hall"),
        ("Royal Ontario Museum", "Art Gallery of Ontario"),
        ("Ontario Science Centre", "Art Gallery of Ontario"),
        ("Hollow Oak Cafe", "Hollow Oak Furniture")
    ])
    func mapResultsForAnotherPlaceAreRejected(_ pair: (result: String, read: String)) {
        #expect(!NameMatch.resultMatches(pair.result, readName: pair.read), "\(pair.result) for \(pair.read)")
    }

    @Test(arguments: [
        ("Hollow Oak Furniture – Queen St W", "Hollow Oak Furniture Co"),
        ("Massey Hall", "Massey Hall"),
        ("HAY", "Hay"),
        ("Corduroy Lounge", "Corduroy")
    ])
    func mapResultsForThePlaceAreAccepted(_ pair: (result: String, read: String)) {
        #expect(NameMatch.resultMatches(pair.result, readName: pair.read), "\(pair.result) for \(pair.read)")
    }

    @Test func anExactNameIsPreferredOverALongerOne() {
        #expect(NameMatch.bestResult(["Hay Street Kitchen", "HAY"], readName: "Hay") == 1)
        #expect(NameMatch.bestResult(["Massey College", "Massey Hall"], readName: "Massey Hall") == 1)
        #expect(NameMatch.bestResult(["Massey College"], readName: "Massey Hall") == nil)
    }

    @Test(arguments: ["Massey Hall", "Massey Hall, Toronto", "Massey Hall, 178 Victoria St, Toronto"])
    func theVenueIsThePartBeforeTheFirstComma(_ address: String) {
        #expect(PlaceResolver.venueName(in: address) == "Massey Hall")
        #expect(NameMatch.isSameName("Massey Hall", PlaceResolver.venueName(in: address)))
    }

    @Test func aCityOrStreetBeforeTheCommaIsNotAVenue() {
        #expect(!NameMatch.isSameName("Toronto Zoo", PlaceResolver.venueName(in: "Toronto, ON")))
        #expect(!NameMatch.isSameName("Queen St W Barbers", PlaceResolver.venueName(in: "Queen St W, Toronto")))
    }
}

/// When a new find is one already saved.
struct DuplicateRulesTests {
    private let queenStreet = CLLocationCoordinate2D(latitude: 43.6626, longitude: -79.3375)
    private let fiftyMetresOn = CLLocationCoordinate2D(latitude: 43.6630, longitude: -79.3375)
    private let threeHundredMetresOn = CLLocationCoordinate2D(latitude: 43.6653, longitude: -79.3375)
    private let acrossTown = CLLocationCoordinate2D(latitude: 43.7000, longitude: -79.4000)
    private let day = Date(timeIntervalSince1970: 1_780_000_000)

    private func key(_ name: String, _ category: ExperienceCategory = .restaurant, at coordinate: CLLocationCoordinate2D? = nil,
                     place: String? = nil, date: Date? = nil, image: Float? = nil) -> DuplicateKey {
        DuplicateKey(name: name, category: category, coordinate: coordinate, placeID: place, eventDate: date, imageDistance: image)
    }

    @Test func sameMapKitPlaceIsADuplicateWhateverTheName() {
        #expect(DuplicateRules.isDuplicate(key("Corduroy", place: "I1"), of: key("Corduroy Lounge & Bar", place: "I1")))
    }

    @Test func differentKindsCloseTogetherAreKept() {
        #expect(!DuplicateRules.isDuplicate(key("Hollow Oak Cafe", .cafe, at: queenStreet),
                                            of: key("Hollow Oak Furniture", .furniture, at: fiftyMetresOn)))
    }

    @Test func differentMapKitPlacesAreKeptEvenWhenCloseAndAlike() {
        #expect(!DuplicateRules.isDuplicate(key("Pizza Nova", at: queenStreet, place: "I1"),
                                            of: key("Pizza Nova", at: threeHundredMetresOn, place: "I2")))
    }

    @Test func aRecurringEventOnAnotherDayIsKeptEvenAtTheSamePlace() {
        let nextWeek = day.addingTimeInterval(7 * 24 * 3600)
        #expect(!DuplicateRules.isDuplicate(key("Night Market", .market, place: "I1", date: day),
                                            of: key("Night Market", .market, place: "I1", date: nextWeek)))
        #expect(DuplicateRules.isDuplicate(key("Night Market", .market, date: day),
                                           of: key("Night Market", .market, date: day.addingTimeInterval(3600))))
    }

    @Test func sameNameCloseByIsADuplicate() {
        #expect(DuplicateRules.isDuplicate(key("Corduroy Lounge", at: queenStreet), of: key("Corduroy Lounge", at: fiftyMetresOn)))
    }

    @Test func sameNameAcrossTownIsAnotherBranch() {
        #expect(!DuplicateRules.isDuplicate(key("Pizza Nova", at: queenStreet), of: key("Pizza Nova", at: acrossTown)))
    }

    @Test func sameNameWithoutAPlaceNeedsTheSameKindOrTheSamePicture() {
        // A brand with no shop, read from two screenshots.
        #expect(DuplicateRules.isDuplicate(key("Emily Gao", .jewelry), of: key("EMILY GAO", .jewelry, at: queenStreet)))
        // "Hay" the furniture brand and a café called Hay.
        #expect(!DuplicateRules.isDuplicate(key("Hay", .furniture), of: key("Hay", .cafe)))
        #expect(DuplicateRules.isDuplicate(key("Hay", .furniture, image: 0.1), of: key("Hay", .cafe, image: 0.1)))
    }

    @Test func aSimilarPictureNeverJoinsDifferentNames() {
        // App screenshots look alike whatever place they show.
        #expect(!DuplicateRules.isDuplicate(key("Thai Express", image: 0.05), of: key("Sushi Express", image: 0.05)))
    }
}

/// Finding the saved duplicate in a store, and merging into it.
@MainActor
struct DuplicateFinderTests {
    private func makeContext() throws -> ModelContext {
        let container = try ModelContainer(for: Experience.self, ScannedPhoto.self,
                                           configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        return ModelContext(container)
    }

    @Test func findsTheSavedOneAndFillsOnlyItsGaps() throws {
        let context = try makeContext()
        let saved = Experience(name: "Hollow Oak Furniture", summary: "Furniture store", category: .furniture,
                               address: "1012 Queen St E", source: .photo)
        context.insert(saved)
        try context.save()

        let new = Experience(name: "HOLLOW OAK FURNITURE CO.", summary: "Furniture", category: .furniture,
                             address: "somewhere else", coordinate: .init(latitude: 43.6626, longitude: -79.3375),
                             openingHours: "Mon–Sat 10 AM–7 PM", source: .screenshot, thumbnail: Data([1, 2, 3]))
        let key = DuplicateKey(name: new.name, category: new.category, coordinate: new.coordinate)
        let found = try #require(DuplicateFinder.existing(matching: key, featurePrint: nil, in: context))
        #expect(found.id == saved.id)

        DuplicateFinder.merge(new, into: found)
        #expect(found.name == "Hollow Oak Furniture")
        #expect(found.summary == "Furniture store")
        #expect(found.address == "1012 Queen St E")
        #expect(found.openingHours == "Mon–Sat 10 AM–7 PM")
        #expect(found.latitude == 43.6626)
        #expect(found.thumbnail == Data([1, 2, 3]))
    }

    @Test func findsNothingForADifferentPlace() throws {
        let context = try makeContext()
        context.insert(Experience(name: "Pizza Nova", summary: "Pizza", category: .restaurant, source: .photo))
        try context.save()
        let key = DuplicateKey(name: "Pizza", category: .restaurant)
        #expect(DuplicateFinder.existing(matching: key, featurePrint: nil, in: context) == nil)
    }
}

/// What a merge adds, and how the detail and the Map card describe it.
@MainActor
struct MergeAndSourceTests {
    @Test func mergeReportsWhatItFilledAndKeepsBothPhotos() {
        let saved = Experience(name: "Hollow Oak Furniture", summary: "Furniture store", category: .furniture,
                               source: .photo, sourceAssetID: "photo-1")
        let new = Experience(name: "Hollow Oak Furniture", summary: "Furniture", category: .furniture,
                             address: "1012 Queen St E", openingHours: "Mon–Sat 10 AM–7 PM", source: .photo,
                             sourceAssetID: "photo-2")
        let filled = DuplicateFinder.merge(new, into: saved)
        #expect(filled == [.address, .openingHours])
        #expect(saved.sourceAssetIDs == ["photo-1", "photo-2"])
        // The same photo again adds nothing.
        DuplicateFinder.merge(new, into: saved)
        #expect(saved.sourceAssetIDs == ["photo-1", "photo-2"])
    }

    @Test func mergeSentences() {
        #expect(MergedField.sentence([], name: "Hay") == "It was already on your map.")
        #expect(MergedField.sentence([.openingHours], name: "Hollow Oak Furniture") == "Added its opening hours to Hollow Oak Furniture.")
        #expect(MergedField.sentence([.address, .openingHours], name: "Hay") == "Added its address and opening hours to Hay.")
    }

    @Test func foundLabels() {
        #expect(Experience.foundLabel(source: .photo, photoCount: 1, foundInPhoto: 1) == "From a photo")
        #expect(Experience.foundLabel(source: .photo, photoCount: 1, foundInPhoto: 3) == "From a photo · 3 found")
        #expect(Experience.foundLabel(source: .screenshot, photoCount: 1, foundInPhoto: 2) == "From a screenshot · 2 found")
        #expect(Experience.foundLabel(source: .photo, photoCount: 3, foundInPhoto: 2) == "From 3 photos")
    }
}
