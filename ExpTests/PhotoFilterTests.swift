import CoreLocation
import Foundation
import Testing
@testable import Exp

struct PhotoFilterTests {
    private func pass(_ words: Int = 0, _ labels: [(String, Float)] = [], face: Bool = false, screenshot: Bool = false) -> PhotoFilter.Pass? {
        PhotoFilter.pass(words: words, labels: labels.map { SceneLabel(name: $0.0, confidence: $0.1) }, hasFace: face, isScreenshot: screenshot)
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

struct ToWatchTests {
    private func film(_ name: String) -> ExtractedExperience {
        ExtractedExperience(isExperience: true, name: name, summary: "Film to watch", category: "other",
                            address: "", openingHours: "", eventDate: "", isToWatch: true)
    }

    @Test func aFilmIsUsableButNeverLookedUpOnTheMap() async {
        #expect(film("Casablanca").isUsable)
        let toronto = CLLocation(latitude: 43.65, longitude: -79.38)
        #expect(await PlaceResolver.resolve(film("Casablanca"), near: toronto, home: toronto) == nil)
    }

    @Test func aFilmIsNotARestaurantWithItsName() {
        let film = DuplicateKey(name: "Casablanca", category: .other, isToWatch: true)
        #expect(!DuplicateRules.isDuplicate(film, of: DuplicateKey(name: "Casablanca", category: .restaurant)))
        #expect(DuplicateRules.isDuplicate(film, of: film))
    }

    @Test func repliesWithoutTheAnswerStillDecode() throws {
        let json = #"{"isExperience":true,"name":"Hay","summary":"","category":"shop","address":"","openingHours":"","eventDate":""}"#
        #expect(try JSONDecoder().decode(ExtractedExperience.self, from: Data(json.utf8)).isToWatch == nil)
    }
}
