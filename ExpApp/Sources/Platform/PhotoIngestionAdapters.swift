import ExpCore
import Foundation
import Photos
import Vision

/// Real Apple Vision on-device OCR text recognizer.
struct VisionOCRRecognizer: OCRTextRecognizer {
    func recognizeText(in imageData: Data) async throws -> [String] {
        var recognizedLines: [String] = []
        var requestError: Error?

        let request = VNRecognizeTextRequest { request, error in
            if let error {
                requestError = error
                return
            }
            let observations = request.results as? [VNRecognizedTextObservation] ?? []
            recognizedLines = observations.compactMap { $0.topCandidates(1).first?.string }
        }
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true

        let handler = VNImageRequestHandler(data: imageData, options: [:])
        try handler.perform([request])
        if let requestError {
            throw requestError
        }
        return recognizedLines
    }
}

/// Real Apple Photos library adapter fetching recent camera photos and screenshots.
struct PhotosLibraryAssetSource: PhotoAssetSource {
    func fetchRecentAssets(limit: Int, since: Date?) async throws -> [PhotoAsset] {
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        let resolvedStatus: PHAuthorizationStatus
        if status == .notDetermined {
            resolvedStatus = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        } else {
            resolvedStatus = status
        }
        guard resolvedStatus == .authorized || resolvedStatus == .limited else {
            return []
        }

        let fetchOptions = PHFetchOptions()
        fetchOptions.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        fetchOptions.fetchLimit = limit
        if let since {
            fetchOptions.predicate = NSPredicate(format: "creationDate >= %@", since as NSDate)
        }

        let fetchResult = PHAsset.fetchAssets(with: .image, options: fetchOptions)
        var assets: [PhotoAsset] = []
        assets.reserveCapacity(fetchResult.count)

        var phAssets: [PHAsset] = []
        fetchResult.enumerateObjects { phAsset, _, _ in
            phAssets.append(phAsset)
        }

        for phAsset in phAssets {
            guard let data = await requestImageData(for: phAsset) else { continue }
            let coordinate = phAsset.location.map {
                GeoCoordinate(latitude: $0.coordinate.latitude, longitude: $0.coordinate.longitude)
            }
            let isScreenshot = phAsset.mediaSubtypes.contains(.photoScreenshot)
            assets.append(
                PhotoAsset(
                    id: phAsset.localIdentifier,
                    imageData: data,
                    capturedAt: phAsset.creationDate,
                    coordinate: coordinate,
                    isScreenshotHint: isScreenshot
                )
            )
        }
        return assets
    }

    private func requestImageData(for asset: PHAsset) async -> Data? {
        await withCheckedContinuation { continuation in
            let options = PHImageRequestOptions()
            options.deliveryMode = .fastFormat
            options.isNetworkAccessAllowed = true
            options.isSynchronous = false
            PHImageManager.default().requestImageDataAndOrientation(for: asset, options: options) { data, _, _, _ in
                continuation.resume(returning: data)
            }
        }
    }
}
