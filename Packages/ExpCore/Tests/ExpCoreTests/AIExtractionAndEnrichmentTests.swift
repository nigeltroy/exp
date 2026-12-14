import Foundation
import XCTest
@testable import ExpCore

private struct MockHTTPTransport: HTTPTransport {
    let statusCode: Int
    let responseData: Data

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        guard let url = request.url ?? URL(string: "https://example.com"),
              let response = HTTPURLResponse(
                  url: url,
                  statusCode: statusCode,
                  httpVersion: nil,
                  headerFields: nil
              ) else {
            throw AIExtractionError.invalidEndpoint
        }
        return (responseData, response)
    }
}

final class AIExtractionAndEnrichmentTests: XCTestCase {
    private let referenceDate = Date(timeIntervalSince1970: 1_797_458_400)

    func testExample1ClosedFurnitureStorefrontPhotoExtractionAndEnrichment() async throws {
        let geminiInnerJSON = """
        ```json
        {
          "title": "Nordic Oak Furniture",
          "brandOrVenueName": "Nordic Oak Furniture",
          "summary": "Independent furniture showroom specializing in oak dining tables and lamps.",
          "category": "shopping",
          "kind": "physicalPlace",
          "openingHoursSummary": "Tue-Sun 10:00 AM - 7:00 PM",
          "keywords": ["furniture", "oak", "home decor", "lighting"],
          "confidence": 0.94
        }
        ```
        """
        let envelope: [String: Any] = [
            "candidates": [
                ["content": ["parts": [["text": geminiInnerJSON]]]],
            ],
        ]
        let responseData = try JSONSerialization.data(withJSONObject: envelope)

        let secrets = InMemorySecretStore(initial: [MultimodalLLMExtractor.geminiAPIKeyName: "test-key"])
        let extractor = MultimodalLLMExtractor(
            configuration: AIConfiguration(provider: .gemini),
            secretStore: secrets,
            transport: MockHTTPTransport(statusCode: 200, responseData: responseData)
        )
        let enricher = MockPlaceEnricher(resultsByName: [
            "nordic oak": PlaceEnrichmentResult(
                resolvedName: "Nordic Oak Furniture",
                address: "412 Maple Ave",
                neighborhood: "Area A",
                city: "Vancouver",
                coordinate: GeoCoordinate(latitude: 49.2827, longitude: -123.1207)
            ),
        ])
        let coordinator = ExperienceIngestionCoordinator(extractor: extractor, placeEnricher: enricher)

        let signals = ExtractedPhotoSignals(
            assetID: "mock-photo-furniture-001",
            sourceType: .cameraPhoto,
            capturedAt: referenceDate,
            coordinate: GeoCoordinate(latitude: 49.2827, longitude: -123.1207),
            ocrLines: ["NORDIC OAK FURNITURE", "TUE-SUN 10AM - 7PM"],
            imageData: Data("furniture-storefront".utf8),
            hasSocialAppMarkers: false
        )

        let experience = try await coordinator.buildExperiencePreview(from: signals, extractedAt: referenceDate)

        XCTAssertEqual(experience.title, "Nordic Oak Furniture")
        XCTAssertEqual(experience.category, .shopping)
        XCTAssertEqual(experience.kind, .physicalPlace)
        XCTAssertEqual(experience.location?.neighborhood, "Area A")
        XCTAssertEqual(experience.openingHours?.summaryText, "Tue-Sun 10:00 AM - 7:00 PM")
        XCTAssertTrue(experience.keywords.contains("furniture"))
        XCTAssertTrue(experience.keywords.contains("area a"))
        XCTAssertEqual(experience.provenance.sourceType, .cameraPhoto)
    }

    func testExample2OnlineClothingBrandScreenshotExtraction() async throws {
        let extractor = try makeOpenAIClothingBrandExtractor()
        let coordinator = ExperienceIngestionCoordinator(extractor: extractor, placeEnricher: MockPlaceEnricher())
        let signals = makeClothingScreenshotSignals()

        let onlineExp = try await coordinator.buildExperiencePreview(from: signals, extractedAt: referenceDate)
        XCTAssertEqual(onlineExp.kind, .onlineItem)
        XCTAssertEqual(onlineExp.brandOrVenueName, "Kuro Atelier")
        XCTAssertEqual(onlineExp.highlightedItems.first?.name, "Heavyweight Boxy T-Shirt")
        XCTAssertTrue(onlineExp.keywords.contains("clothing"))
        XCTAssertTrue(onlineExp.keywords.contains("tshirt"))
        XCTAssertNil(onlineExp.location)
    }

    func testExample2ClothingBrandResolvesNearbyPhysicalStore() async throws {
        let extractor = try makeOpenAIClothingBrandExtractor()
        let enricher = MockPlaceEnricher(resultsByName: [
            "kuro atelier": PlaceEnrichmentResult(
                resolvedName: "Kuro Atelier Flagship",
                address: "210 Water St",
                neighborhood: "Gastown",
                city: "Vancouver",
                coordinate: GeoCoordinate(latitude: 49.2844, longitude: -123.1089)
            ),
        ])
        let coordinator = ExperienceIngestionCoordinator(extractor: extractor, placeEnricher: enricher)
        let signals = makeClothingScreenshotSignals()

        let storeExp = try await coordinator.buildExperiencePreview(
            from: signals,
            userLocation: GeoCoordinate(latitude: 49.2827, longitude: -123.1207),
            extractedAt: referenceDate
        )
        XCTAssertEqual(storeExp.location?.neighborhood, "Gastown")
        XCTAssertEqual(storeExp.websiteURL?.absoluteString, "https://kuroatelier.example.com")
    }

    private func makeOpenAIClothingBrandExtractor() throws -> MultimodalLLMExtractor {
        let openAIInnerJSON = """
        {
          "title": "Kuro Atelier — Heavyweight Boxy T-Shirt",
          "brandOrVenueName": "Kuro Atelier",
          "summary": "Minimalist streetwear clothing brand highlighting 320gsm heavyweight tees.",
          "category": "fashion",
          "kind": "onlineItem",
          "highlightedItems": [
            {
              "name": "Heavyweight Boxy T-Shirt",
              "priceText": "$68",
              "detail": "Washed charcoal 320gsm cotton"
            }
          ],
          "keywords": ["clothing", "tshirt", "t-shirt", "kuro atelier", "streetwear"],
          "websiteURL": "https://kuroatelier.example.com",
          "confidence": 0.92
        }
        """
        let envelope: [String: Any] = ["choices": [["message": ["content": openAIInnerJSON]]]]
        let responseData = try JSONSerialization.data(withJSONObject: envelope)
        let secrets = InMemorySecretStore(initial: [MultimodalLLMExtractor.openAIAPIKeyName: "sk-test"])
        return MultimodalLLMExtractor(
            configuration: AIConfiguration(provider: .openAI),
            secretStore: secrets,
            transport: MockHTTPTransport(statusCode: 200, responseData: responseData)
        )
    }

    private func makeClothingScreenshotSignals() -> ExtractedPhotoSignals {
        ExtractedPhotoSignals(
            assetID: "mock-screenshot-ig-002",
            sourceType: .screenshot,
            capturedAt: referenceDate,
            coordinate: nil,
            ocrLines: ["@kuroatelier", "Sponsored", "Heavyweight Boxy T-Shirt — $68", "Shop Now"],
            imageData: Data("ig-clothing-ad".utf8),
            hasSocialAppMarkers: true
        )
    }

    func testHeuristicFallbackWorksWithoutAPIKey() async throws {
        let extractor = MultimodalLLMExtractor(
            configuration: AIConfiguration(provider: .gemini),
            secretStore: InMemorySecretStore(),
            transport: MockHTTPTransport(statusCode: 500, responseData: Data())
        )
        let signals = ExtractedPhotoSignals(
            assetID: "offline-001",
            sourceType: .screenshot,
            capturedAt: referenceDate,
            coordinate: nil,
            ocrLines: ["@kuroatelier", "Heavyweight Boxy T-Shirt — $68", "Shop Now · kuroatelier.example.com"],
            imageData: Data("img".utf8),
            hasSocialAppMarkers: true
        )

        let draft = try await extractor.extract(from: signals)
        XCTAssertEqual(draft.category, .fashion)
        XCTAssertEqual(draft.kind, .onlineItem)
        XCTAssertEqual(draft.highlightedItems.first?.priceText, "$68")
        XCTAssertEqual(draft.websiteURL?.absoluteString, "https://kuroatelier.example.com")
    }
}
