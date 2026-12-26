import Foundation
import SwiftData
import CoreLocation
import Testing
@testable import Exp

/// "Report an issue": reasons, and undoing a removal.
@MainActor
struct ReportTests {
    @Test func removeStartsOnOnlyForNotAPlaceAndDuplicates() {
        let on = ReportReason.allCases.filter(\.removesByDefault)
        #expect(on == [.notPlace, .duplicate])
        #expect(ReportReason.allCases.count == 7)
        #expect(ReportReason(rawValue: "notPlace")?.title(for: .cafe) == "Not a place or event")
    }

    @Test func undoBringsBackEverythingStored() throws {
        let container = try ModelContainer(for: Experience.self, ScannedPhoto.self, ExperienceReport.self,
                                           configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = ModelContext(container)
        let original = Experience(name: "Hay", summary: "Furniture store", category: .furniture,
                                  address: "1 King St", coordinate: .init(latitude: 43.6, longitude: -79.4),
                                  openingHours: "Mon-Sat 10-6", source: .photo, sourceAssetID: "A", thumbnail: Data([1, 2]))
        original.addSourcePhoto("B")
        original.placeID = "place-1"
        original.sharedImageID = "share-1"
        original.foundBy = "claude"
        original.isDone = true
        original.kind = .goods
        context.insert(original)
        let report = ExperienceReport(experienceID: original.id, photoLocalIdentifier: "A", reason: .notPlace,
                                      details: "A poster", provider: "apple", removed: true)
        context.insert(report)
        try context.save()

        let id = original.id
        let snapshot = ExperienceSnapshot(original)
        context.delete(original)
        try context.save()
        #expect(try context.fetchCount(FetchDescriptor<Experience>()) == 0)

        context.insert(snapshot.restore())
        context.delete(report)
        try context.save()

        let back = try #require(try context.fetch(FetchDescriptor<Experience>()).first)
        #expect(back.id == id)
        #expect(back.name == "Hay")
        #expect(back.category == .furniture)
        #expect(back.address == "1 King St")
        #expect(back.coordinate?.latitude == 43.6)
        #expect(back.sourceAssetIDs == ["A", "B"])
        #expect(back.placeID == "place-1")
        #expect(back.sharedImageID == "share-1")
        #expect(back.foundBy == "claude")
        #expect(back.thumbnail == Data([1, 2]))
        #expect(back.isDone)
        #expect(back.kind == .goods)
        #expect(try context.fetchCount(FetchDescriptor<ExperienceReport>()) == 0)
    }
}
