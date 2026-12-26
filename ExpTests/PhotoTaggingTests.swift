import CoreGraphics
import Foundation
import ImageIO
import SwiftData
import Testing
import UIKit
@testable import Exp

private let shopLabels = [SceneLabel(name: "storefront", confidence: 0.8), SceneLabel(name: "street", confidence: 0.6),
                          SceneLabel(name: "window_display", confidence: 0.2)]

struct PhotoTagRecordTests {
    @Test func tagsAreCleanedAndNeverRepeat() {
        var record = PhotoTagRecord()
        record.addTag("  Shop   SIGN ", expTags: ["street"])
        record.addTag("shop sign", expTags: ["street"])
        record.addTag("Street", expTags: ["street"])
        record.addTag("   ", expTags: [])
        #expect(record.added == ["shop sign"])
        record.addTag(String(repeating: "a", count: 60), expTags: [])
        #expect(record.added.first?.count == 40)
    }

    @Test func removedExpTagsCanBePutBack() {
        var record = PhotoTagRecord()
        record.toggleExpTag("wood_processed")
        #expect(record.removed == ["wood_processed"])
        record.addTag("wood processed", expTags: ["wood_processed"])
        #expect(record.removed.isEmpty && record.added.isEmpty, "Typing one of exp.'s tags puts it back")
        #expect(record.isEmpty)
    }

    @Test func categoryCorrectionsKeepWhatExpSaid() {
        var record = PhotoTagRecord()
        let id = UUID()
        #expect(record.correct(id, name: "Kiln", current: .shop, to: .cafe) == .cafe)
        #expect(record.correct(id, name: "Kiln", current: .cafe, to: .bar) == .bar)
        #expect(record.corrections == [CategoryCorrection(experienceID: id, name: "Kiln", was: .shop, now: .bar)])
        #expect(record.correct(id, name: "Kiln", current: .bar, to: nil) == .shop, "The saved one stays as exp. had it")
        #expect(record.correction(for: id)?.now == nil && record.corrections.count == 1)
        #expect(record.correct(id, name: "Kiln", current: .shop, to: .shop) == .shop)
        #expect(record.isEmpty, "Picking the original removes the correction")
    }
}

struct TagRulesTests {
    private let read = PhotoRecord(isFinished: true)

    @Test func stages() {
        #expect(TagRules.stage(scanned: nil, trace: nil, hasExperiences: false) == .notRead)
        #expect(TagRules.stage(scanned: PhotoRecord(failedAttempts: 1), trace: .failed, hasExperiences: false) == .notRead)
        #expect(TagRules.stage(scanned: PhotoRecord(failedAttempts: 3), trace: nil, hasExperiences: false) == .failed)
        #expect(TagRules.stage(scanned: PhotoRecord(isFinished: true, foundExperience: true), trace: nil, hasExperiences: false) == .found)
        #expect(TagRules.stage(scanned: nil, trace: nil, hasExperiences: true) == .found, "Shared pictures have no scan record")
        #expect(TagRules.stage(scanned: read, trace: .skipped, hasExperiences: false) == .skipped)
        #expect(TagRules.stage(scanned: read, trace: nil, hasExperiences: false) == nil, "Read before the mode was on")
        #expect(TagRules.stage(scanned: PhotoRecord(), trace: .skipped, hasExperiences: false) == .skipped, "Waiting for a rescan")
    }

    @Test func reasons() {
        func trace(_ stage: PhotoStage, _ words: [String] = [], labels: [SceneLabel] = [], face: Bool? = false, screenshot: Bool = false) -> PhotoTraceRecord {
            PhotoTraceRecord(stage: stage, words: words, labels: labels, hasFace: face, isScreenshot: screenshot)
        }
        func reason(_ trace: PhotoTraceRecord, stage: PhotoStage? = nil) -> String {
            TagRules.reason(stage: stage ?? trace.stage, trace: trace, failure: nil)
        }
        #expect(reason(trace(.found, ["Oak"], labels: shopLabels)) == "Passed the filter on: storefront.")
        #expect(reason(trace(.found, ["one two three four five"])) == "Passed the filter on 5 words.")
        #expect(reason(trace(.nothingFound, ["one two three"], face: true, screenshot: true))
            == "Passed the filter as a screenshot with 3 words. The AI found no experience in it.")
        #expect(reason(trace(.skipped, ["Marrow", "Kitch"], screenshot: true)) == "A screenshot with only 2 words. The AI never saw it.")
        #expect(reason(trace(.skipped, screenshot: true)) == "A screenshot with no words. The AI never saw it.")
        #expect(reason(trace(.skipped, ["one two three four five"], face: true)) == "There’s a face in it. The AI never saw it.")
        #expect(reason(trace(.skipped, ["Hollow Oak", "Map", "To-do", "Settings"], screenshot: true)) == "A screenshot of exp. itself. The AI never saw it.")
        #expect(TagRules.filterReason(trace(.skipped, ["Map", "To-do", "Settings"], screenshot: true)) == "screenshot, exp. itself, 3 words, no matching label")
        let ownScreen = ["Hollow Oak", "Map", "To-do", "Settings"]
        #expect(reason(trace(.found, ownScreen, screenshot: true)) == "Found earlier. The filter would skip it now.")
        #expect(reason(trace(.nothingFound, ownScreen, screenshot: true)) == "Passed an earlier version of the filter. The AI found no experience in it.")
        let skipped = "nothing that looks like a shop, venue or printed page. The AI never saw it."
        #expect(reason(trace(.skipped, ["Marrow", "Kitch"])) == "Only 2 words, and " + skipped)
        #expect(reason(trace(.skipped, ["Marrow"])) == "Only 1 word, and " + skipped)
        #expect(reason(trace(.skipped)) == "No words, and " + skipped)
        #expect(reason(trace(.skipped), stage: .found) == "Found earlier. The filter would skip it now.")
        #expect(reason(trace(.found, ["Oak"])) == "Found earlier. The filter would skip it now.", "Worked out again since")
        let many = ["magazine", "document", "book", "poster"].map { SceneLabel(name: $0, confidence: 0.9) }
        #expect(reason(trace(.found, ["one two three four five"], labels: many)) == "Passed the filter on: magazine, document, book.")
        #expect(TagRules.reason(stage: .failed, trace: nil, failure: "Claude didn’t answer") == "Claude didn’t answer.")
        #expect(TagRules.title(stage: .found, found: 3) == "Read, and 3 found")
    }

    /// Traces already on the phone, kept by the filter before this one, still open and don't claim today's rules.
    @Test func tracesFromTheEarlierFilter() throws {
        let json = #"{"stage":"skipped","usesFilter":true,"words":["a b c d e f"],"labels":[],"found":[]}"#
        var trace = try JSONDecoder().decode(PhotoTraceRecord.self, from: Data(json.utf8))
        #expect(trace.hasFace == nil)
        #expect(TagRules.reason(stage: .skipped, trace: trace, failure: nil) == "An earlier version of the filter skipped it. The AI never saw it.")
        #expect(!TagRules.passedFilter(trace))
        trace.stage = .found
        #expect(TagRules.reason(stage: .found, trace: trace, failure: nil) == "Passed an earlier version of the filter.")
        #expect(TagRules.passedFilter(trace) && TagRules.filterReason(trace) == "read by an earlier version of the filter")
        #expect(TagRules.filterVersion(trace) == 1)
        trace.stage = .skipped
        #expect(TagRules.reason(stage: .found, trace: trace, failure: nil) == "Passed an earlier version of the filter.",
                "Not known whether today's would skip it")

        // Read before, and worked out again since: the export gives today's answer.
        let rebuilt = PhotoTraceRecord(stage: .found, words: ["Oak"], hasFace: false)
        #expect(!TagRules.passedFilter(rebuilt) && TagRules.filterVersion(rebuilt) == 3)
    }

    @Test func titlesSayTheYearOnlyWhenItIsAnother() throws {
        let calendar = Calendar.current
        let now = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 22)))
        func title(_ kind: PhotoKind, year: Int) throws -> String {
            let date = try #require(calendar.date(from: DateComponents(year: year, month: 3, day: 31, hour: 12)))
            return PhotoInfo(key: "a", kind: kind, takenAt: date).title(now: now, calendar: calendar)
        }
        #expect(try !title(.photo, year: 2026).contains("2026"))
        #expect(try title(.photo, year: 2026).hasPrefix("Photo, "))
        #expect(try title(.photo, year: 2018).contains("2018"))
        #expect(PhotoInfo(key: "a", kind: .shared, takenAt: nil).title == "Shared photo")
    }

    @Test func suggestionsAreWeakLabelsThenRecentTags() {
        var record = PhotoTagRecord()
        record.addTag("awning", expTags: [])
        #expect(TagRules.suggestions(labels: shopLabels, recent: ["awning", "coffee", "street"], record: record)
            == ["window display", "coffee"])
        let many = (1...10).map { SceneLabel(name: "label\($0)", confidence: 0.2) }
        #expect(TagRules.suggestions(labels: many, recent: [], record: record).count == 6)
    }

    @Test func gridPositions() {
        func index(_ x: CGFloat, _ y: CGFloat) -> Int? { TagGrid.index(at: CGPoint(x: x, y: y), width: 390, columns: 3, gap: 3, count: 8) }
        #expect(index(10, 10) == 0)
        #expect(index(380, 140) == 5)
        #expect(index(380, 900) == 7, "Below the last photo picks the last one")
        #expect(index(-20, -5) == 0)
    }
}

/// `PhotoTagging` with an in-memory store, made-up photo keys and a stand-in for Vision.
@MainActor
struct PhotoTaggingTests {
    let container: ModelContainer
    let defaults: UserDefaults
    let tagging: PhotoTagging
    private var context: ModelContext { container.mainContext }

    init() throws {
        container = try ModelContainer(for: Experience.self, ScannedPhoto.self, ExperienceReport.self, PhotoTag.self, PhotoTrace.self,
                                       configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        defaults = try #require(UserDefaults(suiteName: "tagging-\(UUID().uuidString)"))
        tagging = PhotoTagging(container: container, defaults: defaults)
        tagging.isOn = true
    }

    private static func image() -> CGImage? {
        UIGraphicsImageRenderer(size: CGSize(width: 4, height: 4)).image { _ in }.cgImage
    }

    private func scan(_ key: String, found: Bool = false) {
        context.insert(ScannedPhoto(localIdentifier: key, record: PhotoRecord(isFinished: true, foundExperience: found)))
    }

    private func waitForRebuild() async throws {
        for _ in 0..<200 where tagging.progress != nil { try await Task.sleep(for: .milliseconds(10)) }
        #expect(tagging.progress == nil)
    }

    @Test func tagsSurviveTurningTheModeOffAndARelaunch() {
        tagging.edit("a") { $0.verdict = .keep; $0.notes = "Real sign" }
        tagging.isOn = false
        #expect(tagging.entries.count == 1)
        let relaunched = PhotoTagging(container: container, defaults: defaults)
        #expect(!relaunched.isOn)
        #expect(relaunched.record(for: "a").notes == "Real sign")
    }

    @Test func resetDeletesEverything() async throws {
        scan("a")
        tagging.refreshStages()
        tagging.edit("a") { $0.verdict = .keep }
        tagging.note(PhotoTraceRecord(stage: .skipped), for: "a")
        await tagging.reset()
        #expect(!tagging.isOn && tagging.entries.isEmpty && tagging.stages.isEmpty)
        #expect(try context.fetchCount(FetchDescriptor<PhotoTag>()) == 0)
        #expect(try context.fetchCount(FetchDescriptor<PhotoTrace>()) == 0)
        #expect(!PhotoTagging(container: container, defaults: defaults).isOn)
    }

    @Test func undoingAnAnswerForgetsThePhoto() throws {
        tagging.edit("a") { $0.verdict = .keep }
        tagging.edit("a") { $0.verdict = nil }
        #expect(tagging.entries.isEmpty)
        #expect(try context.fetchCount(FetchDescriptor<PhotoTag>()) == 0)
    }

    @Test func markingSeveralCanBeUndone() {
        tagging.edit("a") { $0.verdict = .keep; $0.addTag("sign", expTags: []) }
        tagging.markShared(["a"], at: .now)
        let before = tagging.entries["a"]
        let undo = tagging.setVerdict(.filterOut, for: ["a", "b"])
        #expect(tagging.record(for: "a").verdict == .filterOut && tagging.record(for: "b").verdict == .filterOut)
        #expect(tagging.notShared == 2)
        undo()
        #expect(tagging.entries["a"] == before, "Back to its answer, and still shared")
        #expect(tagging.entries["b"] == nil)
    }

    @Test func aLaterEditIsNotSharedYet() {
        tagging.edit("a") { $0.verdict = .keep }
        #expect(tagging.notShared == 1)
        tagging.markShared(["a"], at: .now)
        #expect(tagging.notShared == 0)
        tagging.edit("a") { $0.notes = "More" }
        #expect(tagging.notShared == 1)
    }

    @Test func categoriesChangeTheSavedExperienceAndClearPutsThemBack() throws {
        let kiln = Experience(name: "Kiln", summary: "Coffee", category: .shop, source: .photo, sourceAssetID: "a")
        context.insert(kiln)
        try context.save()
        var plans = 0
        tagging.onExperiencesChanged = { plans += 1 }
        tagging.setCategory(.cafe, of: kiln, in: "a")
        #expect(kiln.category == .cafe && plans == 1)
        tagging.clear("a")
        #expect(kiln.category == .shop && plans == 2 && tagging.entries.isEmpty)
        tagging.setCategory(nil, of: kiln, in: "a")
        #expect(kiln.category == .shop && plans == 2, "Not an experience is only for the export")
        #expect(try context.fetchCount(FetchDescriptor<Experience>()) == 1)
    }

    @Test func rebuildingOnlyRunsTheFilter() async throws {
        for key in ["sign", "dog", "found", "offline"] { scan(key, found: key == "found") }
        tagging.refreshStages()
        #expect(tagging.unresolved == ["sign", "dog", "offline"])
        var analyzed = 0
        tagging.loadImage = { $0 == "offline" ? nil : Self.image() }
        tagging.analyze = { _ in
            analyzed += 1
            return .init(text: analyzed == 1 ? ["one two three four five"] : [], allLabels: [SceneLabel(name: "dog", confidence: 0.2)])
        }
        tagging.rebuildTraces(for: ["sign", "dog", "found", "offline", "never read"])
        #expect(tagging.progress == .init(done: 0, total: 4))
        try await waitForRebuild()
        #expect(analyzed == 3)
        #expect(tagging.stage(of: "sign") == .nothingFound)
        #expect(tagging.stage(of: "dog") == .skipped)
        #expect(tagging.stage(of: "found") == .found)
        #expect(tagging.stage(of: "offline") == nil, "Tried again next time")
        let trace = try #require(tagging.trace(for: "sign"))
        #expect(trace.provider == nil && trace.modelOutput == nil)

        // Next time only the one that couldn't be loaded is left.
        tagging.loadImage = { _ in Self.image() }
        tagging.refreshStages()
        tagging.rebuildTraces(for: ["sign", "dog", "found", "offline"])
        #expect(tagging.progress == .init(done: 3, total: 4))
        try await waitForRebuild()
        #expect(analyzed == 4)
    }

    @Test func tracesAreOnlyKeptWhileTheModeIsOn() {
        tagging.isOn = false
        tagging.note(PhotoTraceRecord(stage: .skipped), for: "a")
        #expect(tagging.trace(for: "a") == nil)
        tagging.isOn = true
        tagging.note(PhotoTraceRecord(stage: .skipped, words: ["one"]), for: "a")
        tagging.note(PhotoTraceRecord(stage: .failed), for: "a")
        #expect(tagging.trace(for: "a")?.stage == .skipped, "A failed rescan doesn't replace an earlier read")
    }

    /// The pipeline tells the trace about a photo the filter skips, without asking any provider.
    @Test func thePipelineNotesASkippedPhoto() async throws {
        let pipeline = ExperiencePipeline(preferences: Preferences(defaults: defaults))
        var noted: [String: PhotoTraceRecord] = [:]
        pipeline.onTrace = { noted[$0] = $1 }
        let blank = UIGraphicsImageRenderer(size: CGSize(width: 200, height: 200)).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 200, height: 200))
        }
        let outcome = try await pipeline.process(image: blank, source: .photo, assetID: "blank", nearby: nil, into: context)
        #expect(!outcome.found)
        #expect(noted["blank"]?.stage == .skipped)
        #expect(noted["blank"]?.provider == nil)
    }

    // MARK: Export

    private func exported(_ sources: [TagExportSource], location: Bool = false,
                          load: ((TagExportSource) async -> (TagExporter.Picture, TagExportFile.Location?))? = nil) async throws -> URL {
        let exporter = TagExporter()
        if let load { exporter.load = load }
        var ready: URL?
        exporter.start(sources, includesLocation: location) { ready = $0 }
        for _ in 0..<500 where ready == nil { try await Task.sleep(for: .milliseconds(10)) }
        return try #require(ready)
    }

    private func jsonPhotos(_ sources: [TagExportSource], location: TagExportFile.Location? = nil) throws -> [[String: Any]] {
        let file = TagExportFile(app: .init(version: "1.0", build: "1", exportedAt: ""), prompt: ExtractionPrompt.instructions,
                                 categories: ExtractedExperience.categories,
                                 photos: sources.enumerated().map { $1.photo(id: "000\($0 + 1)", image: nil, location: location, includesLocation: location != nil) })
        let object = try #require(try JSONSerialization.jsonObject(with: file.json()) as? [String: Any])
        #expect(object["format"] as? Int == 1)
        return try #require(object["photos"] as? [[String: Any]])
    }

    @Test func jsonForEveryStageAndCorrection() throws {
        let key = "SECRET-ASSET-ID/L0/001"
        let kiln = Experience(name: "Kiln", summary: "Coffee", category: .shop, source: .photo, sourceAssetID: key)
        let lantern = Experience(name: "Lantern", summary: "Gig", category: .concert, source: .photo, sourceAssetID: key)
        context.insert(kiln)
        context.insert(lantern)
        context.insert(ExperienceReport(experienceID: kiln.id, photoLocalIdentifier: "REPORTED-ID", reason: .category,
                                        details: "A café", provider: "apple", removed: false))
        try context.save()
        tagging.note(PhotoTraceRecord(stage: .skipped, words: ["Marrow", "Kitch"], labels: [SceneLabel(name: "wood", confidence: 0.62)],
                                      hasFace: false), for: "skipped")
        tagging.edit("skipped") {
            $0.verdict = .keep
            $0.missed = [MissedExperience(name: "Marrow Kitchen", category: .restaurant), MissedExperience(name: "No idea")]
            $0.toggleExpTag("wood")
        }
        tagging.setCategory(.cafe, of: kiln, in: key)
        tagging.setCategory(nil, of: lantern, in: key)
        tagging.refreshStages()

        let sources = tagging.exportSources(onlyUnshared: true, reports: true, context: context)
        let photos = try jsonPhotos(sources)
        #expect(photos.count == 3)
        func photo(where test: @escaping ([String: Any]) -> Bool) throws -> [String: Any] { try #require(photos.first(where: test)) }
        func you(_ photo: [String: Any]) -> [String: Any] { photo["you"] as? [String: Any] ?? [:] }
        func exp(_ photo: [String: Any]) -> [String: Any] { photo["exp"] as? [String: Any] ?? [:] }

        let skipped = try photo { exp($0)["stage"] as? String == "skipped" }
        #expect(you(skipped)["verdict"] as? String == "keep")
        #expect(you(skipped)["tagsRemoved"] as? [String] == ["wood"])
        let filter = try #require(exp(skipped)["filter"] as? [String: Any])
        #expect(filter["passed"] as? Bool == false && filter["reason"] as? String == "2 words, no matching label")
        #expect(filter["version"] as? Int == 3 && filter["face"] as? Bool == false)
        #expect(exp(skipped)["modelOutput"] is NSNull && skipped["image"] is NSNull && skipped["location"] is NSNull)
        let missed = try #require(you(skipped)["experiences"] as? [[String: Any]])
        #expect(missed.map { $0["status"] as? String } == ["missed", "missed"])
        #expect(missed[0]["category"] as? String == "restaurant" && missed[1]["category"] is NSNull)

        let found = try photo { (you($0)["experiences"] as? [[String: Any]])?.contains { $0["name"] as? String == "Kiln" } == true }
        let corrections = try #require(you(found)["experiences"] as? [[String: Any]])
        #expect(corrections.first { $0["name"] as? String == "Kiln" }?["was"] as? String == "shop")
        #expect(corrections.first { $0["name"] as? String == "Lantern" }?["status"] as? String == "notAnExperience")
        let said = try #require(exp(found)["found"] as? [[String: Any]])
        #expect(said.first { $0["name"] as? String == "Kiln" }?["category"] as? String == "shop", "As exp. first said it")

        let reported = try photo { !(($0["reports"] as? [Any])?.isEmpty ?? true) }
        #expect(you(reported)["verdict"] is NSNull)
        #expect(((reported["reports"] as? [[String: Any]])?.first?["reason"] as? String) == "category")
        #expect(tagging.exportSources(onlyUnshared: true, reports: false, context: context).count == 2)
    }

    /// Photos read before the mode was on have no reply to export, only the saved experience.
    @Test func savedAddressesNeedPlaces() throws {
        let kiln = Experience(name: "Kiln", summary: "Coffee", category: .shop, address: "12 Found In Maps Street",
                              source: .photo, sourceAssetID: "first")
        kiln.moreSourceAssetIDs = ["second"]
        context.insert(kiln)
        try context.save()
        tagging.setCategory(.cafe, of: kiln, in: "first")
        tagging.edit("second") { $0.verdict = .keep }
        let sources = tagging.exportSources(onlyUnshared: true, reports: false, context: context)
        #expect(sources.count == 2)

        func found(_ photos: [[String: Any]]) -> [[String: Any]] {
            photos.compactMap { $0["exp"] as? [String: Any] }.compactMap { $0["found"] as? [[String: Any]] }.flatMap(\.self)
        }
        let without = found(try jsonPhotos(sources))
        #expect(without.map { $0["address"] as? String } == ["", ""])
        #expect(without.map { $0["category"] as? String } == ["shop", "shop"], "As exp. said it, on the other photo too")
        let with = found(try jsonPhotos(sources, location: .init(latitude: 1, longitude: 2)))
        #expect(with.map { $0["address"] as? String } == ["12 Found In Maps Street", "12 Found In Maps Street"])

        // An address the AI read off the sign isn't a place looked up from the photo.
        let read = ExtractedExperience(isExperience: true, name: "Kiln", summary: "Coffee", category: "shop",
                                       address: "On the sign", openingHours: "", eventDate: "")
        tagging.note(PhotoTraceRecord(stage: .found, words: ["Kiln"], found: [read]), for: "first")
        let traced = found(try jsonPhotos(tagging.exportSources(onlyUnshared: true, reports: false, context: context)))
        #expect(Set(traced.compactMap { $0["address"] as? String }) == ["On the sign", ""])
    }

    @Test func aPhotoNotCheckedHasNoStage() throws {
        context.insert(ScannedPhoto(localIdentifier: "old", record: PhotoRecord(isFinished: true)))
        try context.save()
        tagging.edit("old") { $0.verdict = .filterOut }
        tagging.refreshStages()
        let photo = try #require(try jsonPhotos(tagging.exportSources(onlyUnshared: true, reports: false, context: context)).first)
        #expect((photo["exp"] as? [String: Any])?["stage"] is NSNull)
    }

    @Test func theFileHoldsNoIdentifiersPlacesOrMetadata() async throws {
        let key = "SECRET-ASSET-ID/L0/001"
        tagging.note(PhotoTraceRecord(stage: .skipped, words: ["Marrow"]), for: key)
        tagging.edit(key) { $0.verdict = .keep }
        let sources = tagging.exportSources(onlyUnshared: true, reports: true, context: context)
        let place = TagExportFile.Location(latitude: 43.6, longitude: -79.3)
        let picture = UIGraphicsImageRenderer(size: CGSize(width: 2000, height: 1000)).image { _ in }
        let jpeg = try #require(ImageEncoding.jpeg(from: picture, maxDimension: 1280))

        for location in [false, true] {
            let zip = try await exported(sources, location: location) { _ in (.jpeg(jpeg), place) }
            #expect(zip.lastPathComponent == TagExportText.folderName(for: .now) + ".zip")
            #expect(try Data(contentsOf: zip).prefix(2) == Data("PK".utf8), "A real zip")
            let folder = zip.deletingPathExtension()
            let json = try String(contentsOf: folder.appending(path: "photos.json"), encoding: .utf8)
            #expect(!json.contains("SECRET-ASSET-ID"))
            #expect(json.contains("43.6") == location, "Places only when asked for")
            #expect(json.contains("\"image\" : \"images/0001.jpg\""))
            #expect(FileManager.default.fileExists(atPath: folder.appending(path: "README.md").path))
            let source = try #require(CGImageSourceCreateWithURL(folder.appending(path: "images/0001.jpg") as CFURL, nil))
            let properties = try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
            #expect(properties[kCGImagePropertyGPSDictionary] == nil)
            #expect(properties[kCGImagePropertyPixelWidth] as? Int == 1280)
            try? FileManager.default.removeItem(at: folder.deletingLastPathComponent())
        }
    }

    @Test func photosThatDontDownloadCanBeLeftOut() async throws {
        for key in ["a", "b"] { tagging.edit(key) { $0.verdict = .keep } }
        let sources = tagging.exportSources(onlyUnshared: true, reports: false, context: context)
        let exporter = TagExporter()
        exporter.load = { $0.info.key == "a" ? (.unavailable, nil) : (.jpeg(Data([0xFF])), nil) }
        var ready: URL?
        exporter.start(sources, includesLocation: false) { ready = $0 }
        for _ in 0..<500 where exporter.state != .missingPhotos(1) { try await Task.sleep(for: .milliseconds(10)) }
        #expect(exporter.state == .missingPhotos(1) && ready == nil)
        exporter.shareWithoutMissing()
        for _ in 0..<500 where ready == nil { try await Task.sleep(for: .milliseconds(10)) }
        let folder = try #require(ready).deletingPathExtension()
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.appending(path: "images").path).count == 1)
        exporter.removeFiles()
        #expect(!FileManager.default.fileExists(atPath: folder.path), "Nothing is left behind")
    }

    /// An installed app's store opens with the two new models and keeps its experiences.
    @Test func existingStoresKeepTheirExperiences() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "tagging-\(UUID().uuidString).store")
        defer { for suffix in ["", "-shm", "-wal"] { try? FileManager.default.removeItem(atPath: url.path + suffix) } }
        try autoreleasepool {
            let old = try ModelContainer(for: Experience.self, ScannedPhoto.self, ExperienceReport.self, configurations: ModelConfiguration(url: url))
            old.mainContext.insert(Experience(name: "Hay", summary: "Furniture", category: .furniture, source: .photo))
            try old.mainContext.save()
        }
        let new = try ModelContainer(for: Experience.self, ScannedPhoto.self, ExperienceReport.self, PhotoTag.self, PhotoTrace.self,
                                     configurations: ModelConfiguration(url: url))
        #expect(try new.mainContext.fetch(FetchDescriptor<Experience>()).map(\.name) == ["Hay"])
        new.mainContext.insert(PhotoTrace(photoKey: "a", record: PhotoTraceRecord(stage: .skipped)))
        try new.mainContext.save()
    }
}
