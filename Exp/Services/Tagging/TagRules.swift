#if DEBUG
import Foundation

/// How a photo's stage, tags and "What exp. did" text are worked out. Apart from PhotoKit and SwiftData so they
/// can be tested.
nonisolated enum TagRules {
    // MARK: Stage

    /// A photo's stage from its scan record and its trace. Nil when it was read with nothing found and no trace
    /// says whether the filter skipped it (read before the mode was on): `PhotoTagging` works that out.
    static func stage(scanned: PhotoRecord?, trace: PhotoStage?, hasExperiences: Bool) -> PhotoStage? {
        if let scanned, !scanned.isFinished, scanned.failedAttempts >= ScanRetryPolicy.maxAttempts { return .failed }
        if hasExperiences || scanned?.foundExperience == true { return .found }
        // A failed try leaves a trace too, but the photo is still to be read.
        if let trace, trace != .failed { return trace }
        guard let scanned, scanned.isFinished else { return .notRead }
        return nil
    }

    /// The stage of a photo already read, from running the filter again.
    static func rebuiltStage(hasExperiences: Bool, passesFilter: Bool) -> PhotoStage {
        if hasExperiences { return .found }
        return passesFilter ? .nothingFound : .skipped
    }

    // MARK: Tags

    /// exp.'s own tags: the labels the extractor was given.
    static func expTags(_ labels: [SceneLabel]) -> [String] { VisionAnalyzer.usedLabels(labels) }

    /// Up to 6: Vision's weaker labels, then tags used recently, without ones the photo has.
    static func suggestions(labels: [SceneLabel], recent: [String], record: PhotoTagRecord) -> [String] {
        let exps = expTags(labels)
        var seen = Set((exps + record.added).map(PhotoTagRecord.cleanTag))
        var result: [String] = []
        for tag in labels.map(\.name) + recent {
            let clean = PhotoTagRecord.cleanTag(tag)
            guard !clean.isEmpty, seen.insert(clean).inserted else { continue }
            result.append(clean)
            if result.count == 6 { break }
        }
        return result
    }

    // MARK: What exp. did

    static func wordCount(_ words: [String]) -> Int { PhotoFilter.wordCount(words) }

    static func title(stage: PhotoStage, found: Int) -> String {
        switch stage {
        case .found: "Read, and \(found) found"
        case .nothingFound: "Read, nothing found"
        case .skipped: "Skipped by the filter"
        case .failed: "Couldn’t read it"
        case .notRead: "Not read yet"
        }
    }

    /// Read with nothing found before tagging was on, and the photo can't be loaded now: whether the filter skipped it
    /// isn't known.
    static let uncheckedTitle = "Couldn’t check it"
    static let uncheckedReason = "The photo couldn’t be loaded to check whether the filter skipped it."

    /// `failure` is the reason shown in Settings › Couldn’t read.
    static func reason(stage: PhotoStage, trace: PhotoTraceRecord?, failure: String?) -> String {
        switch stage {
        case .notRead: return "exp. hasn’t got to this photo."
        case .failed: return failure.map { $0 + "." } ?? "It failed 3 times."
        case .found, .nothingFound, .skipped: break
        }
        guard let trace else { return "" }
        let count = wordCount(trace.words)
        let words = "\(count) \(count == 1 ? "word" : "words")"

        // Its experiences are from an earlier read.
        if stage == .found, trace.stage == .skipped, trace.hasFace != nil { return "Found earlier. The filter would skip it now." }
        if stage == .skipped {
            let unseen = " The AI never saw it."
            guard let hasFace = trace.hasFace else { return "An earlier version of the filter skipped it." + unseen }
            if PhotoFilter.showsExp(trace.words, isScreenshot: trace.isScreenshot == true) { return "A screenshot of exp. itself." + unseen }
            if trace.isScreenshot == true { return "A screenshot with \(count == 0 ? "no words" : "only \(words)")." + unseen }
            if hasFace { return "There’s a face in it." + unseen }
            return (count == 0 ? "No words" : "Only \(words)")
                + ", and nothing that looks like a shop, venue or printed page." + unseen
        }
        var text: String
        if !trace.usesFilter {
            text = "Shared with exp., so it wasn’t filtered."
        } else if trace.hasFace == nil {
            text = "Passed an earlier version of the filter."
        } else {
            switch pass(trace) {
            case .screenshot: text = "Passed the filter as a screenshot with \(words)."
            case .labels(let labels):
                text = "Passed the filter on: \(labels.prefix(3).map(PhotoTagRecord.cleanTag).joined(separator: ", "))."
            case .words: text = "Passed the filter on \(words)."
            // Read before, by a filter that let it through or before one kept a trace.
            case nil where stage == .nothingFound: text = "Passed an earlier version of the filter."
            case nil: return "Found earlier. The filter would skip it now."
            }
        }
        if stage == .nothingFound { text += " The AI found no experience in it." }
        return text
    }

    /// The export's `filter`: "2 words, no matching label".
    static func filterReason(_ trace: PhotoTraceRecord) -> String {
        guard trace.usesFilter else { return "shared picture, not filtered" }
        guard let hasFace = trace.hasFace else { return "read by an earlier version of the filter" }
        let count = wordCount(trace.words)
        let matches = PhotoFilter.matchingLabels(trace.labels)
        return (trace.isScreenshot == true ? "screenshot, " : "")
            + (PhotoFilter.showsExp(trace.words, isScreenshot: trace.isScreenshot == true) ? "exp. itself, " : "")
            + "\(count) \(count == 1 ? "word" : "words"), "
            + (hasFace ? "a face, " : "")
            + (matches.isEmpty ? "no matching label" : "matching labels: " + matches.joined(separator: ", "))
    }

    /// 1 is the filter before it looked for faces. 3 is this one: a trace with a face check has all it needs, so the
    /// export gives today's answer even if 2, which let pictures of exp. itself through, judged the photo.
    static func filterVersion(_ trace: PhotoTraceRecord) -> Int { trace.hasFace == nil ? 1 : 3 }

    /// The answer of the filter in `filterVersion`. For version 1, whether the photo got past it.
    static func passedFilter(_ trace: PhotoTraceRecord) -> Bool {
        !trace.usesFilter || (trace.hasFace == nil ? trace.stage != .skipped : pass(trace) != nil)
    }

    /// What the filter says now.
    private static func pass(_ trace: PhotoTraceRecord) -> PhotoFilter.Pass? {
        PhotoFilter.pass(text: trace.words, labels: trace.labels, hasFace: trace.hasFace == true,
                         isScreenshot: trace.isScreenshot == true)
    }
}

/// Catches the model's reply as it came, for the trace. Set around one read; the extractors write to it.
nonisolated final class ModelOutputBox: @unchecked Sendable {
    @TaskLocal static var current: ModelOutputBox?

    private let lock = NSLock()
    private var stored: String?

    var text: String? { lock.withLock { stored } }
    func set(_ text: String) { lock.withLock { stored = text } }
}
#endif
