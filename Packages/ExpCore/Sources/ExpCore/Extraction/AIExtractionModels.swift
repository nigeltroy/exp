import Foundation

public enum AIProviderKind: String, Codable, CaseIterable, Hashable, Sendable {
    case gemini
    case openAI
    case heuristicOffline

    public var displayName: String {
        switch self {
        case .gemini: return "Google Gemini"
        case .openAI: return "OpenAI"
        case .heuristicOffline: return "On-Device Heuristic (Offline)"
        }
    }

    public var defaultModelName: String {
        switch self {
        case .gemini: return "gemini-2.5-flash"
        case .openAI: return "gpt-4o-mini"
        case .heuristicOffline: return "on-device"
        }
    }
}

public struct AIConfiguration: Codable, Hashable, Sendable {
    public var provider: AIProviderKind
    public var modelName: String
    public var timeoutSeconds: TimeInterval

    public init(
        provider: AIProviderKind = .gemini,
        modelName: String? = nil,
        timeoutSeconds: TimeInterval = 25
    ) {
        self.provider = provider
        self.modelName = modelName ?? provider.defaultModelName
        self.timeoutSeconds = timeoutSeconds
    }
}

public struct ExtractionDraft: Codable, Hashable, Sendable {
    public var title: String
    public var brandOrVenueName: String?
    public var summary: String
    public var category: ExperienceCategory
    public var kind: ExperienceKind
    public var neighborhood: String?
    public var address: String?
    public var openingHoursSummary: String?
    public var highlightedItems: [HighlightedItem]
    public var keywords: [String]
    public var websiteURL: URL?
    public var suggestedEventDate: Date?
    public var confidence: Double

    public init(
        title: String,
        brandOrVenueName: String? = nil,
        summary: String,
        category: ExperienceCategory,
        kind: ExperienceKind,
        neighborhood: String? = nil,
        address: String? = nil,
        openingHoursSummary: String? = nil,
        highlightedItems: [HighlightedItem] = [],
        keywords: [String] = [],
        websiteURL: URL? = nil,
        suggestedEventDate: Date? = nil,
        confidence: Double = 0.85
    ) {
        self.title = title
        self.brandOrVenueName = brandOrVenueName
        self.summary = summary
        self.category = category
        self.kind = kind
        self.neighborhood = neighborhood
        self.address = address
        self.openingHoursSummary = openingHoursSummary
        self.highlightedItems = highlightedItems
        self.keywords = keywords
        self.websiteURL = websiteURL
        self.suggestedEventDate = suggestedEventDate
        self.confidence = confidence
    }
}

public struct PlaceEnrichmentResult: Codable, Hashable, Sendable {
    public var resolvedName: String?
    public var address: String?
    public var neighborhood: String?
    public var city: String?
    public var coordinate: GeoCoordinate
    public var mapItemIdentifier: String?
    public var websiteURL: URL?

    public init(
        resolvedName: String? = nil,
        address: String? = nil,
        neighborhood: String? = nil,
        city: String? = nil,
        coordinate: GeoCoordinate,
        mapItemIdentifier: String? = nil,
        websiteURL: URL? = nil
    ) {
        self.resolvedName = resolvedName
        self.address = address
        self.neighborhood = neighborhood
        self.city = city
        self.coordinate = coordinate
        self.mapItemIdentifier = mapItemIdentifier
        self.websiteURL = websiteURL
    }
}

public enum AIExtractionError: Error, Equatable, Sendable {
    case invalidEndpoint
    case missingAPIKey
    case httpFailure(Int)
    case invalidJSONPayload
}

public protocol SecretStore: Sendable {
    func secret(for key: String) -> String?
    func setSecret(_ value: String?, for key: String) throws
}

public protocol HTTPTransport: Sendable {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

public protocol ExperienceExtractor: Sendable {
    func extract(from signals: ExtractedPhotoSignals) async throws -> ExtractionDraft
}

public protocol PlaceEnricher: Sendable {
    func enrich(draft: ExtractionDraft, near coordinate: GeoCoordinate?) async throws -> PlaceEnrichmentResult?
}

public struct URLSessionHTTPTransport: HTTPTransport {
    public init() {}

    public func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw AIExtractionError.httpFailure(-1)
        }
        return (data, httpResponse)
    }
}
