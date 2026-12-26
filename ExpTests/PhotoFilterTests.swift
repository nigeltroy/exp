import CoreLocation
import Foundation
import Testing
import UIKit
@testable import Exp

struct PhotoFilterTests {
    private func pass(_ words: Int = 0, _ labels: [(String, Float)] = [], face: Bool = false, screenshot: Bool = false) -> PhotoFilter.Pass? {
        PhotoFilter.pass(text: Array(repeating: "word", count: words), labels: labels.map { SceneLabel(name: $0.0, confidence: $0.1) }, hasFace: face, isScreenshot: screenshot)
    }

    @Test func screenshotsNeedThreeWordsAndMayShowFaces() {
        #expect(pass(3, face: true, screenshot: true) == .screenshot)
        #expect(pass(2, screenshot: true) == nil)
        #expect(pass(2, [("poster", 0.9)], screenshot: true) == nil)
    }

    @Test func photosNeedFiveWordsAndNoFace() {
        #expect(pass(5) == .words)
        #expect(pass(4) == nil)
        #expect(pass(50, [("storefront", 0.9)], face: true) == nil)
    }

    @Test func printedMatterPassesWithoutWords() {
        #expect(pass(0, [("magazine", 0.3)]) == .labels(["magazine"]))
        #expect(pass(0, [("magazine", 0.29)]) == nil)
        #expect(pass(0, [("bookshelf", 0.9)]) == nil, "Whole labels only")
    }

    @Test func shopfrontsPassOnALowConfidence() {
        #expect(pass(0, [("street", 0.8), ("storefront", 0.15)]) == .labels(["storefront"]))
        #expect(pass(0, [("storefront", 0.14)]) == nil)
        #expect(pass(0, [("supermarket", 0.2)]) == .labels(["supermarket"]))
        let many = (1...12).map { ("label\($0)", Float(0.9)) }
        #expect(pass(0, many + [("storefront", 0.2)]) == .labels(["storefront"]), "Not only the first 8 labels")
    }

    @Test(arguments: ["furniture", "clothing", "food", "sign", "building"])
    func ordinaryThingsAreNoReasonToPass(_ label: String) {
        #expect(pass(0, [(label, 0.9)]) == nil)
    }

    @Test func theExtractorStillGetsTheStrongLabels() {
        let labels = [SceneLabel(name: "storefront", confidence: 0.8), SceneLabel(name: "street", confidence: 0.36),
                      SceneLabel(name: "awning", confidence: 0.35)]
        #expect(VisionAnalyzer.Result(text: [], allLabels: labels).labels == ["storefront", "street"])
    }
}

struct ExpScreenTests {
    @Test(arguments: [
        ["9:41", "To-do", "To try", "Hollow Oak", "Furniture", "Map", "To-do", "Settings"],
        ["Hollow Oak", "Furniture", "Map To-do Settings"],
        ["exp.", "QUEEN ST E", "Corduroy Lounge", "Map", "op-ol", "Settings"],
        ["Corduroy Lounge", "What it is", "Restaurant", "Where", "1012 Queen St E", "Found", "From a screenshot"],
        ["exp.", "Corduroy Lounge", "What it is", "Restaurant"],
        ["Hollow Oak", "I’ve been here", "Report an issue", "Deleteexperience"],
        ["2 experiences in this photo", "Hollow Oak", "Viewing"],
        ["Hollow Oak", "ALSO IN THIS PHOTO", "Bread & Butter", "Café"],
        ["6 of 6", "You’re set.", "Hollow Oak", "Go to my map"]
    ])
    func itsOwnScreensNeverPass(_ text: [String]) {
        for isScreenshot in [true, false] {
            #expect(PhotoFilter.pass(text: text, labels: [SceneLabel(name: "storefront", confidence: 0.9)], hasFace: false,
                                     isScreenshot: isScreenshot) == nil)
        }
    }

    /// The Map with a find's sheet half open: the wordmark is all there is of exp.
    @Test func theWordmarkIsEnoughOnlyOnAScreenshot() {
        func pass(_ text: [String], isScreenshot: Bool) -> PhotoFilter.Pass? {
            PhotoFilter.pass(text: text, labels: [], hasFace: false, isScreenshot: isScreenshot)
        }
        #expect(pass(["9:41", "exp.", "QUEEN ST E", "Corduroy Lounge"], isScreenshot: true) == nil)
        #expect(pass(["Milk 2 litres", "exp.", "12/27 best before"], isScreenshot: false) == .words)
        #expect(pass(["Milk 2 litres", "EXP.", "12/27"], isScreenshot: true) == .screenshot)
        #expect(pass(["Level 4", "EXP", "Map", "Settings"], isScreenshot: true) == .screenshot)
    }

    @Test(arguments: [
        ["Hollow Oak", "Furniture store", "Map", "Settings", "Directions"],
        ["Night Market", "What it is", "Forty food stalls", "Where", "Dundas Square"],
        ["Milk 2L", "EXP. 12/27", "Bakery"],
        ["The best experiences in Toronto", "Get directions", "Report an issue"]
    ])
    func otherAppsAndPostersStillPass(_ text: [String]) {
        #expect(PhotoFilter.pass(text: text, labels: [], hasFace: false, isScreenshot: true) == .screenshot)
    }

    /// Real screenshots of the app, at the size a scan loads them, read by Vision.
    @Test(arguments: ["map", "todo", "detail", "map-sheet", "map-half-sheet", "map-half-sheet-companions", "settings", "photo-viewer"])
    func visionReadsEnoughToRecogniseThem(_ name: String) async throws {
        let url = try #require(Bundle(for: BundleToken.self).url(forResource: "exp-screen-\(name)", withExtension: "jpg"))
        let image = try #require(UIImage(contentsOfFile: url.path)?.cgImage)
        let result = await VisionAnalyzer.analyze(image)
        Attachment.record(result.text.joined(separator: "\n"), named: "Vision read – \(name).txt")
        #expect(PhotoFilter.showsExp(result.text, isScreenshot: true), "Vision read: \(result.text)")
        #expect(!VisionAnalyzer.isCandidate(result, isScreenshot: true))
    }

    private final class BundleToken {}
}

struct FindKindTests {
    private let toronto = CLLocation(latitude: 43.65, longitude: -79.38)

    private func find(_ name: String, _ kind: FindKind?, category: String = "other") -> ExtractedExperience {
        ExtractedExperience(isExperience: true, name: name, summary: "", category: category,
                            address: "", openingHours: "", eventDate: "", kind: kind?.rawValue)
    }

    /// Neither has a name MapKit can be asked for.
    @Test func filmsAndDescribedGoodsAreNeverLookedUpByName() async {
        #expect(await PlaceResolver.resolve(find("Casablanca", .watch), near: toronto, home: toronto) == nil)
        #expect(await PlaceResolver.resolve(find("Handmade ceramics", .goods), near: toronto, home: toronto) == nil)
    }

    @Test func aFilmIsNotARestaurantWithItsName() {
        let film = DuplicateKey(name: "Casablanca", category: .other, kind: .watch)
        #expect(!DuplicateRules.isDuplicate(film, of: DuplicateKey(name: "Casablanca", category: .restaurant)))
        #expect(DuplicateRules.isDuplicate(film, of: film))
        #expect(ExtractedExperience.usable([find("Casablanca", .watch), find("Casablanca", .place, category: "restaurant")]).count == 2)
    }

    @Test func describedGoodsOnlyMergeWhenThePicturesMatch() {
        var goods = DuplicateKey(name: "Handmade ceramics", category: .market, kind: .goods)
        #expect(!DuplicateRules.isDuplicate(goods, of: goods), "Two markets")
        goods.coordinate = toronto.coordinate
        #expect(!DuplicateRules.isDuplicate(goods, of: goods), "Two stalls at one market")
        goods.imageDistance = 0.1
        #expect(DuplicateRules.isDuplicate(goods, of: goods), "The same photo read again")
    }

    @Test func repliesWithoutAKindAreNamedPlaces() throws {
        let json = #"{"isExperience":true,"name":"Hay","summary":"","category":"shop","address":"","openingHours":"","eventDate":""}"#
        #expect(try JSONDecoder().decode(ExtractedExperience.self, from: Data(json.utf8)).resolvedKind == .place)
        #expect(find("Hay", nil).resolvedKind == .place)
    }
}
