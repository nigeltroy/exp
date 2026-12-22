#if DEBUG
import Foundation
import SwiftData

// Photo tagging (developer builds only): what Nigel says about a photo (`PhotoTag`) and what exp. did with it
// (`PhotoTrace`). Both go into the export that's used to improve the filter and the prompt. Neither changes how
// exp. scans.

/// "Should exp. read this photo?"
nonisolated enum TagVerdict: String, Codable, Sendable {
    case keep, filterOut
}

nonisolated enum PhotoKind: String, Codable, Sendable {
    case photo, screenshot, shared

    /// "Photo, Mar 14"
    var title: String {
        switch self {
        case .photo: "Photo"
        case .screenshot: "Screenshot"
        case .shared: "Shared photo"
        }
    }
}

/// How far a photo got.
nonisolated enum PhotoStage: String, Codable, Sendable {
    case found, nothingFound, skipped, failed, notRead
}

/// A changed category, or "Not an experience" (`now` nil). `was` is what exp. said.
nonisolated struct CategoryCorrection: Codable, Equatable, Sendable {
    var experienceID: UUID
    var name: String
    var was: ExperienceCategory
    var now: ExperienceCategory?
}

nonisolated struct MissedExperience: Codable, Equatable, Identifiable, Sendable {
    var id = UUID()
    var name: String
    var category: ExperienceCategory?
}

/// Everything the person said about one photo, as a value. `PhotoTag` stores it.
nonisolated struct PhotoTagRecord: Codable, Equatable, Sendable {
    static let maxTagLength = 40
    static let maxNotesLength = 1_000

    var verdict: TagVerdict?
    /// Newest first, as the panel shows them.
    var added: [String] = []
    /// Vision's identifiers for the labels that were taken off ("wood_processed").
    var removed: [String] = []
    var corrections: [CategoryCorrection] = []
    var missed: [MissedExperience] = []
    var notes = ""

    var isEmpty: Bool {
        verdict == nil && added.isEmpty && removed.isEmpty && corrections.isEmpty && missed.isEmpty
            && notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    // MARK: Tags

    /// Lowercase, single-spaced, at most 40 characters. Vision's "wood_processed" compares as "wood processed".
    static func cleanTag(_ text: String) -> String {
        let words = text.lowercased().replacingOccurrences(of: "_", with: " ").split(whereSeparator: \.isWhitespace)
        return String(words.joined(separator: " ").prefix(maxTagLength)).trimmingCharacters(in: .whitespaces)
    }

    /// Adds a tag unless the photo has it. Typing one of exp.'s that was taken off puts it back.
    mutating func addTag(_ text: String, expTags: [String]) {
        let tag = Self.cleanTag(text)
        guard !tag.isEmpty else { return }
        if let exps = expTags.first(where: { Self.cleanTag($0) == tag }) {
            removed.removeAll { $0 == exps }
            return
        }
        guard !added.contains(tag) else { return }
        added.insert(tag, at: 0)
    }

    /// One of exp.'s tags: takes it off, or puts it back.
    mutating func toggleExpTag(_ tag: String) {
        if removed.contains(tag) { removed.removeAll { $0 == tag } } else { removed.append(tag) }
    }

    // MARK: Categories

    func correction(for experienceID: UUID) -> CategoryCorrection? {
        corrections.first { $0.experienceID == experienceID }
    }

    /// Corrects an experience's category; nil is "Not an experience". Picking what exp. said removes the
    /// correction. Returns the category the saved experience should have now.
    mutating func correct(_ experienceID: UUID, name: String, current: ExperienceCategory,
                          to category: ExperienceCategory?) -> ExperienceCategory {
        let was = correction(for: experienceID)?.was ?? current
        if category == was {
            corrections.removeAll { $0.experienceID == experienceID }
            return was
        }
        let correction = CategoryCorrection(experienceID: experienceID, name: name, was: was, now: category)
        if let index = corrections.firstIndex(where: { $0.experienceID == experienceID }) {
            corrections[index] = correction
        } else {
            corrections.append(correction)
        }
        // "Not an experience" is only for the export: the saved one stays, as exp. had it.
        return category ?? was
    }
}

/// `PhotoTagRecord` in SwiftData, one row per photo with something tagged.
@Model
final class PhotoTag {
    /// `PHAsset.localIdentifier`, or `Experience.sharedImageID` for a shared picture. Never exported.
    @Attribute(.unique) var photoKey: String
    /// `PhotoTagRecord` as JSON.
    var recordData: Data
    var updatedAt: Date
    /// When it was last in a finished export. Edited later than this: "not shared yet".
    var sharedAt: Date?
    var takenAt: Date?
    var kindRaw: String

    init(photoKey: String, record: PhotoTagRecord, updatedAt: Date, takenAt: Date?, kind: PhotoKind) {
        self.photoKey = photoKey
        self.recordData = (try? JSONEncoder().encode(record)) ?? Data()
        self.updatedAt = updatedAt
        self.takenAt = takenAt
        self.kindRaw = kind.rawValue
    }

    var record: PhotoTagRecord {
        get { (try? JSONDecoder().decode(PhotoTagRecord.self, from: recordData)) ?? PhotoTagRecord() }
        set { recordData = (try? JSONEncoder().encode(newValue)) ?? recordData }
    }
}

/// One of Vision's scene labels.
nonisolated struct SceneLabel: Codable, Equatable, Sendable {
    var name: String
    var confidence: Float
}

/// What exp. did with one photo, as a value. `PhotoTrace` stores it.
nonisolated struct PhotoTraceRecord: Codable, Equatable, Sendable {
    var stage: PhotoStage
    /// Shared pictures aren't filtered.
    var usesFilter = true
    var words: [String] = []
    /// Every label at 0.1 or above, most confident first.
    var labels: [SceneLabel] = []
    /// `AIProvider.rawValue`; nil when the AI never saw it, or for photos read before the mode was on.
    var provider: String?
    /// The model's reply as it came.
    var modelOutput: String?
    var found: [ExtractedExperience] = []
}

/// `PhotoTraceRecord` in SwiftData, written while photo tagging is on.
@Model
final class PhotoTrace {
    @Attribute(.unique) var photoKey: String
    var stageRaw: String
    /// `PhotoTraceRecord` as JSON.
    var recordData: Data
    var date: Date

    init(photoKey: String, record: PhotoTraceRecord, date: Date = .now) {
        self.photoKey = photoKey
        self.stageRaw = record.stage.rawValue
        self.recordData = (try? JSONEncoder().encode(record)) ?? Data()
        self.date = date
    }

    var record: PhotoTraceRecord? {
        try? JSONDecoder().decode(PhotoTraceRecord.self, from: recordData)
    }

    func replace(with record: PhotoTraceRecord, date: Date = .now) {
        stageRaw = record.stage.rawValue
        recordData = (try? JSONEncoder().encode(record)) ?? Data()
        self.date = date
    }
}
#endif
