import Foundation
import FoundationModels
import ImageIO
import CoreGraphics

/// Guided-generation schema for Apple's on-device model.
@Generable(description: "One experience in a photo, screenshot or shared post")
nonisolated struct GeneratedExperience {
    @Guide(description: "True only if this is one specific shop, brand, venue, restaurant, market or event someone might want to visit or try, one film or show to watch, or goods on display at a shop or market")
    var isExperience: Bool

    @Guide(description: "The proper name or title as written. For goods on display with no shop or maker name in view, what they are, e.g. Handmade ceramics. Otherwise an empty string")
    var name: String

    @Guide(description: "What it is or sells in 2 to 4 words, e.g. Furniture store")
    var summary: String

    @Guide(.anyOf(["restaurant", "cafe", "bar", "shop", "clothing", "jewelry", "furniture", "beauty", "market", "concert", "event", "culture", "outdoors", "activity", "other"]))
    var category: String

    @Guide(description: "Street address if visible, otherwise an empty string")
    var address: String

    @Guide(description: "Opening hours if visible, e.g. Mon-Sat 10 AM-6 PM, otherwise an empty string")
    var openingHours: String

    @Guide(description: "Date of a concert, event, market or exhibition as yyyy-MM-dd or yyyy-MM-ddTHH:mm, otherwise an empty string. Never a post date or screenshot time.")
    var eventDate: String

    @Guide(description: "watch for a film, show or anime to watch, goods for goods with no shop or maker name in view, otherwise place", .anyOf(["place", "watch", "goods"]))
    var kind: String
}

/// Guided-generation schema for everything one input shows.
@Generable(description: "The experiences found in a photo, screenshot or shared post")
nonisolated struct GeneratedExperienceList {
    @Guide(description: "Each specific experience shown, most prominent first. Empty if there is none.", .maximumCount(5))
    var experiences: [GeneratedExperience]
}

/// Default extractor: Apple Foundation Models on device, given the photo itself plus what Vision read from it
/// (iOS 27 multimodal prompting). Nothing leaves the iPhone.
nonisolated struct AppleExtractor: ExperienceExtractor {
    static var isAvailable: Bool {
        if case .available = SystemLanguageModel.default.availability { return true }
        return false
    }

    func extract(from input: ExtractionInput) async throws -> [ExtractedExperience] {
        let found = try await read(input)
        // Free, but counted by provider on the Usage page.
        UsageSink.shared.report(.apple, TokenUsage(inputTokens: 0, outputTokens: 0))
        return found
    }

    private func read(_ input: ExtractionInput) async throws -> [ExtractedExperience] {
        guard Self.isAvailable else { throw ExtractionError.modelUnavailable }

        let prompt = ExtractionPrompt.userPrompt(for: input)
        if let image = input.imageJPEG.flatMap(Self.cgImage(from:)) {
            do {
                return try await generate(prompt: prompt, image: image)
            } catch {
                // The image can push the on-device context over, or trip a guardrail: try once more on the
                // text Vision read. Anything else (rate limit, timeout, assets) is handled as below.
                guard AppleFailure(error).action == .skipPhoto else { throw AppleFailure.mapped(error) }
            }
        }
        do {
            return try await generate(prompt: prompt, image: nil)
        } catch {
            // Context, guardrail, refusal or language: this photo can't be read on device, so it's read with
            // nothing found. Rate limits and timeouts are rethrown for the scan to handle.
            guard AppleFailure(error).action == .skipPhoto else { throw AppleFailure.mapped(error) }
            return []
        }
    }

    /// A fresh session per photo keeps each request independent and the context small.
    private func generate(prompt: String, image: CGImage?) async throws -> [ExtractedExperience] {
        let session = LanguageModelSession(instructions: ExtractionPrompt.instructions)
        let options = GenerationOptions(samplingMode: .greedy)
        let generated: GeneratedExperienceList
        if let image {
            generated = try await session.respond(generating: GeneratedExperienceList.self, options: options) {
                prompt
                Attachment(image).label("photo")
            }.content
        } else {
            generated = try await session.respond(to: prompt, generating: GeneratedExperienceList.self, options: options).content
        }
        let found = generated.experiences.map { item in
            ExtractedExperience(
                isExperience: item.isExperience,
                name: item.name,
                summary: item.summary,
                category: item.category,
                address: item.address,
                openingHours: item.openingHours,
                eventDate: item.eventDate,
                kind: item.kind
            )
        }
        #if DEBUG
        if let box = ModelOutputBox.current, let json = try? JSONEncoder().encode(ExtractedExperienceList(experiences: found)) {
            box.set(String(decoding: json, as: UTF8.self))
        }
        #endif
        return found
    }

    /// The 1280 px JPEG the pipeline already made. The framework scales it for the model.
    private static func cgImage(from jpeg: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(jpeg as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }
}

/// How the scan treats an error from Apple's on-device model (iOS 27 error types).
nonisolated enum AppleFailure: Equatable {
    /// Context too long, guardrail, refusal, language or unsupported content: this photo can't be read
    /// on device. With an image attached, retry on text; on text, give up on the photo.
    case unreadable
    /// Rate limited or timed out: try the photo again later.
    case transient
    /// The model's assets aren't on the device (yet): pause the scan until they are.
    case modelUnavailable
    /// Anything else.
    case other

    enum Action: Equatable {
        case skipPhoto
        case retryLater
        case pauseScan
    }

    init(_ error: any Error) {
        if case .assetsUnavailable = error as? SystemLanguageModel.Error {
            self = .modelUnavailable
            return
        }
        guard let error = error as? LanguageModelError else {
            self = .other
            return
        }
        switch error {
        case .contextSizeExceeded, .guardrailViolation, .refusal, .unsupportedLanguageOrLocale,
             .unsupportedCapability, .unsupportedTranscriptContent:
            self = .unreadable
        case .rateLimited, .timeout:
            self = .transient
        default:
            self = .other
        }
    }

    var action: Action {
        switch self {
        case .unreadable: .skipPhoto
        case .transient, .other: .retryLater
        case .modelUnavailable: .pauseScan
        }
    }

    /// The error to rethrow for anything that isn't skipped: missing assets become `modelUnavailable`, so the
    /// scan pauses and shared items stay queued; the rest are passed on and count as a failed try.
    static func mapped(_ error: any Error) -> any Error {
        AppleFailure(error).action == .pauseScan ? ExtractionError.modelUnavailable : error
    }
}

