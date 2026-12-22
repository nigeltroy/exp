import Foundation
import FoundationModels
import ImageIO
import CoreGraphics

/// Guided-generation schema for Apple's on-device model.
@Generable(description: "One experience found in a photo, screenshot or shared post")
nonisolated struct GeneratedExperience {
    @Guide(description: "True only if the input shows one specific shop, brand, venue, restaurant, market or event someone might want to visit or try")
    var isExperience: Bool

    @Guide(description: "The proper name as written, or an empty string")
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
}

/// Default extractor: Apple Foundation Models on device, given the photo itself plus what Vision read from it
/// (iOS 27 multimodal prompting). Nothing leaves the iPhone.
nonisolated struct AppleExtractor: ExperienceExtractor {
    static var isAvailable: Bool {
        if case .available = SystemLanguageModel.default.availability { return true }
        return false
    }

    func extract(from input: ExtractionInput) async throws -> ExtractedExperience? {
        guard Self.isAvailable else { throw ExtractionError.modelUnavailable }

        let prompt = ExtractionPrompt.userPrompt(for: input)
        if let image = input.imageJPEG.flatMap(Self.cgImage(from:)) {
            do {
                return try await generate(prompt: prompt, image: image)
            } catch is LanguageModelSession.GenerationError {
                // The image can push the 4K on-device context over, or trip a guardrail. Try once more on
                // the text Vision read before giving up on this photo.
            }
        }
        do {
            return try await generate(prompt: prompt, image: nil)
        } catch is LanguageModelSession.GenerationError {
            // Guardrail hits, unsupported language or an over-long context: skip this photo.
            return nil
        }
    }

    /// A fresh session per photo keeps each request independent and the context small.
    private func generate(prompt: String, image: CGImage?) async throws -> ExtractedExperience {
        let session = LanguageModelSession(instructions: ExtractionPrompt.instructions)
        let options = GenerationOptions(samplingMode: .greedy)
        let generated: GeneratedExperience
        if let image {
            generated = try await session.respond(generating: GeneratedExperience.self, options: options) {
                prompt
                Attachment(image).label("photo")
            }.content
        } else {
            generated = try await session.respond(to: prompt, generating: GeneratedExperience.self, options: options).content
        }
        return ExtractedExperience(
            isExperience: generated.isExperience,
            name: generated.name,
            summary: generated.summary,
            category: generated.category,
            address: generated.address,
            openingHours: generated.openingHours,
            eventDate: generated.eventDate
        )
    }

    /// The 1280 px JPEG the pipeline already made. The framework scales it for the model.
    private static func cgImage(from jpeg: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(jpeg as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }
}
