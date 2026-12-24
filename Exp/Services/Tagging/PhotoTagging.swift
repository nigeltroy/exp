#if DEBUG
import CoreGraphics
import Foundation
import Observation
import Photos
import SwiftData
import UIKit

/// What a photo is, for its title and the export.
nonisolated struct PhotoInfo: Equatable, Sendable {
    /// `PHAsset.localIdentifier`, or `Experience.sharedImageID` for a shared picture.
    var key: String
    var kind: PhotoKind
    var takenAt: Date?

    /// "Photo, Mar 14", or "Photo, Mar 14, 2018" from another year.
    var title: String { title() }

    func title(now: Date = .now, calendar: Calendar = .current) -> String {
        kind.title + (takenAt.map { ", " + Self.day($0, month: .abbreviated, now: now, calendar: calendar) } ?? "")
    }

    static func day(_ date: Date, month: Date.FormatStyle.Symbol.Month, now: Date = .now, calendar: Calendar = .current) -> String {
        let style = Date.FormatStyle.dateTime.month(month).day()
        return date.formatted(calendar.isDate(date, equalTo: now, toGranularity: .year) ? style : style.year())
    }
}

/// Photo tagging (Settings › Developer, developer builds only): the switch, what was tagged, and what exp. did with
/// each photo. It only ever runs Vision on this iPhone; it has no access to the extractors, so opening it can't
/// cost anything.
@Observable
final class PhotoTagging {
    /// One photo's tags and whether they've been shared since they last changed.
    struct Entry: Equatable {
        var record: PhotoTagRecord
        var updatedAt: Date
        var sharedAt: Date?
        var info: PhotoInfo

        var needsSharing: Bool { sharedAt.map { updatedAt > $0 } ?? true }
    }

    struct Progress: Equatable {
        var done: Int
        var total: Int
    }

    /// Settings › Developer › Photo tagging. Off hides everything and keeps the tags.
    var isOn: Bool {
        didSet {
            guard isOn != oldValue else { return }
            defaults.set(isOn, forKey: Self.key)
            if !isOn { rebuildTask?.cancel() }
        }
    }

    /// Photos with something tagged, by photo key.
    private(set) var entries: [String: Entry] = [:]
    /// Each known photo's stage. A photo missing here hasn't been read, or is still to be worked out (`unresolved`).
    private(set) var stages: [String: PhotoStage] = [:]
    /// Photos read with nothing found, before the mode was on: the filter's answer is worked out by `rebuild`.
    private(set) var unresolved: Set<String> = []
    /// "Checking what was skipped", or nil when it isn't running.
    private(set) var progress: Progress?

    /// A changed category changes the digests and nudges.
    @ObservationIgnored var onExperiencesChanged: () -> Void = {}
    /// Replaced in tests.
    @ObservationIgnored var loadImage: (String) async -> CGImage? = { key in
        guard let asset = PhotoLibraryImages.asset(key) else { return nil }
        return await PhotoScanner.loadImage(for: asset).0?.cgImage
    }
    @ObservationIgnored var analyze: (CGImage) async -> VisionAnalyzer.Result = { await VisionAnalyzer.analyze($0) }

    @ObservationIgnored private let container: ModelContainer
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var rebuildTask: Task<Void, Never>?
    /// Photos with a trace.
    @ObservationIgnored private var traced: Set<String> = []
    /// Photos read to the end.
    @ObservationIgnored private var finished: Set<String> = []
    /// Photos with an experience, saved now or found when they were read.
    @ObservationIgnored private var withExperiences: Set<String> = []
    @ObservationIgnored private var inProgress: Set<String> = []

    private static let key = "developer.photoTagging"
    private static let batchSize = 50

    private var context: ModelContext { container.mainContext }

    init(container: ModelContainer, defaults: UserDefaults = .standard) {
        self.container = container
        self.defaults = defaults
        isOn = defaults.bool(forKey: Self.key)
        loadEntries()
    }

    // MARK: Loading

    private func loadEntries() {
        let rows = (try? context.fetch(FetchDescriptor<PhotoTag>())) ?? []
        entries = Dictionary(rows.map { row in
            (row.photoKey, Entry(record: row.record, updatedAt: row.updatedAt, sharedAt: row.sharedAt,
                                 info: PhotoInfo(key: row.photoKey, kind: PhotoKind(rawValue: row.kindRaw) ?? .photo,
                                                 takenAt: row.takenAt)))
        }, uniquingKeysWith: { first, _ in first })
    }

    /// Works out every photo's stage from the scan records, the traces and the saved experiences.
    func refreshStages() {
        var traceDescriptor = FetchDescriptor<PhotoTrace>()
        traceDescriptor.propertiesToFetch = [\.photoKey, \.stageRaw]
        let traces = Dictionary(((try? context.fetch(traceDescriptor)) ?? []).map { ($0.photoKey, PhotoStage(rawValue: $0.stageRaw)) },
                                uniquingKeysWith: { first, _ in first })
        let scanned = Dictionary(((try? context.fetch(FetchDescriptor<ScannedPhoto>())) ?? []).map { ($0.localIdentifier, $0.record) },
                                 uniquingKeysWith: { first, _ in first })
        var experienceDescriptor = FetchDescriptor<Experience>()
        experienceDescriptor.propertiesToFetch = [\.sourceAssetID, \.moreSourceAssetIDs, \.sharedImageID]
        var pictured = Set<String>()
        for experience in (try? context.fetch(experienceDescriptor)) ?? [] {
            pictured.formUnion(experience.sourceAssetIDs)
            if let shared = experience.sharedImageID { pictured.insert(shared) }
        }

        traced = Set(traces.filter { $0.value != .failed }.keys)
        finished = Set(scanned.filter(\.value.isFinished).keys)
        withExperiences = pictured.union(scanned.filter(\.value.foundExperience).keys)
        var stages: [String: PhotoStage] = [:]
        var unresolved = Set<String>()
        for key in Set(traces.keys).union(scanned.keys).union(pictured) {
            if let stage = TagRules.stage(scanned: scanned[key], trace: traces[key] ?? nil, hasExperiences: pictured.contains(key)) {
                stages[key] = stage
            } else {
                unresolved.insert(key)
            }
        }
        self.stages = stages
        self.unresolved = unresolved
    }

    /// Nil while it's still being worked out.
    func stage(of key: String) -> PhotoStage? {
        unresolved.contains(key) ? nil : stages[key] ?? .notRead
    }

    func trace(for key: String) -> PhotoTraceRecord? { traceRow(key)?.record }

    private func traceRow(_ key: String) -> PhotoTrace? {
        try? context.fetch(FetchDescriptor<PhotoTrace>(predicate: #Predicate { $0.photoKey == key })).first
    }

    /// Settings › Couldn’t read's reason for a photo that failed.
    func failureReason(for key: String, provider: AIProvider) -> String? {
        let descriptor = FetchDescriptor<ScannedPhoto>(predicate: #Predicate { $0.localIdentifier == key })
        return try? context.fetch(descriptor).first?.failureReason(fallback: provider)
    }

    /// What the photo is: from the library, else what was noted when it was tagged, else the experience it gave.
    func info(for key: String) -> PhotoInfo {
        if let asset = PhotoLibraryImages.asset(key) { return Self.info(for: asset) }
        if let entry = entries[key] { return entry.info }
        let experience = context.experiences(inPhoto: key).first
        if let experience, experience.sharedImageID == key {
            return PhotoInfo(key: key, kind: .shared, takenAt: experience.createdAt)
        }
        return PhotoInfo(key: key, kind: experience?.source == .screenshot ? .screenshot : .photo)
    }

    /// The small copy kept with an experience from this picture: all there is of a shared one, and what's left of a
    /// deleted photo.
    func savedThumbnail(for key: String) -> Data? {
        context.experiences(inPhoto: key).first { $0.firstPictureID == key && $0.thumbnail != nil }?.thumbnail
    }

    private static func info(for asset: PHAsset) -> PhotoInfo {
        PhotoInfo(key: asset.localIdentifier, kind: asset.mediaSubtypes.contains(.photoScreenshot) ? .screenshot : .photo,
                  takenAt: asset.creationDate)
    }

    // MARK: Tagging

    func record(for key: String) -> PhotoTagRecord { entries[key]?.record ?? PhotoTagRecord() }

    /// Tags used recently on any photo, for the suggestions.
    var recentTags: [String] {
        entries.values.sorted { $0.updatedAt > $1.updatedAt }.prefix(20).flatMap(\.record.added)
    }

    var notShared: Int { entries.values.count(where: \.needsSharing) }

    /// Changes one photo's tags and saves. A photo with nothing left tagged is forgotten.
    func edit(_ key: String, _ change: (inout PhotoTagRecord) -> Void) {
        let before = self.record(for: key)
        var record = before
        change(&record)
        guard record != before else { return }
        if record.isEmpty {
            put([key: nil])
        } else {
            put([key: Entry(record: record, updatedAt: .now, sharedAt: entries[key]?.sharedAt,
                            info: entries[key]?.info ?? self.info(for: key))])
        }
    }

    /// Writes these entries (nil deletes) in one save.
    private func put(_ changes: [String: Entry?]) {
        for keys in Array(changes.keys).chunked(by: 200) {
            let descriptor = FetchDescriptor<PhotoTag>(predicate: #Predicate { keys.contains($0.photoKey) })
            let rows = Dictionary(((try? context.fetch(descriptor)) ?? []).map { ($0.photoKey, $0) }, uniquingKeysWith: { first, _ in first })
            for key in keys {
                guard let entry = changes[key] ?? nil else {
                    if let row = rows[key] { context.delete(row) }
                    continue
                }
                let row: PhotoTag
                if let existing = rows[key] {
                    row = existing
                    row.record = entry.record
                    row.updatedAt = entry.updatedAt
                } else {
                    row = PhotoTag(photoKey: key, record: entry.record, updatedAt: entry.updatedAt,
                                   takenAt: entry.info.takenAt, kind: entry.info.kind)
                    context.insert(row)
                }
                row.sharedAt = entry.sharedAt
            }
        }
        try? context.save()
        var entries = self.entries
        for (key, entry) in changes { entries[key] = entry }
        self.entries = entries
    }

    /// Select › Keep or Filter out. Returns an undo that gives each photo back the answer it had.
    func setVerdict(_ verdict: TagVerdict, for keys: Set<String>) -> @MainActor () -> Void {
        let before = keys.reduce(into: [String: Entry?]()) { $0[$1] = .some(entries[$1]) }
        var changes: [String: Entry?] = [:]
        for key in keys where record(for: key).verdict != verdict {
            var entry = entries[key] ?? Entry(record: PhotoTagRecord(), updatedAt: .now, info: self.info(for: key))
            entry.record.verdict = verdict
            entry.updatedAt = .now
            changes[key] = .some(entry)
        }
        put(changes)
        let marked = changes
        return { [weak self] in
            guard let self else { return }
            // Photos not changed since go back exactly; one edited meanwhile only gets its answer back.
            var restored: [String: Entry?] = [:]
            for key in marked.keys {
                let old = before[key] ?? nil
                if self.entries[key] == (marked[key] ?? nil) {
                    restored[key] = .some(old)
                } else {
                    self.edit(key) { $0.verdict = old?.record.verdict }
                }
            }
            self.put(restored)
        }
    }

    /// Corrects an experience's category here and on the map; nil is "Not an experience".
    func setCategory(_ category: ExperienceCategory?, of experience: Experience, in key: String) {
        var result = experience.category
        edit(key) { result = $0.correct(experience.id, name: experience.name, current: experience.category, to: category) }
        guard experience.category != result else { return }
        experience.category = result
        try? context.save()
        onExperiencesChanged()
    }

    /// Clear: forgets everything said about the photo and puts back the categories exp. chose.
    func clear(_ key: String) {
        let corrections = record(for: key).corrections
        var changed = false
        for correction in corrections {
            let id = correction.experienceID
            let descriptor = FetchDescriptor<Experience>(predicate: #Predicate { $0.id == id })
            // Left alone if it was corrected again from another photo.
            guard let now = correction.now, let experience = try? context.fetch(descriptor).first,
                  experience.category == now else { continue }
            experience.category = correction.was
            changed = true
        }
        put([key: nil])
        if changed { onExperiencesChanged() }
    }

    /// A finished share. Edits made after `date` stay "not shared yet".
    func markShared(_ keys: [String], at date: Date) {
        var changes: [String: Entry?] = [:]
        for key in keys {
            guard var entry = entries[key] else { continue }
            entry.sharedAt = date
            changes[key] = .some(entry)
        }
        put(changes)
    }

    // MARK: Traces

    /// From the pipeline, for each picture it reads.
    func note(_ record: PhotoTraceRecord, for key: String) {
        guard isOn else { return }
        save(record, for: key)
    }

    private func save(_ record: PhotoTraceRecord, for key: String) {
        if let row = traceRow(key) {
            // A failed rescan doesn't replace what an earlier read showed.
            if record.stage == .failed, row.stageRaw != PhotoStage.failed.rawValue { return }
            row.replace(with: record)
        } else {
            context.insert(PhotoTrace(photoKey: key, record: record))
        }
        try? context.save()
        guard record.stage != .failed else { return }
        traced.insert(key)
        if record.stage == .found { withExperiences.insert(key) }
        stages[key] = record.stage
        unresolved.remove(key)
    }

    /// Photos read before the mode was on have no trace: runs Vision and the filter on them again, newest first,
    /// to learn their words and labels and whether they were skipped. Picks up where it stopped. Vision only: no
    /// extractor, so it's free with every provider.
    func rebuildTraces(for keys: [String]) {
        guard isOn, rebuildTask == nil else { return }
        let read = keys.filter(finished.contains)
        let pending = read.filter { !traced.contains($0) }
        guard !pending.isEmpty else { return }
        progress = Progress(done: read.count - pending.count, total: read.count)
        rebuildTask = Task { [weak self] in
            batches: for batch in pending.chunked(by: Self.batchSize) {
                await Task.yield()
                for key in batch {
                    guard let self, !Task.isCancelled, self.isOn else { break batches }
                    await self.rebuildTrace(for: key)
                    self.progress?.done += 1
                }
            }
            self?.progress = nil
            self?.rebuildTask = nil
        }
    }

    /// One photo, at once: the photo that was just opened doesn't wait for its turn.
    func rebuildTrace(for key: String) async {
        guard isOn, finished.contains(key), !traced.contains(key), inProgress.insert(key).inserted else { return }
        defer { inProgress.remove(key) }
        guard let image = await loadImage(key), !Task.isCancelled else { return }  // Tried again next time.
        let vision = await analyze(image)
        // Reset, or a scan that read it meanwhile, wins.
        guard !Task.isCancelled, isOn, finished.contains(key), !traced.contains(key) else { return }
        let isScreenshot = info(for: key).kind == .screenshot
        let stage = TagRules.rebuiltStage(hasExperiences: withExperiences.contains(key),
                                          passesFilter: VisionAnalyzer.isCandidate(vision, isScreenshot: isScreenshot))
        save(PhotoTraceRecord(stage: stage, words: vision.text, labels: vision.allLabels, hasFace: vision.hasFace,
                              isScreenshot: isScreenshot), for: key)
    }

    // MARK: Reset

    /// Reset app: turns the mode off and deletes every tag and trace.
    func reset() async {
        isOn = false
        rebuildTask?.cancel()
        await rebuildTask?.value
        try? context.delete(model: PhotoTag.self)
        try? context.delete(model: PhotoTrace.self)
        try? context.save()
        defaults.removeObject(forKey: Self.key)
        entries = [:]
        stages = [:]
        unresolved = []
        traced = []
        finished = []
        withExperiences = []
    }
}

extension PhotoTagging {
    /// UI tests (`-uitest.seedTagging YES`): the simulator's own photos in every stage, with made-up words and
    /// labels, and the first with two experiences.
    func seedForUITests() {
        try? context.delete(model: PhotoTag.self)
        try? context.delete(model: PhotoTrace.self)
        try? context.delete(model: ScannedPhoto.self)
        try? context.delete(model: ExperienceReport.self)
        entries = [:]
        let assets = PhotoScanner.fetchAssets(since: .distantPast)
        let shop = [SceneLabel(name: "storefront", confidence: 0.8), SceneLabel(name: "street", confidence: 0.6),
                    SceneLabel(name: "building", confidence: 0.5), SceneLabel(name: "window_display", confidence: 0.2),
                    SceneLabel(name: "awning", confidence: 0.15)]
        let wood = [SceneLabel(name: "wood_processed", confidence: 0.7), SceneLabel(name: "plant", confidence: 0.5),
                    SceneLabel(name: "outdoor", confidence: 0.4), SceneLabel(name: "sign", confidence: 0.2)]
        let traces = [
            PhotoTraceRecord(stage: .found, words: ["HOLLOW OAK", "FURNITURE", "Mon–Sat 10–7", "KILN"], labels: shop, hasFace: false,
                             provider: AIProvider.apple.rawValue, modelOutput: #"{"experiences":[]}"#),
            PhotoTraceRecord(stage: .skipped, words: ["Marrow", "Kitch"], labels: wood, hasFace: false),
            PhotoTraceRecord(stage: .nothingFound, words: ["TOTAL 23.40", "CARD", "THANK YOU", "TABLE 4"],
                             labels: [SceneLabel(name: "receipt", confidence: 0.9), SceneLabel(name: "document", confidence: 0.7)], hasFace: false,
                             provider: AIProvider.apple.rawValue, modelOutput: #"{"experiences":[]}"#),
            PhotoTraceRecord(stage: .skipped, labels: [SceneLabel(name: "dog", confidence: 0.9)], hasFace: false)
        ]
        for index in 0..<assets.count {
            let key = assets.object(at: index).localIdentifier
            let trace = traces[index % traces.count]
            if index > 0, index == assets.count - 1 {
                // The oldest was read before the mode was on, and can't be loaded now.
                let load = loadImage
                loadImage = { $0 == key ? nil : await load($0) }
            } else {
                context.insert(PhotoTrace(photoKey: key, record: trace))
            }
            context.insert(ScannedPhoto(localIdentifier: key, record: PhotoRecord(isFinished: true, foundExperience: index == 0)))
            if index == 0 {
                for (name, category) in [("Hollow Oak", ExperienceCategory.furniture), ("Kiln Coffee", .shop)] {
                    context.insert(Experience(name: name, summary: category.label, category: category, source: .photo, sourceAssetID: key))
                }
            }
        }
        try? context.save()
        refreshStages()
    }
}
#endif
