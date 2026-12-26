#if DEBUG
import CoreLocation
import Foundation
import Observation
import Photos
import SwiftData
import UIKit

// The export for Claude: exp-tags-YYYY-MM-DD.zip with README.md, photos.json and the photos. See the design
// handoff (photo-tagging-handoff.md) for the format.

/// Encodes nil as `null` instead of leaving the key out.
nonisolated struct Nullable<Value: Encodable>: Encodable {
    var value: Value?
    init(_ value: Value?) { self.value = value }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        if let value { try container.encode(value) } else { try container.encodeNil() }
    }
}

/// photos.json.
nonisolated struct TagExportFile: Encodable {
    struct App: Encodable {
        var version: String
        var build: String
        var exportedAt: String
    }

    struct Photo: Encodable {
        var id: String
        var image: Nullable<String>
        var takenOn: Nullable<String>
        var kind: PhotoKind
        var location: Nullable<Location>
        var exp: Exp
        var you: You
        var reports: [Report]
    }

    struct Location: Encodable, Equatable {
        var latitude: Double
        var longitude: Double
    }

    struct Exp: Encodable {
        var stage: Nullable<PhotoStage>
        var filter: Nullable<Filter>
        var words: [String]
        var labels: [Label]
        var provider: Nullable<String>
        var modelOutput: Nullable<String>
        var found: [Found]
    }

    struct Filter: Encodable {
        var passed: Bool
        var reason: String
        var version: Int
        var face: Nullable<Bool>
    }

    struct Label: Encodable {
        var name: String
        var confidence: Double
    }

    struct Found: Encodable {
        var name: String
        var summary: String
        var category: String
        var address: String
        var openingHours: String
        var eventDate: String
        var kind: String
    }

    struct You: Encodable {
        var verdict: Nullable<TagVerdict>
        var tagsAdded: [String]
        var tagsRemoved: [String]
        var experiences: [Correction]
        var notes: String
    }

    /// `was` only for recategorised ones and ones that aren't an experience.
    struct Correction: Encodable {
        enum Status: String, Encodable { case recategorised, notAnExperience, missed }
        var name: String
        var category: Nullable<String>
        var status: Status
        var was: String?
    }

    struct Report: Encodable, Sendable {
        var reason: String
        var details: String
        var createdAt: String
    }

    var format = 1
    var app: App
    var prompt: String
    var categories: [String]
    var photos: [Photo]

    func json() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
        return try encoder.encode(self)
    }
}

/// One photo to export, as values. The key is only used to load the picture; it never goes in the file.
nonisolated struct TagExportSource: Sendable {
    var info: PhotoInfo
    /// Nil when it isn't known whether the filter skipped it: still being checked, or the photo couldn't be loaded.
    var stage: PhotoStage?
    var trace: PhotoTraceRecord?
    /// What exp. found, as it first said it.
    var found: [ExtractedExperience]
    /// `found` comes from the saved experiences, not from the AI's reply. Their addresses may have come from Maps,
    /// searched near where the photo was taken, so they only go in the file with the photos' places.
    var foundIsSaved = false
    var record: PhotoTagRecord
    var reports: [TagExportFile.Report] = []
    /// The small copy kept with an experience or a report, for shared pictures and deleted photos.
    var savedCopy: Data?

    func photo(id: String, image: String?, location: TagExportFile.Location?, includesLocation: Bool) -> TagExportFile.Photo {
        let corrections = record.corrections.map { correction in
            TagExportFile.Correction(name: correction.name, category: Nullable(correction.now?.rawValue),
                                     status: correction.now == nil ? .notAnExperience : .recategorised, was: correction.was.rawValue)
        }
        let missed = record.missed.map {
            TagExportFile.Correction(name: $0.name, category: Nullable($0.category?.rawValue), status: .missed)
        }
        return TagExportFile.Photo(
            id: id,
            image: Nullable(image),
            takenOn: Nullable(info.takenAt.map(Self.day)),
            kind: info.kind,
            location: Nullable(location),
            exp: .init(
                stage: Nullable(stage),
                filter: Nullable(trace.map {
                    TagExportFile.Filter(passed: TagRules.passedFilter($0), reason: TagRules.filterReason($0),
                                         version: TagRules.filterVersion($0), face: Nullable($0.hasFace))
                }),
                words: trace?.words ?? [],
                labels: (trace?.labels ?? []).map { .init(name: $0.name, confidence: (Double($0.confidence) * 1_000).rounded() / 1_000) },
                provider: Nullable(trace?.provider),
                modelOutput: Nullable(trace?.modelOutput),
                found: found.map {
                    .init(name: $0.name, summary: $0.summary, category: $0.category,
                          address: foundIsSaved && !includesLocation ? "" : $0.address,
                          openingHours: $0.openingHours, eventDate: $0.eventDate, kind: $0.resolvedKind.rawValue)
                }
            ),
            you: .init(verdict: Nullable(record.verdict), tagsAdded: record.added, tagsRemoved: record.removed,
                       experiences: corrections + missed, notes: record.notes),
            reports: reports
        )
    }

    /// "2026-03-14" where the phone is.
    static func day(_ date: Date) -> String {
        date.formatted(Date.ISO8601FormatStyle(timeZone: .current).year().month().day())
    }
}

nonisolated enum TagExportText {
    static func readme(version: String, build: String, photos: Int) -> String {
        """
        # exp. photo tags

        Corrections one person made to what exp. (version \(version), build \(build)) did with \(photos) of their own photos. \
        Use them to improve the on-device filter that decides which photos the AI sees, and the prompt it's given.

        - `photos.json`: one entry per photo, described below.
        - `images/`: the photos, at most 1280 px, encoded as exp. sends them to the AI. No metadata. Shared pictures and \
        photos deleted since are 360 px copies, the only ones exp. keeps, and `image` is null when there's no picture at all.

        ## photos.json

        - `prompt`, `categories`: the instructions the AI had, and the categories it could choose.
        - `photos[].kind`: photo, screenshot, or shared (sent to exp. from another app; never filtered).
        - `photos[].location`: where it was taken, only if the person chose to include it.
        - `photos[].exp`: what exp. did.
          - `stage`: found (an experience), nothingFound (the AI read it and found none), skipped (the filter stopped it; the \
        AI never saw it), failed, or notRead. Null when exp. found nothing and nothingFound can't be told from skipped: the photo \
        couldn't be loaded to check, or the check hadn't finished.
          - `filter`: whether it passed and why. A picture of exp. itself never passes. A screenshot passes with \(PhotoFilter.screenshotWords) words or more. A photo \
        passes if no face was found in it and it has \(PhotoFilter.photoWords) words or more, a label for printed matter at \
        \(PhotoFilter.printedThreshold) or above, or a label for a shop or venue at \(PhotoFilter.placeThreshold) or above. `version` is 3 for these rules; 2 was the same without the one about exp. itself. It's this version's answer for the saved words, so `passed` can be false for a photo \
        the AI read before (stage found or nothingFound). Photos with \
        1 were judged by the filter before them, so their corrections say nothing about these. `face`: whether a face was \
        found, null when that wasn't checked (version 1).
          - `words`: the text Vision read. `labels`: every Vision scene label at 0.1 or above.
          - `provider`, `modelOutput`: which AI read it and its reply as it came. Null if it wasn't asked, or if the photo was \
        read before tagging was turned on.
          - `found`: the experiences, as exp. first gave them. `kind` is place (it has a name of its own), watch (a film or show) \
        or goods (seen on display with no shop or maker name, so the name only describes them). For photos read before tagging was turned on, `address` may \
        have been looked up in Maps, so it's empty unless the person chose to include where photos were taken.
        - `photos[].you`: what the person said.
          - `verdict`: keep (exp. should read photos like this), filterOut (it shouldn't), or null.
          - `tagsAdded`, `tagsRemoved`: tags they added, and labels they said were wrong.
          - `experiences`: corrections only. `status` is recategorised (`was` is exp.'s category), notAnExperience, or missed \
        (exp. should have found it; `category` may be null).
          - `notes`: anything else.
        - `photos[].reports`: problems reported from the app about this photo's experiences.

        """
    }

    /// "exp-tags-2026-12-22"
    static func folderName(for date: Date) -> String { "exp-tags-" + TagExportSource.day(date) }

    /// "12 photos · about 4 MB"
    static func size(photos: Int) -> String {
        let megabytes = max(1, Int((Double(photos) * 0.3).rounded(.up)))
        return "\(photos) \(photos == 1 ? "photo" : "photos") · about \(megabytes) MB"
    }
}

extension PhotoTagging {
    /// Everything to export, newest first: tagged photos (all, or the ones not shared yet), and with `reports` every
    /// reported photo too.
    func exportSources(onlyUnshared: Bool, reports includeReports: Bool, context: ModelContext) -> [TagExportSource] {
        let reports = includeReports ? (try? context.fetch(FetchDescriptor<ExperienceReport>(sortBy: [SortDescriptor(\.createdAt)]))) ?? [] : []
        // A report whose photo isn't known stands on its own.
        let reportsByKey = Dictionary(grouping: reports) { $0.photoLocalIdentifier ?? $0.sharedImageID ?? $0.id.uuidString }
        let tagged = entries.values.filter { !onlyUnshared || $0.needsSharing }.map(\.info.key)

        let keys = Set(tagged).union(reportsByKey.keys)
        let experiencesByKey = Self.experiencesByPicture(context)
        let traces = Self.traces(for: Array(keys), context)
        // What exp. first said about an experience whose category was corrected, on whichever photo that was.
        let firstSaid = Dictionary(entries.values.flatMap(\.record.corrections).map { ($0.experienceID, $0.was) },
                                   uniquingKeysWith: { first, _ in first })

        return keys.map { key in
            let reports = reportsByKey[key] ?? []
            let trace = traces[key]
            let experiences = experiencesByKey[key] ?? []
            let record = self.record(for: key)
            let found = trace.map(\.found) ?? []
            var info = entries[key]?.info ?? self.info(for: key)
            if entries[key] == nil, reports.contains(where: { $0.sharedImageID == key }) { info.kind = .shared }
            let isRead = !reports.isEmpty || !experiences.isEmpty
            return TagExportSource(
                info: info,
                stage: self.stage(of: key).map { $0 == .notRead && isRead ? .found : $0 },
                trace: trace,
                found: found.isEmpty ? experiences.map {
                    ExtractedExperience($0, said: record.correction(for: $0.id)?.was ?? firstSaid[$0.id])
                } : found,
                foundIsSaved: found.isEmpty,
                record: record,
                reports: reports.map {
                    .init(reason: $0.reasonRaw, details: $0.details, createdAt: $0.createdAt.formatted(.iso8601))
                },
                savedCopy: experiences.first { $0.firstPictureID == key && $0.thumbnail != nil }?.thumbnail
                    ?? reports.lazy.compactMap(\.thumbnail).first
            )
        }
        .sorted { ($0.info.takenAt ?? .distantPast, $0.info.key) > ($1.info.takenAt ?? .distantPast, $1.info.key) }
    }

    /// Every experience by the pictures it was found in, as `ModelContext.experiences(inPhoto:)` gives them, read once.
    private static func experiencesByPicture(_ context: ModelContext) -> [String: [Experience]] {
        let all = (try? context.fetch(FetchDescriptor<Experience>(sortBy: [SortDescriptor(\.createdAt)]))) ?? []
        var byPicture: [String: [Experience]] = [:]
        for experience in all {
            for key in Set([experience.sourceAssetID, experience.sharedImageID].compactMap(\.self)) {
                byPicture[key, default: []].append(experience)
            }
        }
        for experience in all {
            for key in Set(experience.moreSourceAssetIDs) where key != experience.sourceAssetID && key != experience.sharedImageID {
                byPicture[key, default: []].append(experience)
            }
        }
        return byPicture
    }

    private static func traces(for keys: [String], _ context: ModelContext) -> [String: PhotoTraceRecord] {
        // In groups: one fetch can't take any number of keys.
        stride(from: 0, to: keys.count, by: 200).reduce(into: [:]) { traces, start in
            let group = Array(keys[start..<min(start + 200, keys.count)])
            let rows = (try? context.fetch(FetchDescriptor<PhotoTrace>(predicate: #Predicate { group.contains($0.photoKey) }))) ?? []
            for row in rows { traces[row.photoKey] = row.record }
        }
    }
}

extension ExtractedExperience {
    /// A saved experience as exp. said it, for photos with no trace of the reply.
    init(_ experience: Experience, said category: ExperienceCategory?) {
        self.init(isExperience: true, name: experience.name, summary: experience.summary,
                  category: (category ?? experience.category).rawValue, address: experience.address ?? "",
                  openingHours: experience.openingHours ?? "",
                  eventDate: experience.eventDate.map(TagExportSource.day) ?? "", kind: experience.kindRaw)
    }
}

/// Builds the zip, one photo at a time, so a large export never holds more than one picture in memory.
@Observable
final class TagExporter {
    enum State: Equatable {
        case ready
        case preparing(Int, of: Int)
        /// This many photos couldn't be downloaded from iCloud.
        case missingPhotos(Int)
        case failed
    }

    enum Picture: Sendable {
        case jpeg(Data)
        /// It was deleted, or exp. can't see it: exported without a picture.
        case none
        /// Still in the library but not downloadable now.
        case unavailable
    }

    private(set) var state: State = .ready

    /// The picture and place for a library photo. Replaced in tests.
    @ObservationIgnored var load: (TagExportSource) async -> (Picture, TagExportFile.Location?) = TagExporter.loadFromLibrary

    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var folder: URL?
    @ObservationIgnored private var sources: [TagExportSource] = []
    @ObservationIgnored private var includesLocation = false
    /// File names written so far and places, by index in `sources`.
    @ObservationIgnored private var images: [Int: String] = [:]
    @ObservationIgnored private var locations: [Int: TagExportFile.Location] = [:]
    @ObservationIgnored private var unavailable: [Int] = []
    @ObservationIgnored private var onReady: (URL) -> Void = { _ in }

    /// Prepares the file and hands it to `onReady`, unless photos couldn't be downloaded (`missingPhotos`).
    func start(_ sources: [TagExportSource], includesLocation: Bool, onReady: @escaping (URL) -> Void) {
        cancel()
        self.sources = sources
        self.includesLocation = includesLocation
        self.onReady = onReady
        images = [:]
        locations = [:]
        run(Array(sources.indices), acceptsMissing: false)
    }

    /// Try again: only the photos that didn't download.
    func retryMissing() { run(unavailable, acceptsMissing: false) }

    /// Their labels and tags go without a picture.
    func shareWithoutMissing() { run([], acceptsMissing: true) }

    /// Stops, and deletes what was written.
    func cancel() {
        task?.cancel()
        task = nil
        state = .ready
        removeFiles()
    }

    /// After the share sheet has closed.
    func removeFiles() {
        if let folder { try? FileManager.default.removeItem(at: folder) }
        folder = nil
    }

    private func run(_ indices: [Int], acceptsMissing: Bool) {
        let total = sources.count
        task = Task { [weak self] in
            guard let self else { return }
            do {
                let folder = try self.workFolder()
                if !indices.isEmpty { self.unavailable = [] }
                for (position, index) in indices.enumerated() {
                    self.state = .preparing(total - indices.count + position + 1, of: total)
                    let (picture, location) = await self.load(self.sources[index])
                    try Task.checkCancellation()
                    self.locations[index] = self.includesLocation ? location : nil
                    switch picture {
                    case .jpeg(let data):
                        let name = "images/\(Self.id(index)).jpg"
                        try await Self.write(data, to: folder.appending(path: name))
                        try Task.checkCancellation()
                        self.images[index] = name
                    case .none: break
                    case .unavailable: self.unavailable.append(index)
                    }
                }
                if !self.unavailable.isEmpty, !acceptsMissing {
                    self.state = .missingPhotos(self.unavailable.count)
                    return
                }
                self.state = .preparing(total, of: total)
                let url = try await self.finish(in: folder)
                try Task.checkCancellation()
                self.state = .ready
                self.onReady(url)
            } catch is CancellationError {
                // `cancel` has tidied up.
            } catch {
                guard !Task.isCancelled else { return }
                self.removeFiles()
                self.state = .failed
            }
        }
    }

    private nonisolated static func id(_ index: Int) -> String { String(format: "%04d", index + 1) }

    /// A folder of its own in the temporary directory, holding exp-tags-YYYY-MM-DD/.
    private func workFolder() throws -> URL {
        if let folder { return contents(of: folder) }
        // UI tests: a full iPhone.
        if UserDefaults.standard.bool(forKey: "uitest.exportFails") { throw CocoaError(.fileWriteOutOfSpace) }
        let folder = FileManager.default.temporaryDirectory.appending(path: "tag-export-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: contents(of: folder).appending(path: "images"), withIntermediateDirectories: true)
        self.folder = folder
        return contents(of: folder)
    }

    private func contents(of folder: URL) -> URL { folder.appending(path: name) }

    @ObservationIgnored private let name = TagExportText.folderName(for: .now)

    private func finish(in folder: URL) async throws -> URL {
        let version = Bundle.main.shortVersion
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
        try await Self.writeJSON(app: .init(version: version, build: build, exportedAt: Date.now.formatted(.iso8601)),
                                 sources: sources, images: images, locations: locations, includesLocation: includesLocation,
                                 to: folder.appending(path: "photos.json"))
        try await Self.write(Data(TagExportText.readme(version: version, build: build, photos: sources.count).utf8),
                             to: folder.appending(path: "README.md"))
        return try await Self.zip(folder)
    }

    /// Off the main actor: with many photos, their words and labels are a lot to encode.
    @concurrent
    private nonisolated static func writeJSON(app: TagExportFile.App, sources: [TagExportSource], images: [Int: String],
                                              locations: [Int: TagExportFile.Location], includesLocation: Bool, to url: URL) async throws {
        let file = TagExportFile(
            app: app,
            prompt: ExtractionPrompt.instructions,
            categories: ExtractedExperience.categories,
            photos: sources.enumerated().map { index, source in
                source.photo(id: id(index), image: images[index], location: locations[index], includesLocation: includesLocation)
            }
        )
        try file.json().write(to: url)
    }

    @concurrent
    private nonisolated static func write(_ data: Data, to url: URL) async throws { try data.write(to: url) }

    /// The folder as a .zip beside it. iOS makes the archive itself when a folder is read "for uploading".
    @concurrent
    private nonisolated static func zip(_ folder: URL) async throws -> URL {
        let destination = folder.appendingPathExtension("zip")
        var coordinationError: NSError?
        var result: Result<Void, any Error> = .failure(CocoaError(.fileWriteUnknown))
        NSFileCoordinator().coordinate(readingItemAt: folder, options: .forUploading, error: &coordinationError) { archive in
            // The archive is deleted when this returns, so it's copied out here.
            result = Result { try FileManager.default.copyItem(at: archive, to: destination) }
        }
        if let coordinationError { throw coordinationError }
        try result.get()
        return destination
    }

    /// The picture as the extractor gets it (1280 px, JPEG 0.8). Drawn again, so it carries no EXIF or location.
    private static func loadFromLibrary(_ source: TagExportSource) async -> (Picture, TagExportFile.Location?) {
        guard source.info.kind != .shared, let asset = PhotoLibraryImages.asset(source.info.key) else {
            guard let data = source.savedCopy, let image = UIImage(data: data),
                  let jpeg = await ImageEncoding.encodeInBackground(image, maxDimension: 1280) else { return (.none, nil) }
            return (.jpeg(jpeg), nil)
        }
        let location = asset.location.map {
            TagExportFile.Location(latitude: $0.coordinate.latitude, longitude: $0.coordinate.longitude)
        }
        guard let image = await PhotoScanner.loadImage(for: asset).0,
              let jpeg = await ImageEncoding.encodeInBackground(image, maxDimension: 1280) else { return (.unavailable, location) }
        return (.jpeg(jpeg), location)
    }
}
#endif
