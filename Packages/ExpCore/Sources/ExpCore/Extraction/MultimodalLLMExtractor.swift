import Foundation

public enum ExtractionPromptBuilder: Sendable {
    public static func buildPrompt(for signals: ExtractedPhotoSignals) -> String {
        var contextLines: [String] = [
            "You extract structured real-world or online life experiences from a user's photo or screenshot.",
            "Return ONLY valid JSON with keys:",
            "{title, brandOrVenueName, summary, category, kind, neighborhood, address, openingHoursSummary,",
            " highlightedItems: [{name, priceText, detail, productURL}], keywords: [string],",
            " websiteURL, suggestedEventDateISO8601, confidence}.",
            "Allowed category: shopping, fashion, foodAndDrink, event, culture, outdoors, meetup, online, other.",
            "Allowed kind: physicalPlace, datedEvent, onlineItem, plannedEvent.",
            "Source type: \(signals.sourceType.rawValue).",
        ]

        if let coordinate = signals.coordinate {
            contextLines.append("EXIF GPS: \(coordinate.latitude), \(coordinate.longitude).")
        }
        if let capturedAt = signals.capturedAt {
            contextLines.append("Captured at: \(ISO8601DateFormatter().string(from: capturedAt)).")
        }
        if !signals.ocrText.isEmpty {
            contextLines.append("On-device OCR text:\n\(signals.ocrText)")
        }
        return contextLines.joined(separator: "\n")
    }
}

public enum ExtractionResponseParser: Sendable {
    private struct RawHighlightedItem: Decodable {
        var name: String
        var priceText: String?
        var detail: String?
        var productURL: String?
    }

    private struct RawDraftPayload: Decodable {
        var title: String
        var brandOrVenueName: String?
        var summary: String
        var category: String?
        var kind: String?
        var neighborhood: String?
        var address: String?
        var openingHoursSummary: String?
        var highlightedItems: [RawHighlightedItem]?
        var keywords: [String]?
        var websiteURL: String?
        var suggestedEventDateISO8601: String?
        var confidence: Double?
    }

    public static func parseDraft(from rawText: String) throws -> ExtractionDraft {
        let cleaned = stripCodeFences(from: rawText)
        guard let data = cleaned.data(using: .utf8) else {
            throw AIExtractionError.invalidJSONPayload
        }

        let payload: RawDraftPayload
        do {
            payload = try JSONDecoder().decode(RawDraftPayload.self, from: data)
        } catch {
            throw AIExtractionError.invalidJSONPayload
        }

        let category = payload.category.flatMap { ExperienceCategory(rawValue: $0) } ?? .other
        let kind = payload.kind.flatMap { ExperienceKind(rawValue: $0) } ?? .physicalPlace
        let highlighted = (payload.highlightedItems ?? []).map { item in
            HighlightedItem(
                name: item.name,
                priceText: item.priceText,
                detail: item.detail,
                productURL: item.productURL.flatMap { URL(string: $0) }
            )
        }

        let suggestedDate = payload.suggestedEventDateISO8601.flatMap {
            ISO8601DateFormatter().date(from: $0)
        }

        return ExtractionDraft(
            title: payload.title,
            brandOrVenueName: payload.brandOrVenueName,
            summary: payload.summary,
            category: category,
            kind: kind,
            neighborhood: payload.neighborhood,
            address: payload.address,
            openingHoursSummary: payload.openingHoursSummary,
            highlightedItems: highlighted,
            keywords: payload.keywords ?? [],
            websiteURL: payload.websiteURL.flatMap { URL(string: $0) },
            suggestedEventDate: suggestedDate,
            confidence: payload.confidence ?? 0.85
        )
    }

    private static func stripCodeFences(from text: String) -> String {
        var trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("```") {
            let lines = trimmed.components(separatedBy: .newlines)
            let stripped = lines.dropFirst().dropLast().joined(separator: "\n")
            trimmed = stripped.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let start = trimmed.firstIndex(of: "{"), let end = trimmed.lastIndex(of: "}") {
            return String(trimmed[start...end])
        }
        return trimmed
    }
}

/// Offline zero-key heuristic extractor using on-device Vision OCR and EXIF signals.
public struct HeuristicFallbackExtractor: ExperienceExtractor {
    public init() {}

    public func extract(from signals: ExtractedPhotoSignals) async throws -> ExtractionDraft {
        let joinedLower = signals.ocrText.lowercased()
        let nonEmptyLines = signals.ocrLines
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        let brandHandle = nonEmptyLines
            .first(where: { $0.hasPrefix("@") })
            .map { String($0.dropFirst()) }

        let firstTitleLine = nonEmptyLines.first { line in
            let lower = line.lowercased()
            return !line.hasPrefix("@") && lower != "sponsored" && lower != "shop now"
        }

        let category = inferCategory(from: joinedLower)
        let isOnlineScreenshot = signals.sourceType == .screenshot && signals.coordinate == nil && signals.hasSocialAppMarkers
        let kind: ExperienceKind = isOnlineScreenshot ? .onlineItem : .physicalPlace

        let hoursLine = nonEmptyLines.first { line in
            let lower = line.lowercased()
            return lower.contains("am") || lower.contains("pm") || lower.contains("mon") || lower.contains("tue")
        }

        let websiteURL = extractURL(from: signals.ocrText)
        let highlightedItems = extractHighlightedItems(from: nonEmptyLines, category: category)

        let venueName = brandHandle ?? firstTitleLine ?? "Saved Experience"
        let title: String
        if let firstItem = highlightedItems.first, let brand = brandHandle {
            title = "\(brand) — \(firstItem.name)"
        } else {
            title = firstTitleLine ?? venueName
        }

        var keywords = [category.rawValue, category.displayName.lowercased(), venueName.lowercased()]
        if joinedLower.contains("furniture") { keywords.append("furniture") }
        if joinedLower.contains("t-shirt") || joinedLower.contains("tshirt") || joinedLower.contains("tee") {
            keywords.append(contentsOf: ["clothing", "tshirt", "t-shirt"])
        }
        if joinedLower.contains("coffee") || joinedLower.contains("cafe") {
            keywords.append(contentsOf: ["coffee", "cafe"])
        }

        let summary = nonEmptyLines.isEmpty
            ? "Saved from \(signals.sourceType.displayName.lowercased())."
            : nonEmptyLines.prefix(3).joined(separator: " · ")

        return ExtractionDraft(
            title: title,
            brandOrVenueName: venueName,
            summary: summary,
            category: category,
            kind: kind,
            openingHoursSummary: hoursLine,
            highlightedItems: highlightedItems,
            keywords: Array(Set(keywords)).sorted(),
            websiteURL: websiteURL,
            confidence: 0.65
        )
    }

    private func inferCategory(from text: String) -> ExperienceCategory {
        if text.contains("t-shirt") || text.contains("tshirt") || text.contains("clothing") || text.contains("apparel") {
            return .fashion
        }
        if text.contains("furniture") || text.contains("shop") || text.contains("store") || text.contains("boutique") {
            return .shopping
        }
        if text.contains("coffee") || text.contains("cafe") || text.contains("restaurant") || text.contains("bakery") {
            return .foodAndDrink
        }
        if text.contains("pop-up") || text.contains("concert") || text.contains("market") || text.contains("festival") {
            return .event
        }
        if text.contains("museum") || text.contains("gallery") || text.contains("exhibit") {
            return .culture
        }
        return .other
    }

    private func extractURL(from text: String) -> URL? {
        let tokens = text.split { $0.isWhitespace || $0 == "·" }
        for raw in tokens {
            let token = String(raw).trimmingCharacters(in: CharacterSet(charactersIn: ".,()[]"))
            if token.hasPrefix("http://") || token.hasPrefix("https://"), let url = URL(string: token) {
                return url
            }
            if token.contains(".com") || token.contains(".co") || token.contains(".shop"),
               let url = URL(string: "https://\(token)") {
                return url
            }
        }
        return nil
    }

    private func extractHighlightedItems(from lines: [String], category: ExperienceCategory) -> [HighlightedItem] {
        guard let priceLine = lines.first(where: { $0.contains("$") }) else {
            return []
        }
        let parts = priceLine.components(separatedBy: "—").map { $0.trimmingCharacters(in: .whitespaces) }
        let name = parts.first ?? (category == .fashion ? "Featured Apparel" : "Featured Item")
        let price = parts.count > 1 ? parts[1] : nil
        return [HighlightedItem(name: name, priceText: price)]
    }
}

/// Configurable multimodal LLM extractor supporting Google Gemini and OpenAI vision APIs with offline fallback.
public struct MultimodalLLMExtractor: ExperienceExtractor {
    public static let geminiAPIKeyName = "exp.ai.gemini.apiKey"
    public static let openAIAPIKeyName = "exp.ai.openai.apiKey"

    private let configuration: AIConfiguration
    private let secretStore: SecretStore
    private let transport: HTTPTransport
    private let fallback: ExperienceExtractor

    public init(
        configuration: AIConfiguration,
        secretStore: SecretStore,
        transport: HTTPTransport = URLSessionHTTPTransport(),
        fallback: ExperienceExtractor = HeuristicFallbackExtractor()
    ) {
        self.configuration = configuration
        self.secretStore = secretStore
        self.transport = transport
        self.fallback = fallback
    }

    public func extract(from signals: ExtractedPhotoSignals) async throws -> ExtractionDraft {
        switch configuration.provider {
        case .heuristicOffline:
            return try await fallback.extract(from: signals)
        case .gemini:
            guard let apiKey = secretStore.secret(for: Self.geminiAPIKeyName), !apiKey.isEmpty else {
                return try await fallback.extract(from: signals)
            }
            return try await extractWithGemini(signals: signals, apiKey: apiKey)
        case .openAI:
            guard let apiKey = secretStore.secret(for: Self.openAIAPIKeyName), !apiKey.isEmpty else {
                return try await fallback.extract(from: signals)
            }
            return try await extractWithOpenAI(signals: signals, apiKey: apiKey)
        }
    }

    private func extractWithGemini(signals: ExtractedPhotoSignals, apiKey: String) async throws -> ExtractionDraft {
        let urlString = "https://generativelanguage.googleapis.com/v1beta/models/\(configuration.modelName):generateContent"
        guard let url = URL(string: urlString) else {
            throw AIExtractionError.invalidEndpoint
        }

        let prompt = ExtractionPromptBuilder.buildPrompt(for: signals)
        let base64Image = signals.imageData.base64EncodedString()
        let body: [String: Any] = [
            "contents": [
                [
                    "parts": [
                        ["text": prompt],
                        ["inline_data": ["mime_type": "image/jpeg", "data": base64Image]],
                    ],
                ],
            ],
            "generationConfig": [
                "responseMimeType": "application/json",
            ],
        ]

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = configuration.timeoutSeconds
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await transport.send(request)
        guard (200..<300).contains(response.statusCode) else {
            throw AIExtractionError.httpFailure(response.statusCode)
        }

        let decoded = try JSONDecoder().decode(GeminiEnvelope.self, from: data)
        guard let text = decoded.candidates.first?.content.parts.first?.text else {
            throw AIExtractionError.invalidJSONPayload
        }
        return try ExtractionResponseParser.parseDraft(from: text)
    }

    private func extractWithOpenAI(signals: ExtractedPhotoSignals, apiKey: String) async throws -> ExtractionDraft {
        guard let url = URL(string: "https://api.openai.com/v1/chat/completions") else {
            throw AIExtractionError.invalidEndpoint
        }

        let prompt = ExtractionPromptBuilder.buildPrompt(for: signals)
        let base64Image = signals.imageData.base64EncodedString()
        let body: [String: Any] = [
            "model": configuration.modelName,
            "response_format": ["type": "json_object"],
            "messages": [
                [
                    "role": "user",
                    "content": [
                        ["type": "text", "text": prompt],
                        ["type": "image_url", "image_url": ["url": "data:image/jpeg;base64,\(base64Image)"]],
                    ],
                ],
            ],
        ]

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = configuration.timeoutSeconds
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await transport.send(request)
        guard (200..<300).contains(response.statusCode) else {
            throw AIExtractionError.httpFailure(response.statusCode)
        }

        let decoded = try JSONDecoder().decode(OpenAIEnvelope.self, from: data)
        guard let text = decoded.choices.first?.message.content else {
            throw AIExtractionError.invalidJSONPayload
        }
        return try ExtractionResponseParser.parseDraft(from: text)
    }
}

private struct GeminiEnvelope: Decodable {
    struct Candidate: Decodable {
        struct Content: Decodable {
            struct Part: Decodable {
                var text: String?
            }
            var parts: [Part]
        }
        var content: Content
    }
    var candidates: [Candidate]
}

private struct OpenAIEnvelope: Decodable {
    struct Choice: Decodable {
        struct Message: Decodable {
            var content: String?
        }
        var message: Message
    }
    var choices: [Choice]
}
