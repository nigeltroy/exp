import Foundation
import XCTest
@testable import ExpCore

#if canImport(CoreGraphics) && canImport(ImageIO) && canImport(UniformTypeIdentifiers)
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
#endif

final class PhotoIngestionPipelineTests: XCTestCase {
    private let referenceDate = Date(timeIntervalSince1970: 1_797_458_400)

    func testPrivacyTogglesGateCameraPhotosAndScreenshots() async throws {
        let repo = InMemoryExperienceRepository()
        let pipeline = PhotoIngestionPipeline(
            source: MockPhotoAssetSource(assets: MockPhotoAssetSource.canonicalExamples(referenceDate: referenceDate)),
            ocrRecognizer: MockOCRTextRecognizer.canonicalExamples(),
            repository: repo
        )

        // Both enabled -> ingests both camera photo & screenshot
        let bothSignals = try await pipeline.ingestPendingSignals(
            preferences: IngestionPreferences(isCameraPhotosEnabled: true, isScreenshotsEnabled: true)
        )
        XCTAssertEqual(bothSignals.count, 2)
        XCTAssertEqual(Set(bothSignals.map(\.sourceType)), [.cameraPhoto, .screenshot])

        // Only screenshots enabled -> skips camera photo
        let onlyScreenshots = try await pipeline.ingestPendingSignals(
            preferences: IngestionPreferences(isCameraPhotosEnabled: false, isScreenshotsEnabled: true)
        )
        XCTAssertEqual(onlyScreenshots.count, 1)
        XCTAssertEqual(onlyScreenshots.first?.sourceType, .screenshot)
        XCTAssertEqual(onlyScreenshots.first?.hasSocialAppMarkers, true)

        // Both disabled -> ingests nothing
        let none = try await pipeline.ingestPendingSignals(
            preferences: IngestionPreferences(isCameraPhotosEnabled: false, isScreenshotsEnabled: false)
        )
        XCTAssertTrue(none.isEmpty)
    }

    func testDeduplicationSkipsAlreadyStoredAssets() async throws {
        let existingFurniture = SampleExperienceFixtures.furnitureStorefront(referenceDate: referenceDate)
        let repo = InMemoryExperienceRepository(seed: [existingFurniture])
        let pipeline = PhotoIngestionPipeline(
            source: MockPhotoAssetSource(assets: MockPhotoAssetSource.canonicalExamples(referenceDate: referenceDate)),
            ocrRecognizer: MockOCRTextRecognizer.canonicalExamples(),
            repository: repo
        )

        let pending = try await pipeline.ingestPendingSignals(preferences: IngestionPreferences())
        XCTAssertEqual(pending.count, 1)
        XCTAssertEqual(pending.first?.assetID, "mock-screenshot-ig-002")
    }

    func testRealImageIOEXIFGPSExtraction() throws {
        #if canImport(CoreGraphics) && canImport(ImageIO) && canImport(UniformTypeIdentifiers)
        let jpegData = try XCTUnwrap(makeTestJPEGWithGPS(latitude: 49.2827, longitude: -123.1207))
        let extractor = ImageIOEXIFExtractor()
        let metadata = extractor.extractMetadata(from: jpegData)

        let coordinate = try XCTUnwrap(metadata.coordinate)
        XCTAssertEqual(coordinate.latitude, 49.2827, accuracy: 0.0005)
        XCTAssertEqual(coordinate.longitude, -123.1207, accuracy: 0.0005)
        XCTAssertEqual(metadata.pixelWidth, 4)
        XCTAssertEqual(metadata.pixelHeight, 4)
        #endif
    }

    #if canImport(CoreGraphics) && canImport(ImageIO) && canImport(UniformTypeIdentifiers)
    private func makeTestJPEGWithGPS(latitude: Double, longitude: Double) -> Data? {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(
            data: nil,
            width: 4,
            height: 4,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ), let cgImage = context.makeImage() else {
            return nil
        }

        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            data,
            UTType.jpeg.identifier as CFString,
            1,
            nil
        ) else {
            return nil
        }

        let gpsDict: [CFString: Any] = [
            kCGImagePropertyGPSLatitude: abs(latitude),
            kCGImagePropertyGPSLatitudeRef: latitude >= 0 ? "N" : "S",
            kCGImagePropertyGPSLongitude: abs(longitude),
            kCGImagePropertyGPSLongitudeRef: longitude >= 0 ? "E" : "W",
        ]
        let properties: [CFString: Any] = [
            kCGImagePropertyGPSDictionary: gpsDict,
            kCGImagePropertyExifDictionary: [
                kCGImagePropertyExifDateTimeOriginal: "2026:12:14 18:30:00",
            ],
        ]
        CGImageDestinationAddImage(destination, cgImage, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return data as Data
    }
    #endif
}
