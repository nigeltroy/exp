import Foundation

/// Combines AI extraction and MapKit place enrichment to produce preview-ready `Experience` records.
public struct ExperienceIngestionCoordinator: Sendable {
    private let extractor: ExperienceExtractor
    private let placeEnricher: PlaceEnricher

    public init(extractor: ExperienceExtractor, placeEnricher: PlaceEnricher) {
        self.extractor = extractor
        self.placeEnricher = placeEnricher
    }

    public func buildExperiencePreview(
        from signals: ExtractedPhotoSignals,
        userLocation: GeoCoordinate? = nil,
        extractedAt: Date = Date()
    ) async throws -> Experience {
        let draft = try await extractor.extract(from: signals)
        let anchorCoordinate = signals.coordinate ?? userLocation
        let enrichment = try await placeEnricher.enrich(draft: draft, near: anchorCoordinate)
        let location = resolveLocation(draft: draft, signals: signals, enrichment: enrichment)
        let normalizedKeywords = collectKeywords(draft: draft, location: location)
        let openingHours = draft.openingHoursSummary.map { OpeningHours(weeklyIntervals: [], summaryText: $0) }
        let occurrences = draft.suggestedEventDate.map {
            [ScheduledOccurrence(title: draft.title, startsAt: $0, isConfirmedPlan: false)]
        } ?? []
        let resolvedKind = resolveKind(draftKind: draft.kind, location: location, occurrences: occurrences)

        return Experience(
            title: draft.title,
            brandOrVenueName: draft.brandOrVenueName ?? enrichment?.resolvedName,
            summary: draft.summary,
            category: draft.category,
            kind: resolvedKind,
            status: .saved,
            location: location,
            openingHours: openingHours,
            occurrences: occurrences,
            highlightedItems: draft.highlightedItems,
            keywords: normalizedKeywords,
            websiteURL: draft.websiteURL ?? enrichment?.websiteURL,
            provenance: SourceProvenance(
                sourceType: signals.sourceType,
                externalAssetID: signals.assetID,
                capturedAt: signals.capturedAt,
                extractedAt: extractedAt,
                rawOCRSnippet: signals.ocrText.isEmpty ? nil : String(signals.ocrText.prefix(240)),
                confidence: draft.confidence
            ),
            createdAt: extractedAt,
            updatedAt: extractedAt
        )
    }

    private func resolveLocation(
        draft: ExtractionDraft,
        signals: ExtractedPhotoSignals,
        enrichment: PlaceEnrichmentResult?
    ) -> ExperienceLocation? {
        if let enrichment {
            return ExperienceLocation(
                coordinate: enrichment.coordinate,
                address: enrichment.address ?? draft.address,
                neighborhood: enrichment.neighborhood ?? draft.neighborhood,
                city: enrichment.city,
                mapItemIdentifier: enrichment.mapItemIdentifier
            )
        }
        if let coordinate = signals.coordinate {
            return ExperienceLocation(
                coordinate: coordinate,
                address: draft.address,
                neighborhood: draft.neighborhood
            )
        }
        return nil
    }

    private func collectKeywords(draft: ExtractionDraft, location: ExperienceLocation?) -> [String] {
        var keywordPool = draft.keywords
        keywordPool.append(draft.category.rawValue)
        if let brand = draft.brandOrVenueName { keywordPool.append(brand) }
        if let neighborhood = location?.neighborhood { keywordPool.append(neighborhood) }
        for item in draft.highlightedItems {
            keywordPool.append(item.name)
        }
        return deduplicateKeywords(keywordPool)
    }

    private func resolveKind(
        draftKind: ExperienceKind,
        location: ExperienceLocation?,
        occurrences: [ScheduledOccurrence]
    ) -> ExperienceKind {
        if !occurrences.isEmpty { return .datedEvent }
        if location != nil && draftKind == .onlineItem { return .physicalPlace }
        return draftKind
    }

    private func deduplicateKeywords(_ raw: [String]) -> [String] {
        var seen: Set<String> = []
        var result: [String] = []
        for entry in raw {
            let clean = entry.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !clean.isEmpty, seen.insert(clean).inserted else { continue }
            result.append(clean)
        }
        return result
    }
}

/// Thread-safe in-memory secret store for tests and previews.
public final class InMemorySecretStore: SecretStore, @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String: String]

    public init(initial: [String: String] = [:]) {
        self.values = initial
    }

    public func secret(for key: String) -> String? {
        lock.lock()
        defer { lock.unlock() }
        return values[key]
    }

    public func setSecret(_ value: String?, for key: String) throws {
        lock.lock()
        defer { lock.unlock() }
        if let value {
            values[key] = value
        } else {
            values.removeValue(forKey: key)
        }
    }
}

/// Deterministic mock place enricher for tests and simulator previews.
public struct MockPlaceEnricher: PlaceEnricher {
    private let resultsByName: [String: PlaceEnrichmentResult]
    private let fallbackResult: PlaceEnrichmentResult?

    public init(
        resultsByName: [String: PlaceEnrichmentResult] = [:],
        fallbackResult: PlaceEnrichmentResult? = nil
    ) {
        self.resultsByName = resultsByName
        self.fallbackResult = fallbackResult
    }

    public func enrich(draft: ExtractionDraft, near coordinate: GeoCoordinate?) async throws -> PlaceEnrichmentResult? {
        let key = (draft.brandOrVenueName ?? draft.title).lowercased()
        if let match = resultsByName.first(where: { key.contains($0.key.lowercased()) })?.value {
            return match
        }
        if let fallbackResult {
            return fallbackResult
        }
        if let coordinate, draft.kind != .onlineItem {
            return PlaceEnrichmentResult(
                resolvedName: draft.brandOrVenueName ?? draft.title,
                neighborhood: draft.neighborhood,
                coordinate: coordinate
            )
        }
        return nil
    }
}
