import CoreLocation
import Foundation
import SwiftData
import Testing
@testable import Exp

/// The 18 categories: stored values, labels, search words and what Film & TV leaves out.
@MainActor
struct NewCategoryTests {
    @Test(arguments: [
        ("restaurant", "Restaurant"), ("cafe", "Café"), ("bar", "Bar"), ("shop", "Shop"), ("clothing", "Clothing"),
        ("jewelry", "Jewelry"), ("furniture", "Furniture"), ("beauty", "Beauty & wellness"), ("market", "Market"),
        ("concert", "Concert & stage"), ("event", "Event"), ("culture", "Culture"), ("outdoors", "Outdoors"),
        ("activity", "Activity"), ("other", "Other")
    ])
    func everyOldStoredValueLoadsWithItsNewLabel(_ raw: String, _ label: String) {
        #expect(ExperienceCategory(stored: raw).rawValue == raw)
        #expect(ExperienceCategory(stored: raw).label == label)
    }

    @Test func theMenuOrder() {
        #expect(ExperienceCategory.allCases.map(\.rawValue) == [
            "restaurant", "cafe", "bakery", "bar", "shop", "clothing", "jewelry", "furniture", "beauty", "market", "concert",
            "event", "culture", "stay", "outdoors", "activity", "film", "other"
        ])
    }

    @Test func otherWordsForTheNewOnes() {
        for word in ["bakery", "Dessert", "patisserie"] { #expect(ExperienceCategory(stored: word) == .bakery) }
        for word in ["stay", "hotel", " Hostel ", "guesthouse"] { #expect(ExperienceCategory(stored: word) == .stay) }
        for word in ["film", "Movie", "tv", "show", "anime"] { #expect(ExperienceCategory(stored: word) == .film) }
    }

    @Test func everyCategoryHasOneGlyph() {
        for category in ExperienceCategory.allCases {
            #expect((category.systemImage == nil) != (category.glyphAsset == nil), "\(category)")
        }
    }

    @Test(arguments: [
        ("museum", ExperienceCategory.culture), ("gallery", .culture), ("Beauty", .beauty), ("sauna", .beauty), ("concert", .concert),
        ("live music", .concert), ("gelato", .bakery), ("hotel", .stay), ("movie", .film), ("film", .film)
    ])
    func searchFindsACategoryByItsOtherWords(_ query: String, _ category: ExperienceCategory) {
        #expect(Experience(name: "Halden", summary: "", category: category, source: .photo).matches(query: query))
        #expect(!Experience(name: "Halden", summary: "", category: .furniture, source: .photo).matches(query: query))
    }

    @Test func searchNeedsEveryWord() {
        let saved = Experience(name: "Halden House", summary: "Design collection", category: .culture, source: .photo)
        #expect(saved.matches(query: "museum halden"))
        #expect(!saved.matches(query: "museum marlowe"))
    }

    // MARK: Film & TV

    private func find(_ kind: FindKind?, _ category: String, date: String = "") -> ExtractedExperience {
        ExtractedExperience(isExperience: true, name: "The Last Lighthouse", summary: "", category: category, address: "",
                            openingHours: "", eventDate: date, kind: kind?.rawValue)
    }

    @Test func kindDecidesWhatIsAFilm() {
        #expect(find(.watch, "other").resolvedCategory == .film)
        #expect(find(.watch, "event", date: "2026-12-30").resolvedCategory == .film)
        #expect(find(.watch, "event", date: "2026-12-30").parsedEventDate == nil)
        // A screening at a named venue keeps its date.
        #expect(find(.place, "film", date: "2026-12-30").resolvedCategory == .event)
        #expect(find(.place, "film", date: "2026-12-30").parsedEventDate != nil)
        #expect(find(nil, "film").resolvedCategory == .event)
        #expect(find(.goods, "film").resolvedCategory == .other)
        #expect(find(.goods, "market").resolvedCategory == .market)
    }

    @Test func aFilmHasNoPlaceUntilItsCategoryIsChangedBack() {
        let film = Experience(name: "The Last Lighthouse", summary: "", category: .event, address: "2 Nowhere St",
                              coordinate: .init(latitude: 43.65, longitude: -79.34), source: .photo)
        let here = CLLocation(latitude: 43.66, longitude: -79.34)
        #expect(film.mapCoordinate != nil && film.doneButtonTitle == "I've been here")

        film.category = .film
        #expect(film.mapCoordinate == nil && film.shownAddress == nil && film.distance(from: here) == nil)
        #expect(film.rowDetail(here: here) == "Film & TV")
        #expect(film.doneButtonTitle == "I’ve watched this")
        #expect(!film.matches(query: "nowhere"), "Search doesn't find it by an address it doesn't show")
        film.isDone = true
        #expect(film.doneButtonTitle == "Mark as not done")

        film.category = .event
        #expect(film.mapCoordinate?.latitude == 43.65 && film.shownAddress == "2 Nowhere St")
    }

    @Test func aFilmsReportLeavesOutPlaceAndDate() {
        #expect(ReportReason.options(for: .film) == [.notPlace, .name, .category, .duplicate, .other])
        #expect(ReportReason.notPlace.title(for: .film) == "Not a film or show")
        #expect(ReportReason.notPlace.subtitle(for: .film) == "Nothing here to watch")
        #expect(ReportReason.options(for: .cafe) == ReportReason.allCases)
        #expect(ReportReason.notPlace.subtitle(for: .cafe) == "Nothing here to go to or try")
    }

    @Test func sharedAgainSaysMapOnlyWithAPin() {
        let place = CLLocationCoordinate2D(latitude: 43.65, longitude: -79.34)
        func notice(_ category: ExperienceCategory, at coordinate: CLLocationCoordinate2D?) -> AppModel.MergeNotice {
            AppModel.MergeNotice(experience: Experience(name: "Halden", summary: "", category: category, coordinate: coordinate,
                                                        source: .shared), filled: [])
        }
        #expect(notice(.film, at: place).title == "Already in To-do")
        #expect(notice(.film, at: nil).sentence == "It was already in To-do.")
        #expect(notice(.shop, at: nil).title == "Already in To-do")
        #expect(notice(.shop, at: place).title == "Already on your map")
        #expect(notice(.shop, at: place).sentence == "It was already on your map.")
    }

    /// A screenshot of a film's report sheet, whose first reason isn't the one places have.
    @Test func aFilmsReportSheetIsRecognisedAsExp() {
        #expect(PhotoFilter.showsExp(["The Last Lighthouse", ReportReason.notPlace.title(for: .film)], isScreenshot: true))
    }

    @Test func theInstructionsNameTheNewCategories() {
        #expect(ExtractedExperience.categories.count == 18)
        #expect(ExtractionPrompt.instructions.contains("the category film."))
        #expect(!ExtractionPrompt.instructions.contains("the category other."))
        #expect(ExtractionPrompt.instructions.contains("bakery is for bakeries, patisseries, ice cream, dessert and cake shops."))
    }

    // MARK: Duplicates

    @Test func aBakerySavedAsACafeIsFoundAgain() throws {
        let context = try makeContext()
        let saved = Experience(name: "Sable & Rye", summary: "Coffee", category: .cafe, source: .photo)
        context.insert(saved)
        try context.save()
        func existing(_ category: ExperienceCategory) -> Experience? {
            DuplicateFinder.existing(matching: DuplicateKey(name: "Sable and Rye", category: category), featurePrint: nil, in: context)
        }
        #expect(existing(.bakery)?.id == saved.id)
        #expect(existing(.restaurant)?.id == saved.id)
        #expect(existing(.bar) == nil && existing(.furniture) == nil)
    }

    /// Saved as a place before exp. knew films, then corrected to Film & TV in photo tagging.
    @Test func aFilmCorrectedByHandIsFoundAgain() throws {
        let context = try makeContext()
        let saved = Experience(name: "The Last Lighthouse", summary: "Film", category: .other, source: .photo)
        context.insert(saved)
        try context.save()
        func existing(_ category: ExperienceCategory, _ kind: FindKind) -> Experience? {
            DuplicateFinder.existing(matching: DuplicateKey(name: "The Last Lighthouse", category: category, kind: kind),
                                     featurePrint: nil, in: context)
        }
        #expect(existing(.film, .watch) == nil, "A place with a film's name")
        saved.category = .film
        #expect(existing(.film, .watch)?.id == saved.id)
        #expect(existing(.other, .place)?.id == saved.id, "Read as before")
        #expect(existing(.restaurant, .place) == nil)
    }
}

/// The one-time move of experiences saved with the old categories.
@MainActor
struct CategoryMoveTests {
    @Test(arguments: [
        (ExperienceCategory.restaurant, "Dessert bar", ExperienceCategory.bakery), (.cafe, "French Pâtisserie", .bakery),
        (.cafe, "ICE-CREAM shop", .bakery), (.restaurant, "Coffee, cakes", .bakery), (.other, "Boutique hotel", .stay),
        (.other, "Guest house", .stay), (.other, "Cosy B&B", .stay), (.other, "Country Inn", .stay)
    ])
    func moves(_ from: ExperienceCategory, _ summary: String, _ to: ExperienceCategory) {
        #expect(CategoryMove.destination(for: from, kind: .place, summary: summary) == to)
    }

    @Test(arguments: [
        (ExperienceCategory.bar, "Hotel bar"), (.restaurant, "Hotel restaurant"), (.restaurant, "Pancakes"), (.cafe, "Coffee shop"),
        (.other, "Dinner club"), (.other, "Cake tins"), (.shop, "Cake shop"), (.other, "")
    ])
    func leavesTheRest(_ category: ExperienceCategory, _ summary: String) {
        #expect(CategoryMove.destination(for: category, kind: .place, summary: summary) == nil)
    }

    @Test func everythingToWatchBecomesAFilm() {
        #expect(CategoryMove.destination(for: .event, kind: .watch, summary: "Film to watch") == .film)
        #expect(CategoryMove.destination(for: .film, kind: .watch, summary: "Film to watch") == nil)
        #expect(CategoryMove.destination(for: .other, kind: .watch, summary: "Film to watch") == .film)
        #expect(CategoryMove.destination(for: .other, kind: .watch, summary: "Hotel drama") == .film)
        #expect(CategoryMove.destination(for: .other, kind: .place, summary: "Film to watch") == nil)
    }

    @Test func runsOnceAndSkipsCorrectedOnes() throws {
        let context = try makeContext()
        let suite = "CategoryMoveTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let bakery = Experience(name: "Sable & Rye", summary: "Bakery", category: .cafe, source: .photo)
        let corrected = Experience(name: "Kiln", summary: "Cake and coffee", category: .cafe, source: .photo)
        let film = Experience(name: "The Last Lighthouse", summary: "Film to watch", category: .other, source: .screenshot)
        film.kind = .watch
        let show = Experience(name: "Tidewater", summary: "Show to watch", category: .event, eventDate: .now, source: .photo)
        let correctedShow = Experience(name: "Saltmarsh", summary: "Show to watch", category: .event, source: .photo)
        show.kind = .watch
        correctedShow.kind = .watch
        for experience in [bakery, corrected, film, show, correctedShow] { context.insert(experience) }
        var record = PhotoTagRecord()
        _ = record.correct(corrected.id, name: "Kiln", current: .shop, to: .cafe)
        _ = record.correct(correctedShow.id, name: "Saltmarsh", current: .other, to: .event)
        context.insert(PhotoTag(photoKey: "a", record: record, updatedAt: .now, takenAt: nil, kind: .photo))
        try context.save()

        CategoryMove.runOnce(in: context, defaults: defaults)
        #expect(bakery.category == .bakery && film.category == .film)
        #expect(show.category == .film && show.eventDate != nil && show.datedEvent == nil, "The date is kept, not shown")
        #expect(corrected.category == .cafe && correctedShow.category == .event, "Corrected by hand")
        #expect(!context.hasChanges, "Saved")

        // A later find, or a category changed back, is left alone.
        bakery.category = .cafe
        CategoryMove.runOnce(in: context, defaults: defaults)
        #expect(bakery.category == .cafe)
    }
}

@MainActor
private func makeContext() throws -> ModelContext {
    ModelContext(try ModelContainer(for: Experience.self, ScannedPhoto.self, ExperienceReport.self, PhotoTag.self, PhotoTrace.self,
                                    configurations: ModelConfiguration(isStoredInMemoryOnly: true)))
}
