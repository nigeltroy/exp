import Foundation
#if canImport(ImageIO)
import ImageIO
#endif

public struct PhotoAsset: Hashable, Identifiable, Sendable {
    public var id: String
    public var imageData: Data
    public var capturedAt: Date?
    public var coordinate: GeoCoordinate?
    public var isScreenshotHint: Bool
    public var filename: String?

    public init(
        id: String,
        imageData: Data,
        capturedAt: Date? = nil,
        coordinate: GeoCoordinate? = nil,
        isScreenshotHint: Bool = false,
        filename: String? = nil
    ) {
        self.id = id
        self.imageData = imageData
        self.capturedAt = capturedAt
        self.coordinate = coordinate
        self.isScreenshotHint = isScreenshotHint
        self.filename = filename
    }
}

public struct PhotoEXIFMetadata: Hashable, Sendable {
    public var coordinate: GeoCoordinate?
    public var capturedAt: Date?
    public var pixelWidth: Int?
    public var pixelHeight: Int?

    public init(
        coordinate: GeoCoordinate? = nil,
        capturedAt: Date? = nil,
        pixelWidth: Int? = nil,
        pixelHeight: Int? = nil
    ) {
        self.coordinate = coordinate
        self.capturedAt = capturedAt
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
    }
}

public struct ExtractedPhotoSignals: Hashable, Sendable {
    public var assetID: String
    public var sourceType: IngestionSourceType
    public var capturedAt: Date?
    public var coordinate: GeoCoordinate?
    public var ocrLines: [String]
    public var imageData: Data
    public var hasSocialAppMarkers: Bool

    public var ocrText: String {
        ocrLines.joined(separator: "\n")
    }

    public init(
        assetID: String,
        sourceType: IngestionSourceType,
        capturedAt: Date?,
        coordinate: GeoCoordinate?,
        ocrLines: [String],
        imageData: Data,
        hasSocialAppMarkers: Bool
    ) {
        self.assetID = assetID
        self.sourceType = sourceType
        self.capturedAt = capturedAt
        self.coordinate = coordinate
        self.ocrLines = ocrLines
        self.imageData = imageData
        self.hasSocialAppMarkers = hasSocialAppMarkers
    }
}

public protocol PhotoAssetSource: Sendable {
    func fetchRecentAssets(limit: Int, since: Date?) async throws -> [PhotoAsset]
}

public protocol PhotoEXIFExtractor: Sendable {
    func extractMetadata(from imageData: Data) -> PhotoEXIFMetadata
}

public protocol OCRTextRecognizer: Sendable {
    func recognizeText(in imageData: Data) async throws -> [String]
}

/// Real Apple ImageIO EXIF GPS & capture timestamp extractor.
public struct ImageIOEXIFExtractor: PhotoEXIFExtractor {
    public init() {}

    public func extractMetadata(from imageData: Data) -> PhotoEXIFMetadata {
        #if canImport(ImageIO)
        guard
            let source = CGImageSourceCreateWithData(imageData as CFData, nil),
            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        else {
            return PhotoEXIFMetadata()
        }

        let width = properties[kCGImagePropertyPixelWidth] as? Int
        let height = properties[kCGImagePropertyPixelHeight] as? Int
        let coordinate = parseGPSCoordinate(from: properties)
        let capturedAt = parseCaptureDate(from: properties)

        return PhotoEXIFMetadata(
            coordinate: coordinate,
            capturedAt: capturedAt,
            pixelWidth: width,
            pixelHeight: height
        )
        #else
        return PhotoEXIFMetadata()
        #endif
    }

    #if canImport(ImageIO)
    private func parseGPSCoordinate(from properties: [CFString: Any]) -> GeoCoordinate? {
        guard let gps = properties[kCGImagePropertyGPSDictionary] as? [CFString: Any] else {
            return nil
        }
        guard
            let rawLat = gps[kCGImagePropertyGPSLatitude] as? Double,
            let rawLon = gps[kCGImagePropertyGPSLongitude] as? Double
        else {
            return nil
        }
        let latRef = (gps[kCGImagePropertyGPSLatitudeRef] as? String)?.uppercased() ?? "N"
        let lonRef = (gps[kCGImagePropertyGPSLongitudeRef] as? String)?.uppercased() ?? "E"
        let latitude = latRef == "S" ? -abs(rawLat) : abs(rawLat)
        let longitude = lonRef == "W" ? -abs(rawLon) : abs(rawLon)
        return GeoCoordinate(latitude: latitude, longitude: longitude)
    }

    private func parseCaptureDate(from properties: [CFString: Any]) -> Date? {
        guard
            let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any],
            let rawDate = exif[kCGImagePropertyExifDateTimeOriginal] as? String
        else {
            return nil
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy:MM:dd HH:mm:ss"
        return formatter.date(from: rawDate)
    }
    #endif
}

/// Orchestrates privacy-gated photo ingestion, EXIF extraction, OCR, and deduplication.
public struct PhotoIngestionPipeline: Sendable {
    private let source: PhotoAssetSource
    private let exifExtractor: PhotoEXIFExtractor
    private let ocrRecognizer: OCRTextRecognizer
    private let repository: ExperienceRepository

    public init(
        source: PhotoAssetSource,
        exifExtractor: PhotoEXIFExtractor = ImageIOEXIFExtractor(),
        ocrRecognizer: OCRTextRecognizer,
        repository: ExperienceRepository
    ) {
        self.source = source
        self.exifExtractor = exifExtractor
        self.ocrRecognizer = ocrRecognizer
        self.repository = repository
    }

    public func ingestPendingSignals(
        preferences: IngestionPreferences,
        limit: Int = 25,
        since: Date? = nil
    ) async throws -> [ExtractedPhotoSignals] {
        guard preferences.isCameraPhotosEnabled || preferences.isScreenshotsEnabled else {
            return []
        }

        let assets = try await source.fetchRecentAssets(limit: limit, since: since)
        var results: [ExtractedPhotoSignals] = []

        for asset in assets {
            let alreadyProcessed = try await repository.containsExternalAssetID(asset.id)
            if alreadyProcessed {
                continue
            }

            let exif = exifExtractor.extractMetadata(from: asset.imageData)
            let coordinate = asset.coordinate ?? exif.coordinate
            let capturedAt = asset.capturedAt ?? exif.capturedAt
            let ocrLines = try await ocrRecognizer.recognizeText(in: asset.imageData)
            let socialMarkers = Self.containsSocialMarkers(ocrLines)
            let sourceType = classifySourceType(asset: asset, coordinate: coordinate, hasSocialMarkers: socialMarkers)

            guard preferences.isAllowed(sourceType) else {
                continue
            }

            results.append(
                ExtractedPhotoSignals(
                    assetID: asset.id,
                    sourceType: sourceType,
                    capturedAt: capturedAt,
                    coordinate: coordinate,
                    ocrLines: ocrLines,
                    imageData: asset.imageData,
                    hasSocialAppMarkers: socialMarkers
                )
            )
        }
        return results
    }

    public func extractSignals(for asset: PhotoAsset) async throws -> ExtractedPhotoSignals {
        let exif = exifExtractor.extractMetadata(from: asset.imageData)
        let coordinate = asset.coordinate ?? exif.coordinate
        let capturedAt = asset.capturedAt ?? exif.capturedAt
        let ocrLines = try await ocrRecognizer.recognizeText(in: asset.imageData)
        let socialMarkers = Self.containsSocialMarkers(ocrLines)
        let sourceType = classifySourceType(asset: asset, coordinate: coordinate, hasSocialMarkers: socialMarkers)
        return ExtractedPhotoSignals(
            assetID: asset.id,
            sourceType: sourceType,
            capturedAt: capturedAt,
            coordinate: coordinate,
            ocrLines: ocrLines,
            imageData: asset.imageData,
            hasSocialAppMarkers: socialMarkers
        )
    }

    private func classifySourceType(
        asset: PhotoAsset,
        coordinate: GeoCoordinate?,
        hasSocialMarkers: Bool
    ) -> IngestionSourceType {
        if asset.isScreenshotHint {
            return .screenshot
        }
        if let filename = asset.filename?.lowercased(), filename.contains("screenshot") {
            return .screenshot
        }
        if coordinate == nil && hasSocialMarkers {
            return .screenshot
        }
        return .cameraPhoto
    }

    public static func containsSocialMarkers(_ lines: [String]) -> Bool {
        let joined = lines.joined(separator: " ").lowercased()
        let cues = ["sponsored", "shop now", "liked by", "follow", "instagram", "view shop", "link in bio"]
        if cues.contains(where: { joined.contains($0) }) {
            return true
        }
        return lines.contains { line in
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.hasPrefix("@") && trimmed.count > 2
        }
    }
}

/// Deterministic mock photo source for unit tests and simulator previews.
public struct MockPhotoAssetSource: PhotoAssetSource {
    public var assets: [PhotoAsset]

    public init(assets: [PhotoAsset]) {
        self.assets = assets
    }

    public func fetchRecentAssets(limit: Int, since: Date?) async throws -> [PhotoAsset] {
        let filtered = assets.filter { asset in
            guard let since, let capturedAt = asset.capturedAt else { return true }
            return capturedAt >= since
        }
        return Array(filtered.prefix(limit))
    }

    public static func canonicalExamples(referenceDate: Date = Date()) -> [PhotoAsset] {
        [
            PhotoAsset(
                id: "mock-photo-furniture-001",
                imageData: Data("furniture-storefront".utf8),
                capturedAt: referenceDate.addingTimeInterval(-3_600),
                coordinate: GeoCoordinate(latitude: 49.2827, longitude: -123.1207),
                isScreenshotHint: false,
                filename: "IMG_4821.HEIC"
            ),
            PhotoAsset(
                id: "mock-screenshot-ig-002",
                imageData: Data("ig-clothing-ad".utf8),
                capturedAt: referenceDate.addingTimeInterval(-1_800),
                coordinate: nil,
                isScreenshotHint: true,
                filename: "Screenshot_2026-12-14.PNG"
            ),
        ]
    }
}

/// Deterministic mock OCR recognizer keyed by image data or returning static lines.
public struct MockOCRTextRecognizer: OCRTextRecognizer {
    private let linesByPayload: [Data: [String]]
    private let fallbackLines: [String]

    public init(linesByPayload: [Data: [String]] = [:], fallbackLines: [String] = []) {
        self.linesByPayload = linesByPayload
        self.fallbackLines = fallbackLines
    }

    public func recognizeText(in imageData: Data) async throws -> [String] {
        linesByPayload[imageData] ?? fallbackLines
    }

    public static func canonicalExamples() -> MockOCRTextRecognizer {
        MockOCRTextRecognizer(
            linesByPayload: [
                Data("furniture-storefront".utf8): [
                    "NORDIC OAK FURNITURE",
                    "SOLID OAK TABLES & LIGHTING",
                    "TUE-SUN 10AM - 7PM",
                    "CLOSED MONDAYS",
                ],
                Data("ig-clothing-ad".utf8): [
                    "@kuroatelier",
                    "Sponsored",
                    "Heavyweight Boxy T-Shirt — $68",
                    "320gsm Japanese Cotton",
                    "Shop Now · kuroatelier.example.com",
                ],
            ]
        )
    }
}
