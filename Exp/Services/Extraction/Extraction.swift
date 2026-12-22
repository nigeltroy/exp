import Foundation
import CoreGraphics
import ImageIO
import UIKit
import Vision

/// What an extractor is given: the picture (or shared text/link) plus what Vision read from it.
nonisolated struct ExtractionInput: Sendable {
    var imageJPEG: Data?
    var recognizedText: [String] = []
    var labels: [String] = []
    var sharedText: String?
    var url: URL?
    var capturedAt: Date?

    /// Plain-text description of the input, for models that can't see the image.
    var textualDescription: String {
        var lines: [String] = []
        if let capturedAt {
            lines.append("Taken: \(capturedAt.formatted(.iso8601.year().month().day()))")
        }
        if !labels.isEmpty { lines.append("Image contents: \(labels.joined(separator: ", "))") }
        if !recognizedText.isEmpty {
            lines.append("Text in the image:")
            lines.append(contentsOf: recognizedText.prefix(60).map { "- \($0)" })
        }
        if let sharedText, !sharedText.isEmpty { lines.append("Shared text: \(sharedText)") }
        if let url { lines.append("Shared link: \(url.absoluteString)") }
        return lines.joined(separator: "\n")
    }
}

/// The structured result every extractor returns. Empty strings mean "unknown".
nonisolated struct ExtractedExperience: Codable, Sendable, Equatable {
    var isExperience: Bool
    var name: String
    var summary: String
    var category: String
    var address: String
    var openingHours: String
    /// ISO 8601 ("2026-12-20" or "2026-12-20T18:00"), empty if not dated.
    var eventDate: String

    var resolvedCategory: ExperienceCategory {
        ExperienceCategory(stored: category)
    }

    /// Only for things that happen on a date (concerts, events, markets, exhibitions). A date on a
    /// restaurant or shop screenshot is the post's or the phone's, not the experience's.
    var parsedEventDate: Date? {
        guard resolvedCategory.isDated else { return nil }
        let value = eventDate.trimmingCharacters(in: .whitespaces)
        guard !value.isEmpty else { return nil }
        for format in ["yyyy-MM-dd'T'HH:mm:ssXXXXX", "yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd'T'HH:mm", "yyyy-MM-dd"] {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = .current
            formatter.dateFormat = format
            if let date = formatter.date(from: value) { return date }
        }
        return nil
    }

    /// A usable result has a name and is something the user could go and try.
    var isUsable: Bool {
        isExperience && !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    static let categories = ExperienceCategory.allCases.map(\.rawValue)

    /// Most experiences kept from one photo (a "10 best bakeries" screenshot gives the first five).
    static let maxPerPhoto = 5

    /// The usable finds, at most `maxPerPhoto`. A find is dropped only when an earlier one has the same name, date
    /// and address: "Jazz Night" on two dates is two experiences.
    static func usable(_ list: [ExtractedExperience]) -> [ExtractedExperience] {
        var kept: [ExtractedExperience] = []
        for item in list where item.isUsable {
            guard !kept.contains(where: { $0.isRepeat(of: item) }) else { continue }
            kept.append(item)
            if kept.count == maxPerPhoto { break }
        }
        return kept
    }

    /// The same find listed twice: same name, same date and same address (blank counts as the same only as blank).
    func isRepeat(of other: ExtractedExperience) -> Bool {
        func clean(_ text: String?) -> String { NameMatch.normalized(text ?? "") }
        return NameMatch.isSameName(name, other.name)
            && clean(eventDate) == clean(other.eventDate)
            && clean(address) == clean(other.address)
    }
}

/// What every provider returns: the experiences in one input, possibly none.
nonisolated struct ExtractedExperienceList: Codable, Sendable, Equatable {
    var experiences: [ExtractedExperience]
}

nonisolated protocol ExperienceExtractor: Sendable {
    /// Every experience the input shows, up to `ExtractedExperience.maxPerPhoto`. Empty when there's none, or
    /// when the input couldn't be read (a refusal, a guardrail).
    func extract(from input: ExtractionInput) async throws -> [ExtractedExperience]
}

nonisolated enum ExtractionError: Error {
    case modelUnavailable
    case missingKey
    case badResponse(String)
    /// The provider answered with an error status (429 rate limit, 5xx outage, 401 bad key…).
    case providerHTTP(status: Int, body: String)
    /// This month's spend reached the limit: no paid request is sent until this date or a higher limit.
    case limitReached(until: Date)
}

/// Shared prompt text so every provider is asked the same thing.
nonisolated enum ExtractionPrompt {
    static let instructions = """
    You read photos, screenshots and shared posts for exp., an app that collects things a person meant to try: \
    shops, brands, restaurants, cafés, markets, exhibitions, events and other places to visit.
    List each specific experience the input shows, up to \(ExtractedExperience.maxPerPhoto), most prominent first. \
    A storefront is usually one; a screenshot of a list ("10 best bakeries") or a poster for several events can show \
    more. Ordinary photos of people, pets, documents, receipts or scenery without a named place are not experiences: \
    return an empty list for those.
    For each, give its proper name, a 2 to 4 word summary of what it is or sells (for example \
    "Furniture store" or "T-shirt brand"), a category, and any address, opening hours or event date that is visible \
    for that one.
    Look at the photo itself as well as any text read from it: a storefront, sign, logo, menu or poster can name \
    the place even when little text was read.
    Use an empty string for anything you can't see. Never invent details.
    Category must be one of: \(ExtractedExperience.categories.joined(separator: ", ")). Pick the broad kind of place, \
    not the dish or product: a dessert spot is restaurant or cafe, a ring brand is jewelry.
    Event date is only for things that happen on a date (a concert, event, market or exhibition). Never use the date \
    a post was made, the time on a screenshot's status bar, or today's date.
    """

    static func userPrompt(for input: ExtractionInput) -> String {
        let context = input.textualDescription
        return context.isEmpty
            ? "Which experiences worth saving does this show? List them."
            : "Which experiences worth saving does this show? List them.\n\n\(context)"
    }

    /// JSON Schema shared by Claude, Gemini and OpenAI structured outputs: `{"experiences": [...]}`. The limit of
    /// five is in the instructions and applied in code (`ExtractedExperience.usable`), because not every
    /// provider's structured output accepts `maxItems`.
    static var jsonSchema: [String: Any] {
        let string: [String: Any] = ["type": "string"]
        let item: [String: Any] = [
            "type": "object",
            "properties": [
                "isExperience": ["type": "boolean"],
                "name": string,
                "summary": string,
                "category": ["type": "string", "enum": ExtractedExperience.categories],
                "address": string,
                "openingHours": string,
                "eventDate": string
            ],
            "required": ["isExperience", "name", "summary", "category", "address", "openingHours", "eventDate"],
            "additionalProperties": false
        ]
        return [
            "type": "object",
            "properties": ["experiences": ["type": "array", "items": item]],
            "required": ["experiences"],
            "additionalProperties": false
        ]
    }
}

/// On-device Vision pass: text recognition and scene labels. Runs off the main actor.
nonisolated enum VisionAnalyzer {
    struct Result: Sendable {
        var text: [String]
        var labels: [String]
        #if DEBUG
        /// Every label at 0.1 or above, for photo tagging.
        var allLabels: [SceneLabel] = []
        #endif
    }

    /// Labels above this go to the filter and the extractor.
    static let labelThreshold: Float = 0.35
    static let maxLabels = 8
    /// Photos with at least this many words pass the filter.
    static let minimumWords = 3

    @concurrent
    static func analyze(_ image: CGImage) async -> Result {
        var textRequest = RecognizeTextRequest()
        textRequest.recognitionLevel = .accurate
        textRequest.usesLanguageCorrection = true
        let text = (try? await textRequest.perform(on: image))?
            .compactMap { $0.topCandidates(1).first?.string } ?? []

        let observations = (try? await ClassifyImageRequest().perform(on: image)) ?? []
        let labels = observations
            .filter { $0.confidence > labelThreshold }
            .prefix(maxLabels)
            .map(\.identifier)

        #if DEBUG
        let all = observations.filter { $0.confidence >= 0.1 }.map { SceneLabel(name: $0.identifier, confidence: $0.confidence) }
        return Result(text: text, labels: Array(labels), allLabels: all)
        #else
        return Result(text: text, labels: Array(labels))
        #endif
    }

    #if DEBUG
    /// The labels the filter and the extractor get, out of all of them.
    static func usedLabels(_ all: [SceneLabel]) -> [String] {
        all.filter { $0.confidence > labelThreshold }.prefix(maxLabels).map(\.name)
    }
    #endif

    /// Cheap pre-filter so the language model only sees photos that might be an experience.
    static func isCandidate(_ result: Result) -> Bool {
        wordCount(result.text) >= minimumWords || !matchingLabels(result.labels).isEmpty
    }

    static func wordCount(_ text: [String]) -> Int {
        text.joined(separator: " ").split(whereSeparator: \.isWhitespace).count
    }

    /// The labels that look like somewhere to go.
    static func matchingLabels(_ labels: [String]) -> [String] {
        let hints = ["store", "shop", "storefront", "restaurant", "cafe", "bar", "market", "poster", "sign",
                     "menu", "museum", "gallery", "boutique", "bakery", "clothing", "furniture", "building", "food"]
        return labels.filter { label in hints.contains { label.localizedCaseInsensitiveContains($0) } }
    }
}

nonisolated enum ImageEncoding {
    @concurrent
    static func encodeInBackground(_ image: UIImage, maxDimension: CGFloat) async -> Data? {
        jpeg(from: image, maxDimension: maxDimension)
    }

    /// Downscales to fit `maxDimension` and encodes as JPEG.
    static func jpeg(from image: UIImage, maxDimension: CGFloat, quality: CGFloat = 0.8) -> Data? {
        let size = image.size
        let scale = min(1, maxDimension / max(size.width, size.height, 1))
        let target = CGSize(width: (size.width * scale).rounded(), height: (size.height * scale).rounded())
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        let resized = UIGraphicsImageRenderer(size: target, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: target))
        }
        return resized.jpegData(compressionQuality: quality)
    }
}
