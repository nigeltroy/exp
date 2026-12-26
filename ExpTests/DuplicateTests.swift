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

    /// A library photo merged into an experience found in a shared picture comes after it: two pages, two photos.
    @Test func aSharedPictureStaysFirstWhenALibraryPhotoMergesIn() {
        let shared = Experience(name: "Hollow Oak Furniture", summary: "Furniture store", category: .furniture,
                                source: .shared, thumbnail: Data([1]))
        shared.sharedImageID = "share-1"
        let fromLibrary = Experience(name: "Hollow Oak Furniture", summary: "Furniture", category: .furniture,
                                     source: .photo, sourceAssetID: "photo-1", thumbnail: Data([2]))
        DuplicateFinder.merge(fromLibrary, into: shared)
        #expect(shared.sourceAssetID == nil)
        #expect(shared.thumbnail == Data([1]))
        let pages = SourcePhoto.all(for: shared)
        #expect(pages.map { $0.thumbnail } == [Data([1]), nil])
        #expect(pages.map { $0.assetID } == [nil, "photo-1"])
        #expect(pages.map { $0.groupID } == ["share-1", "photo-1"])
    }

    /// Shares saved before `sharedImageID` (a thumbnail and no library photo) keep their picture first too.
    @Test func olderSharesKeepTheirPictureFirst() {
        let shared = Experience(name: "Hay", summary: "", category: .furniture, source: .shared, thumbnail: Data([1]))
        shared.addSourcePhoto("photo-1")
        #expect(shared.sourceAssetID == nil)
        #expect(SourcePhoto.all(for: shared).count == 2)
    }

    /// A share with no picture takes the library photo as its first.
    @Test func aTextShareTakesTheLibraryPhoto() {
        let shared = Experience(name: "Hay", summary: "", category: .furniture, source: .shared)
        let fromLibrary = Experience(name: "Hay", summary: "", category: .furniture, source: .photo,
                                     sourceAssetID: "photo-1", thumbnail: Data([2]))
        DuplicateFinder.merge(fromLibrary, into: shared)
        #expect(shared.sourceAssetID == "photo-1")
        #expect(SourcePhoto.all(for: shared).map { $0.assetID } == ["photo-1"])
    }

    /// Finds from one shared picture group together, like finds from one library photo.
    @Test func findsFromOneSharedPictureShareAGroup() throws {
        let container = try ModelContainer(for: Experience.self, ScannedPhoto.self,
                                           configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = ModelContext(container)
        for name in ["Hay", "Bread & Butter"] {
            let find = Experience(name: name, summary: "", category: .cafe, source: .shared, thumbnail: Data([1]))
            find.sharedImageID = "share-1"
            context.insert(find)
        }
        context.insert(Experience(name: "Elsewhere", summary: "", category: .cafe, source: .photo, sourceAssetID: "share-2"))
        try context.save()
        let pictureID: String? = "share-1"
        let group = try context.fetch(FetchDescriptor<Experience>(
            predicate: #Predicate { $0.sourceAssetID == pictureID || $0.sharedImageID == pictureID }))
        #expect(Set(group.map { $0.name }) == ["Hay", "Bread & Butter"])
        #expect(group.allSatisfy { $0.firstPictureID == "share-1" })
    }

    @Test func mergeSentences() {
        #expect(MergedField.sentence([], name: "Hay", onMap: true) == "It was already on your map.")
        #expect(MergedField.sentence([], name: "Hay", onMap: false) == "It was already in To-do.")
        #expect(MergedField.sentence([.openingHours], name: "Hollow Oak Furniture", onMap: true) == "Added its opening hours to Hollow Oak Furniture.")
        #expect(MergedField.sentence([.address, .openingHours], name: "Hay", onMap: true) == "Added its address and opening hours to Hay.")
    }

    @Test func foundLabels() {
        #expect(Experience.foundLabel(source: .photo, photoCount: 1, foundInPhoto: 1) == "From a photo")
        #expect(Experience.foundLabel(source: .photo, photoCount: 1, foundInPhoto: 3) == "From a photo · 3 found")
        #expect(Experience.foundLabel(source: .screenshot, photoCount: 1, foundInPhoto: 2) == "From a screenshot · 2 found")
        #expect(Experience.foundLabel(source: .photo, photoCount: 3, foundInPhoto: 2) == "From 3 photos")
    }
}
