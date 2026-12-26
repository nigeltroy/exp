import Foundation
import CoreLocation
import MapKit
import SwiftData
import UIKit

/// Turns one picture or shared item into saved `Experience`s:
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

    /// When the month's limit stops paid reading (UsageLedger.pausedUntil), else nil. Checked before every
    /// paid request: scans, shared items and Retry alike.
    var limitReachedUntil: (AIProvider) -> Date? = { _ in nil }
    /// Things the person removed or deleted, so reading the photo again doesn't add them back.
    var removedFinds: () -> RemovedFindList = { RemovedFindStore().list }

    #if DEBUG
    /// Photo tagging: what happened to each picture read, by its photo key. Does nothing while the mode is off.
    var onTrace: (String, PhotoTraceRecord) -> Void = { _, _ in }

    /// `extract`, also telling photo tagging what came of it.
    private func extract(_ input: ExtractionInput, tracing key: String?, _ trace: PhotoTraceRecord) async throws
        -> (items: [ExtractedExperience], provider: AIProvider) {
        guard let key else { return try await extract(input) }
        var trace = trace
        let output = ModelOutputBox()
        do {
            let result = try await ModelOutputBox.$current.withValue(output) { try await extract(input) }
            trace.stage = result.items.isEmpty ? .nothingFound : .found
            trace.found = result.items
            trace.provider = result.provider.rawValue
            trace.modelOutput = output.text
            onTrace(key, trace)
            return result
        } catch {
            trace.stage = .failed
            trace.provider = activeProvider.rawValue
            trace.modelOutput = output.text
            onTrace(key, trace)
            throw error
        }
    }
    #endif

    /// The provider a read would ask now.
    var activeProvider: AIProvider { Self.provider(of: activeExtractor) }

    /// What one input came to: each experience in it, new or already saved.
    struct Outcome {
        struct Find {
            var experience: Experience
            /// Already saved (see `DuplicateFinder`): `experience` is the saved one, with `filled` added to it.
            var isDuplicate = false
            var filled: [MergedField] = []
        }

        var finds: [Find] = []

        /// New experiences saved from this input.
        var newExperiences: [Experience] { finds.filter { !$0.isDuplicate }.map(\.experience) }
        /// At least one new experience was saved. False when the photo was skipped by the pre-filter, the model
        /// found nothing, or everything in it was already saved.
        var found: Bool { !newExperiences.isEmpty }
        /// The photo had experiences, new or already saved: "Photos with nothing found" mustn't read it again.
        var hadFinds = false
        /// The first find that was already saved, when nothing new was: for the "Already on your map" or "Already in To-do" card.
        var onlyMerge: Find? { found ? nil : finds.first(where: \.isDuplicate) }
    }

    /// Reads one image. `assetLocation` (from the photo's metadata) narrows the place search. Every experience
    /// the image shows (up to `ExtractedExperience.maxPerPhoto`) is saved on its own, all with the same source photo.
    func process(
        image: UIImage,
        source: ExperienceSource,
        assetID: String? = nil,
        sharedImageID: String? = nil,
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
        let isScreenshot = source == .screenshot
        #if DEBUG
        let photoKey = assetID ?? sharedImageID
        let trace = PhotoTraceRecord(stage: .skipped, usesFilter: !skipPrefilter, words: vision.text, labels: vision.allLabels,
                                     hasFace: vision.hasFace, isScreenshot: isScreenshot)
        if let photoKey, !skipPrefilter, !VisionAnalyzer.isCandidate(vision, isScreenshot: isScreenshot) { onTrace(photoKey, trace) }
        #endif
        guard skipPrefilter || VisionAnalyzer.isCandidate(vision, isScreenshot: isScreenshot) else { return Outcome() }

        let jpeg = await Self.encode(image, maxDimension: 1280)
        let input = ExtractionInput(
            imageJPEG: jpeg,
            recognizedText: vision.text,
            labels: vision.labels,
            sharedText: sharedText,
            url: url,
            capturedAt: capturedAt
        )
        #if DEBUG
        let (extracted, provider) = try await extract(input, tracing: photoKey, trace)
        #else
        let (extracted, provider) = try await extract(input)
        #endif
        guard !extracted.isEmpty else { return Outcome() }

        let thumbnail = await Self.encode(image, maxDimension: 360)
        let featurePrint = await ImageFingerprint.make(cgImage)
        var outcome = Outcome()
        outcome.hadFinds = true
        let removed = removedFinds()
        for item in extracted {
            // Removed or deleted by the person: reading the same photo again doesn't bring it back.
            if let photoID = assetID ?? sharedImageID, removed.contains(name: item.name, photoID: photoID) { continue }
            let place = await PlaceResolver.resolve(item, near: assetLocation ?? nearby, home: home)
            let experience = Experience(
                name: item.name,
                summary: item.summary.isEmpty ? item.resolvedCategory.rawValue.capitalized : item.summary,
                category: item.resolvedCategory,
                address: place?.address ?? item.address.nilIfEmpty,
                coordinate: place?.coordinate,
                openingHours: item.openingHours.nilIfEmpty,
                eventDate: item.parsedEventDate,
                source: source,
                sourceAssetID: assetID,
                sourceURL: url,
                thumbnail: thumbnail
            )
            experience.placeID = place?.identifier
            experience.kind = item.resolvedKind
            experience.featurePrint = featurePrint
            experience.sharedImageID = sharedImageID
            experience.foundBy = provider.rawValue
            outcome.finds.append(try save(experience, into: context))
        }
        return outcome
    }

    /// Text-only input (a shared link or caption with no image).
    func process(sharedText: String?, url: URL?, nearby: CLLocation?, into context: ModelContext) async throws -> Outcome {
        let input = ExtractionInput(sharedText: sharedText, url: url)
        var outcome = Outcome()
        let (items, provider) = try await extract(input)
        outcome.hadFinds = !items.isEmpty
        for item in items {
            let place = await PlaceResolver.resolve(item, near: nearby)
            let experience = Experience(
                name: item.name,
                summary: item.summary,
                category: item.resolvedCategory,
                address: place?.address ?? item.address.nilIfEmpty,
                coordinate: place?.coordinate,
                openingHours: item.openingHours.nilIfEmpty,
                eventDate: item.parsedEventDate,
                source: .shared,
                sourceURL: url
            )
            experience.placeID = place?.identifier
            experience.kind = item.resolvedKind
            experience.foundBy = provider.rawValue
            outcome.finds.append(try save(experience, into: context))
        }
        return outcome
    }

    /// Saves a new find, or, if it's one already saved, adds what the saved one was missing (and this photo)
    /// instead.
    private func save(_ experience: Experience, into context: ModelContext) throws -> Outcome.Find {
        let key = DuplicateKey(name: experience.name, category: experience.category, coordinate: experience.coordinate,
                               placeID: experience.placeID, eventDate: experience.eventDate, kind: experience.kind)
        if let existing = DuplicateFinder.existing(matching: key, featurePrint: experience.featurePrint, in: context) {
            let filled = DuplicateFinder.merge(experience, into: existing)
            try context.save()
            return Outcome.Find(experience: existing, isDuplicate: true, filled: filled)
        }
        context.insert(experience)
        try context.save()
        return Outcome.Find(experience: experience)
    }

    private func extract(_ input: ExtractionInput) async throws -> (items: [ExtractedExperience], provider: AIProvider) {
        let extractor = activeExtractor
        let provider = Self.provider(of: extractor)
        if provider.needsKey, let until = limitReachedUntil(provider) { throw ExtractionError.limitReached(until: until) }
        do {
            return (ExtractedExperience.usable(try await extractor.extract(from: input)), provider)
        } catch {
            // This request failed (not the connection, the key or the provider as a whole): read it on device.
            if Self.fallsBackToApple(after: error, from: provider, appleAvailable: AppleExtractor.isAvailable) {
                return (ExtractedExperience.usable(try await AppleExtractor().extract(from: input)), .apple)
            }
            throw error
        }
    }

    /// Only for an error about this one request (`.counted`, such as a reply that couldn't be read). Offline,
    /// cancelled, a rejected key, the limit, timeouts, 429 and 5xx stop and resume with the chosen provider
    /// instead: falling back would read (and finish) photos with Apple that the person asked Claude to read.
    nonisolated static func fallsBackToApple(after error: any Error, from provider: AIProvider, appleAvailable: Bool) -> Bool {
        guard provider != .apple, appleAvailable else { return false }
        return ScanFailure(error) == .counted
    }

    private static func provider(of extractor: any ExperienceExtractor) -> AIProvider {
        switch extractor {
        case is ClaudeExtractor: .claude
        case is GeminiExtractor: .gemini
        case is OpenAIExtractor: .openai
        default: .apple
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
    /// doesn't, so two events there stay apart. A film or show isn't a place, so it's never searched and can't be
    /// pinned to a café with its title. Goods named by what they are ("Handmade ceramics") are only placed by address.
    static func resolve(_ extracted: ExtractedExperience, near location: CLLocation?, home: CLLocation? = nil) async -> Place? {
        guard extracted.resolvedKind != .watch else { return nil }
        let name = extracted.resolvedKind == .goods ? "" : extracted.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let address = extracted.address.trimmingCharacters(in: .whitespacesAndNewlines)
        let query = [name, address].filter { !$0.isEmpty }.joined(separator: ", ")
        guard !query.isEmpty else { return nil }

        var anchors: [CLLocation] = []
        if let location { anchors.append(location) }
        if let home, location.map({ $0.distance(from: home) > 1_000 }) ?? true { anchors.append(home) }

        if !name.isEmpty {
            for anchor in anchors {
                if let place = await searchPlace(query, named: name, around: anchor) { return place }
            }
        }
        guard !address.isEmpty else { return nil }
        // "Massey Hall, 178 Victoria St, Toronto": the venue is the part before the first comma.
        let venue = Self.venueName(in: address)
        for anchor in anchors {
            if let place = await searchVenue(address, named: venue, around: anchor) { return place }
        }
        if !name.isEmpty, let place = await searchPlace(query, named: name, around: nil) { return place }
        if let place = await searchVenue(address, named: venue, around: nil) { return place }
        // The address alone: right street, though not a known place on the map.
        for anchor in anchors {
            if let place = await searchAddress(address, around: anchor) { return place }
        }
        return await searchAddress(address, around: nil)
    }

    /// Where a calendar event's address is: the venue it starts with, else the street address, near `anchor` first and then
    /// anywhere. At most 3 searches, as Apple limits how many an app makes a minute. Nil when nothing matches; throws when
    /// Apple Maps couldn't be asked.
    static func find(address: String, near anchor: CLLocation?) async throws -> CLLocationCoordinate2D? {
        let venue = venueName(in: address)
        let venues = try await results(address, types: .pointOfInterest, around: anchor)
        if let match = venues.first(where: { NameMatch.isSameName($0.name ?? "", venue) }) { return match.location.coordinate }
        if let anchor, let match = try await results(address, types: .address, around: anchor).first { return match.location.coordinate }
        return try await results(address, types: .address, around: nil).first?.location.coordinate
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
    private static func searchPlace(_ query: String, named name: String, around location: CLLocation?) async -> Place? {
        let items = await search(query, types: .pointOfInterest, around: location)
        guard let index = NameMatch.bestResult(items.map { $0.name ?? "" }, readName: name) else { return nil }
        let item = items[index]
        return Place(coordinate: item.location.coordinate,
                     address: item.address?.shortAddress ?? item.address?.fullAddress,
                     identifier: item.identifier?.rawValue)
    }

    private static func searchAddress(_ address: String, around location: CLLocation?) async -> Place? {
        guard let item = await search(address, types: .address, around: location).first else { return nil }
        return Place(coordinate: item.location.coordinate, address: item.address?.shortAddress ?? item.address?.fullAddress)
    }

    private static func search(_ query: String, types: MKLocalSearch.ResultType, around location: CLLocation?) async -> [MKMapItem] {
        (try? await results(query, types: types, around: location)) ?? []
    }

    /// Throws when the search itself failed (offline, too many searches); finding nothing is an empty list.
    private static func results(_ query: String, types: MKLocalSearch.ResultType, around location: CLLocation?) async throws -> [MKMapItem] {
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = query
        request.resultTypes = types
        if let location {
            request.region = MKCoordinateRegion(center: location.coordinate, latitudinalMeters: 8_000, longitudinalMeters: 8_000)
        } else {
            // The whole world, so MapKit doesn't lean towards where the phone is now.
            request.region = MKCoordinateRegion(.world)
        }
        let items: [MKMapItem]
        do {
            items = try await MKLocalSearch(request: request).start().mapItems
        } catch let error as MKError where error.code == .placemarkNotFound {
            return []
        }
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
