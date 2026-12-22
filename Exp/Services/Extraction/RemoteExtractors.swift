import Foundation

/// Model IDs for the user's own provider keys. Change here when a provider ships a newer model.
nonisolated enum ProviderModels {
    static let claude = "claude-opus-5-5"
    static let gemini = "gemini-3.6-flash"
    static let openAI = "gpt-6-luna"
}

/// Common plumbing: POST JSON, check the status, hand back the decoded body.
nonisolated enum ProviderHTTP {
    static let session: URLSession = {
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = 90
        // Offline, a request fails at once with notConnectedToInternet (`ScanFailure.offline`: stop, no try used).
        // With waitsForConnectivity it would wait for a connection for up to timeoutIntervalForResource (7 days
        // by default), so the scan or the "importing" card would hang instead.
        configuration.waitsForConnectivity = false
        return URLSession(configuration: configuration)
    }()

    static func post(_ url: URL, headers: [String: String], body: [String: Any]) async throws -> [String: Any] {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        for (field, value) in headers { request.setValue(value, forHTTPHeaderField: field) }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            throw ExtractionError.providerHTTP(status: status, body: String(data: data, encoding: .utf8) ?? "")
        }
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw ExtractionError.badResponse("Not a JSON object")
        }
        return object
    }

    static func decode(_ text: String) throws -> [ExtractedExperience] {
        #if DEBUG
        ModelOutputBox.current?.set(text)
        #endif
        return try JSONDecoder().decode(ExtractedExperienceList.self, from: Data(text.utf8)).experiences
    }
}

// MARK: - Claude (Anthropic Messages API)

nonisolated struct ClaudeExtractor: ExperienceExtractor {
    let apiKey: String

    func extract(from input: ExtractionInput) async throws -> [ExtractedExperience] {
        var content: [[String: Any]] = []
        if let jpeg = input.imageJPEG {
            content.append([
                "type": "image",
                "source": ["type": "base64", "media_type": "image/jpeg", "data": jpeg.base64EncodedString()]
            ])
        }
        content.append(["type": "text", "text": ExtractionPrompt.userPrompt(for: input)])

        let body: [String: Any] = [
            "model": ProviderModels.claude,
            "max_tokens": 4096,
            "system": ExtractionPrompt.instructions,
            "messages": [["role": "user", "content": content]],
            "output_config": [
                "effort": "low",
                "format": ["type": "json_schema", "schema": ExtractionPrompt.jsonSchema]
            ],
            // If a safety classifier declines, the API retries on a suitable fallback model in the same call.
            "fallbacks": "default"
        ]
        let response = try await ProviderHTTP.post(
            URL(string: "https://api.anthropic.com/v1/messages")!,
            headers: [
                "x-api-key": apiKey,
                "anthropic-version": "2026-10-21",
                "anthropic-beta": "server-side-fallback-2026-07-01"
            ],
            body: body
        )
        if let usage = response["usage"] as? [String: Any] {
            UsageSink.shared.report(.claude, TokenUsage(inputTokens: usage["input_tokens"] as? Int ?? 0,
                                                        outputTokens: usage["output_tokens"] as? Int ?? 0))
        }
        if response["stop_reason"] as? String == "refusal" { return [] }
        let blocks = response["content"] as? [[String: Any]] ?? []
        guard let text = blocks.first(where: { $0["type"] as? String == "text" })?["text"] as? String else {
            throw ExtractionError.badResponse("No text block")
        }
        return try ProviderHTTP.decode(text)
    }
}

// MARK: - Gemini (generateContent)

nonisolated struct GeminiExtractor: ExperienceExtractor {
    let apiKey: String

    func extract(from input: ExtractionInput) async throws -> [ExtractedExperience] {
        var parts: [[String: Any]] = []
        if let jpeg = input.imageJPEG {
            parts.append(["inline_data": ["mime_type": "image/jpeg", "data": jpeg.base64EncodedString()]])
        }
        parts.append(["text": ExtractionPrompt.userPrompt(for: input)])

        let body: [String: Any] = [
            "systemInstruction": ["parts": [["text": ExtractionPrompt.instructions]]],
            "contents": [["role": "user", "parts": parts]],
            "generationConfig": [
                "responseMimeType": "application/json",
                "responseJsonSchema": ExtractionPrompt.jsonSchema
            ]
        ]
        let url = URL(string: "https://generativelanguage.googleapis.com/v1beta/models/\(ProviderModels.gemini):generateContent")!
        let response = try await ProviderHTTP.post(url, headers: ["x-goog-api-key": apiKey], body: body)
        if let usage = response["usageMetadata"] as? [String: Any] {
            // Thinking tokens are billed as output.
            let output = (usage["candidatesTokenCount"] as? Int ?? 0) + (usage["thoughtsTokenCount"] as? Int ?? 0)
            UsageSink.shared.report(.gemini, TokenUsage(inputTokens: usage["promptTokenCount"] as? Int ?? 0, outputTokens: output))
        }
        let candidates = response["candidates"] as? [[String: Any]] ?? []
        let partsOut = (candidates.first?["content"] as? [String: Any])?["parts"] as? [[String: Any]] ?? []
        guard let text = partsOut.compactMap({ $0["text"] as? String }).first else {
            return [] // Blocked or empty candidate.
        }
        return try ProviderHTTP.decode(text)
    }
}

// MARK: - OpenAI (Responses API)

nonisolated struct OpenAIExtractor: ExperienceExtractor {
    let apiKey: String

    func extract(from input: ExtractionInput) async throws -> [ExtractedExperience] {
        var content: [[String: Any]] = [["type": "input_text", "text": ExtractionPrompt.userPrompt(for: input)]]
        if let jpeg = input.imageJPEG {
            content.append(["type": "input_image", "image_url": "data:image/jpeg;base64,\(jpeg.base64EncodedString())"])
        }
        let body: [String: Any] = [
            "model": ProviderModels.openAI,
            "instructions": ExtractionPrompt.instructions,
            "input": [["role": "user", "content": content]],
            "text": [
                "format": [
                    "type": "json_schema",
                    "name": "experiences",
                    "schema": ExtractionPrompt.jsonSchema,
                    "strict": true
                ]
            ]
        ]
        let response = try await ProviderHTTP.post(
            URL(string: "https://api.openai.com/v1/responses")!,
            headers: ["Authorization": "Bearer \(apiKey)"],
            body: body
        )
        if let usage = response["usage"] as? [String: Any] {
            UsageSink.shared.report(.openai, TokenUsage(inputTokens: usage["input_tokens"] as? Int ?? 0,
                                                        outputTokens: usage["output_tokens"] as? Int ?? 0))
        }
        let output = response["output"] as? [[String: Any]] ?? []
        let text = output
            .filter { $0["type"] as? String == "message" }
            .flatMap { $0["content"] as? [[String: Any]] ?? [] }
            .first { $0["type"] as? String == "output_text" }?["text"] as? String
        guard let text else { return [] } // Refusal or empty output.
        return try ProviderHTTP.decode(text)
    }
}
