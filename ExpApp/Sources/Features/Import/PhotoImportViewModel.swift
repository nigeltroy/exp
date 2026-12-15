import ExpCore
import Foundation
import Observation

/// Drives photo/screenshot import with an explicit Extraction Preview step (fixing blind background imports).
@Observable
@MainActor
final class PhotoImportViewModel {
    private let pipeline: PhotoIngestionPipeline
    private let coordinator: ExperienceIngestionCoordinator
    private let repository: ExperienceRepository

    var pendingPreviews: [Experience] = []
    var isProcessing: Bool = false
    var statusMessage: String?
    var errorMessage: String?

    init(
        pipeline: PhotoIngestionPipeline,
        coordinator: ExperienceIngestionCoordinator,
        repository: ExperienceRepository
    ) {
        self.pipeline = pipeline
        self.coordinator = coordinator
        self.repository = repository
    }

    func scanRecentLibrary(preferences: IngestionPreferences, userLocation: GeoCoordinate?) async {
        isProcessing = true
        errorMessage = nil
        statusMessage = "Scanning photos & running on-device Vision OCR…"
        defer { isProcessing = false }

        do {
            let signalsList = try await pipeline.ingestPendingSignals(preferences: preferences, limit: 10)
            if signalsList.isEmpty {
                statusMessage = "No new photos or screenshots found for your enabled sources."
                return
            }

            var previews: [Experience] = []
            for signals in signalsList {
                let preview = try await coordinator.buildExperiencePreview(
                    from: signals,
                    userLocation: userLocation
                )
                previews.append(preview)
            }
            pendingPreviews = previews
            statusMessage = "Review \(previews.count) extracted experience(s) before saving to your map."
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func processSelectedImageData(
        _ data: Data,
        assetID: String = UUID().uuidString,
        isScreenshotHint: Bool = false,
        userLocation: GeoCoordinate?
    ) async {
        isProcessing = true
        errorMessage = nil
        statusMessage = "Extracting EXIF location, OCR text, and experience details…"
        defer { isProcessing = false }

        do {
            let asset = PhotoAsset(
                id: assetID,
                imageData: data,
                capturedAt: Date(),
                isScreenshotHint: isScreenshotHint
            )
            let signals = try await pipeline.extractSignals(for: asset)
            let preview = try await coordinator.buildExperiencePreview(from: signals, userLocation: userLocation)
            pendingPreviews.insert(preview, at: 0)
            statusMessage = "Preview ready — edit details or tap Save to Map."
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    struct PreviewEdit: Sendable {
        var title: String
        var category: ExperienceCategory
        var neighborhood: String
        var hoursSummary: String
        var keywordsCSV: String
    }

    func updatePreview(id: UUID, edit: PreviewEdit) {
        guard let idx = pendingPreviews.firstIndex(where: { $0.id == id }) else { return }
        var draft = pendingPreviews[idx]
        draft.title = edit.title.trimmingCharacters(in: .whitespacesAndNewlines)
        draft.category = edit.category
        let trimmedNeighborhood = edit.neighborhood.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedNeighborhood.isEmpty, draft.location != nil {
            draft.location?.neighborhood = trimmedNeighborhood
        }
        let trimmedHours = edit.hoursSummary.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedHours.isEmpty {
            draft.openingHours = OpeningHours(
                weeklyIntervals: draft.openingHours?.weeklyIntervals ?? [],
                summaryText: trimmedHours
            )
        }
        let parsedKeywords = edit.keywordsCSV
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
            .filter { !$0.isEmpty }
        draft.keywords = parsedKeywords
        pendingPreviews[idx] = draft
    }

    func commitPreview(id: UUID) async -> Experience? {
        guard let idx = pendingPreviews.firstIndex(where: { $0.id == id }) else { return nil }
        let experience = pendingPreviews[idx]
        do {
            try await repository.upsert(experience)
            pendingPreviews.remove(at: idx)
            statusMessage = "Saved \"\(experience.title)\" to your experience map."
            return experience
        } catch {
            errorMessage = error.localizedDescription
            return nil
        }
    }

    func discardPreview(id: UUID) {
        pendingPreviews.removeAll { $0.id == id }
    }
}
