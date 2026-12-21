import Foundation
import FoundationModels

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

/// Default extractor: Vision text + labels, then Apple Foundation Models on device. Nothing leaves the iPhone.
nonisolated struct AppleExtractor: ExperienceExtractor {
    static var isAvailable: Bool {
        if case .available = SystemLanguageModel.default.availability { return true }
        return false
    }

    func extract(from input: ExtractionInput) async throws -> ExtractedExperience? {
        guard Self.isAvailable else { throw ExtractionError.modelUnavailable }

        // A fresh session per photo keeps each request independent and the context small.
        let session = LanguageModelSession(instructions: ExtractionPrompt.instructions)
        do {
            let response = try await session.respond(
                to: ExtractionPrompt.userPrompt(for: input),
                generating: GeneratedExperience.self
            )
            let generated = response.content
            return ExtractedExperience(
                isExperience: generated.isExperience,
                name: generated.name,
                summary: generated.summary,
                category: generated.category,
                address: generated.address,
                openingHours: generated.openingHours,
                eventDate: generated.eventDate
            )
        } catch let error as LanguageModelSession.GenerationError {
            // Guardrail hits, unsupported language or an over-long context: skip this photo.
            _ = error
            return nil
        }
    }
}
