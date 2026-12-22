import Foundation
import CoreLocation
import MapKit
import SwiftData
import UIKit

/// Turns one picture or shared item into a saved `Experience`:
/// Vision pre-pass, then the chosen extractor, then a MapKit lookup for the location.
@MainActor
final class ExperiencePipeline {
    private let preferences: Preferences
    private let keychain: KeychainStore

    init(preferences: Preferences, keychain: KeychainStore = .shared) {
        self.preferences = preferences
        self.keychain = keychain
    }

    /// The provider picked in Settings, or Apple if that provider no longer has a key.
    var activeExtractor: any ExperienceExtractor {
        switch preferences.aiProvider {
        case .apple: return AppleExtractor()
        case .claude: return keychain.key(for: .claude).map { ClaudeExtractor(apiKey: $0) } ?? AppleExtractor()
        case .gemini: return keychain.key(for: .gemini).map { GeminiExtractor(apiKey: $0) } ?? AppleExtractor()
        case .openai: return keychain.key(for: .openai).map { OpenAIExtractor(apiKey: $0) } ?? AppleExtractor()
        }
    }

    struct Outcome {
        var experience: Experience?
        /// True when the find was already saved (see `DuplicateFinder`): `experience` is the saved one, with
        /// anything it was missing filled in from this find.
        var isDuplicate = false
        /// A new experience was saved. False when the photo was skipped by the pre-filter, the model said it
        /// isn't an experience, or it was one already saved.
        var found: Bool { experience != nil && !isDuplicate }
    }

    /// Reads one image. `assetLocation` (from the photo's metadata) narrows the place search.
    func process(
        image: UIImage,
        source: ExperienceSource,
        assetID: String? = nil,
        capturedAt: Date? = nil,
        assetLocation: CLLocation? = nil,
        sharedText: String? = nil,
        url: URL? = nil,
        nearby: CLLocation?,
        home: CLLocation? = nil,
        skipPrefilter: Bool = false,
        into context: ModelContext
    ) async throws -> Outcome {
        guard let cgImage = image.cgImage else { return Outcome() }
        let vision = await VisionAnalyzer.analyze(cgImage)
        guard skipPrefilter || VisionAnalyzer.isCandidate(vision) else { return Outcome() }

        let jpeg = await Self.encode(image, maxDimension: 1280)
        let input = ExtractionInput(
            imageJPEG: jpeg,
            recognizedText: vision.text,
            labels: vision.labels,
            sharedText: sharedText,
            url: url,
            capturedAt: capturedAt
        )
        guard let extracted = try await extract(input), extracted.isUsable else { return Outcome() }

        let thumbnail = await Self.encode(image, maxDimension: 360)
        let featurePrint = await ImageFingerprint.make(cgImage)
        let place = await PlaceResolver.resolve(extracted, near: assetLocation ?? nearby, home: home)
        let experience = Experience(
            name: extracted.name,
            summary: extracted.summary.isEmpty ? extracted.resolvedCategory.rawValue.capitalized : extracted.summary,
            category: extracted.resolvedCategory,
            address: place?.address ?? extracted.address.nilIfEmpty,
            coordinate: place?.coordinate,
            openingHours: extracted.openingHours.nilIfEmpty,
            eventDate: extracted.parsedEventDate,
            source: source,
            sourceAssetID: assetID,
            sourceURL: url,
            thumbnail: thumbnail
        )
        experience.placeID = place?.identifier
        experience.featurePrint = featurePrint
        return try save(experience, into: context)
    }

    /// Text-only input (a shared link or caption with no image).
    func process(sharedText: String?, url: URL?, nearby: CLLocation?, into context: ModelContext) async throws -> Outcome {
        let input = ExtractionInput(sharedText: sharedText, url: url)
        guard let extracted = try await extract(input), extracted.isUsable else { return Outcome() }
        let place = await PlaceResolver.resolve(extracted, near: nearby)
        let experience = Experience(
            name: extracted.name,
            summary: extracted.summary,
            category: extracted.resolvedCategory,
            address: place?.address ?? extracted.address.nilIfEmpty,
            coordinate: place?.coordinate,
            openingHours: extracted.openingHours.nilIfEmpty,
            eventDate: extracted.parsedEventDate,
            source: .shared,
            sourceURL: url
        )
        experience.placeID = place?.identifier
        return try save(experience, into: context)
    }

    /// Saves a new find, or, if it's one already saved, fills in what the saved one was missing instead.
    private func save(_ experience: Experience, into context: ModelContext) throws -> Outcome {
        let key = DuplicateKey(name: experience.name, category: experience.category, coordinate: experience.coordinate,
                               placeID: experience.placeID, eventDate: experience.eventDate)
        if let existing = DuplicateFinder.existing(matching: key, featurePrint: experience.featurePrint, in: context) {
            DuplicateFinder.merge(experience, into: existing)
            try context.save()
            return Outcome(experience: existing, isDuplicate: true)
        }
        context.insert(experience)
        try context.save()
        return Outcome(experience: experience)
    }

    private func extract(_ input: ExtractionInput) async throws -> ExtractedExperience? {
        let extractor = activeExtractor
        do {
            return try await extractor.extract(from: input)
        } catch {
            // A provider failed (network, quota, bad key): fall back to reading on device.
            if !(extractor is AppleExtractor), AppleExtractor.isAvailable {
                return try await AppleExtractor().extract(from: input)
            }
            throw error
        }
    }

    private static func encode(_ image: UIImage, maxDimension: CGFloat) async -> Data? {
        await ImageEncoding.encodeInBackground(image, maxDimension: maxDimension)
    }
}

/// Finds coordinates for an extracted experience with MapKit search.
nonisolated enum PlaceResolver {
    struct Place: Sendable {
        var coordinate: CLLocationCoordinate2D
        var address: String?
        /// MapKit's place identifier, for points of interest (not for a bare address).
        var identifier: String?
    }

    /// In order: the place by its name around `location` (the photo's, one borrowed from photos taken around
    /// then, or the phone's for something shared now), then around `home` (Settings › Home location),
    /// rejecting matches more than 50 km away. Then, when an address was read: the venue by that address text
    /// (a concert's "Massey Hall"), the place by name anywhere, the venue anywhere, and finally the street
    /// address itself. A bare name like "Joe's Pizza" could be anywhere, so it's never searched worldwide.
    /// A point of interest only counts if its name carries every word that was read, or is the same name
    /// (`NameMatch.resultMatches`), so a shop MapKit doesn't know isn't pinned to a similar shop nearby.
    /// Only a place found by the experience's own name keeps MapKit's identifier; a venue found by address
    /// doesn't, so two events there stay apart.
    static func resolve(_ extracted: ExtractedExperience, near location: CLLocation?, home: CLLocation? = nil) async -> Place? {
        let name = extracted.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let address = extracted.address.trimmingCharacters(in: .whitespacesAndNewlines)
        let query = [name, address].filter { !$0.isEmpty }.joined(separator: ", ")
        guard !query.isEmpty else { return nil }

        var anchors: [CLLocation] = []
        if let location { anchors.append(location) }
        if let home, location.map({ $0.distance(from: home) > 1_000 }) ?? true { anchors.append(home) }

        if !name.isEmpty {
            for anchor in anchors {
                if let place = await searchPlace(query, named: name, around: anchor, keepsIdentifier: true) { return place }
            }
        }
        guard !address.isEmpty else { return nil }
        // "Massey Hall, 178 Victoria St, Toronto": the venue is the part before the first comma.
        let venue = Self.venueName(in: address)
        for anchor in anchors {
            if let place = await searchVenue(address, named: venue, around: anchor) { return place }
        }
        if !name.isEmpty, let place = await searchPlace(query, named: name, around: nil, keepsIdentifier: true) { return place }
        if let place = await searchVenue(address, named: venue, around: nil) { return place }
        // The address alone: right street, though not a known place on the map.
        for anchor in anchors {
            if let place = await searchAddress(address, around: anchor) { return place }
        }
        return await searchAddress(address, around: nil)
    }

    /// The venue in an address as read: the part before the first comma.
    static func venueName(in address: String) -> String {
        address.split(separator: ",", maxSplits: 1).first.map { $0.trimmingCharacters(in: .whitespaces) } ?? address
    }

    /// A venue named at the start of the address. Only the same name counts: the part before the comma is
    /// often a city or a street ("Toronto, ON", "Queen St W, Toronto"), which must not take "Toronto Zoo" or a
    /// shop on Queen St W. The address search after this finds those. The venue's identifier isn't kept, so
    /// two events there stay apart.
    private static func searchVenue(_ query: String, named venue: String, around location: CLLocation?) async -> Place? {
        let items = await search(query, types: .pointOfInterest, around: location)
        guard let item = items.first(where: { NameMatch.isSameName($0.name ?? "", venue) }) else { return nil }
        return Place(coordinate: item.location.coordinate, address: item.address?.shortAddress ?? item.address?.fullAddress)
    }

    /// The point of interest that is `name` (`NameMatch.bestResult`).
    private static func searchPlace(_ query: String, named name: String, around location: CLLocation?, keepsIdentifier: Bool) async -> Place? {
        let items = await search(query, types: .pointOfInterest, around: location)
        guard let index = NameMatch.bestResult(items.map { $0.name ?? "" }, readName: name) else { return nil }
        let item = items[index]
        return Place(coordinate: item.location.coordinate,
                     address: item.address?.shortAddress ?? item.address?.fullAddress,
                     identifier: keepsIdentifier ? item.identifier?.rawValue : nil)
    }

    private static func searchAddress(_ address: String, around location: CLLocation?) async -> Place? {
        guard let item = await search(address, types: .address, around: location).first else { return nil }
        return Place(coordinate: item.location.coordinate, address: item.address?.shortAddress ?? item.address?.fullAddress)
    }

    private static func search(_ query: String, types: MKLocalSearch.ResultType, around location: CLLocation?) async -> [MKMapItem] {
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = query
        request.resultTypes = types
        if let location {
            request.region = MKCoordinateRegion(center: location.coordinate, latitudinalMeters: 8_000, longitudinalMeters: 8_000)
        } else {
            // The whole world, so MapKit doesn't lean towards where the phone is now.
            request.region = MKCoordinateRegion(.world)
        }
        let items = (try? await MKLocalSearch(request: request).start().mapItems) ?? []
        guard let location else { return items }
        // Too far from where the photo was taken to be the same place.
        return items.filter { $0.location.distance(from: location) <= 50_000 }
    }
}

extension String {
    nonisolated var nilIfEmpty: String? {
        let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
