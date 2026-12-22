import CoreGraphics
import CoreLocation
import Foundation
import SwiftData
import Vision

/// Compares place names the way a person would. Case, accents, punctuation, "&"/"and" and business filler
/// ("Co.", "Inc.") never count. Two names match when their distinctive words match: the words left after
/// dropping descriptors such as "Café", "Furniture", "Market" or "Gallery of". So "Hay" and "HAY Furniture"
/// match, while "Pizza" and "Pizza Nova", "Art Gallery of Ontario" and "Art Gallery of Hamilton", or
/// "Summer Night Market" and "Summer Light Market" don't. A long word may differ by a letter (a misread sign).
nonisolated enum NameMatch {
    /// Dropped before anything is compared.
    private static let fillerWords: Set<String> = ["the", "and", "co", "company", "inc", "ltd", "llc", "official"]

    /// Words that say what kind of place it is rather than which one. Only distinctive words identify a place.
    static let descriptorWords: Set<String> = [
        "a", "an", "of", "at", "on", "in", "by", "for", "de", "la", "le",
        "store", "stores", "shop", "shoppe", "boutique", "studio", "atelier", "gallery", "museum", "art", "arts",
        "cafe", "coffee", "roasters", "tea", "bakery", "patisserie", "bar", "pub", "restaurant", "kitchen", "bistro",
        "eatery", "diner", "grill", "pizza", "pizzeria", "market", "markets", "furniture", "design", "home",
        "clothing", "apparel", "jewelry", "jewellery", "beauty", "salon", "spa", "hall", "brand", "collective"
    ]

    /// Lowercased, accent-free words with punctuation and filler removed. Falls back to the filler words when
    /// that leaves nothing ("The Co." stays "the co").
    static func words(_ name: String) -> [String] {
        let folded = name
            .folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .replacingOccurrences(of: "&", with: " and ")
            .replacingOccurrences(of: "'", with: "")
            .replacingOccurrences(of: "’", with: "")
        let all = folded.components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
        let kept = all.filter { !fillerWords.contains($0) }
        return kept.isEmpty ? all : kept
    }

    static func normalized(_ name: String) -> String { words(name).joined(separator: " ") }

    /// The words that identify the place.
    static func distinctiveWords(_ name: String) -> [String] {
        words(name).filter { !descriptorWords.contains($0) }
    }

    /// The same place by name: the same distinctive words (in any order, allowing a misread letter in long
    /// words). Names made only of descriptors ("The Shop", "Pizza Bar") must be the same words.
    static func isSameName(_ a: String, _ b: String) -> Bool {
        let x = distinctiveWords(a), y = distinctiveWords(b)
        if x.isEmpty || y.isEmpty {
            return !words(a).isEmpty && words(a).sorted() == words(b).sorted()
        }
        return covers(x, y) && covers(y, x)
    }

    /// A map result is the place that was read when every distinctive word read is in the result's name.
    /// The result may add more ("Hollow Oak Furniture – Queen St W").
    static func resultMatches(_ resultName: String, readName: String) -> Bool {
        let read = distinctiveWords(readName)
        if read.isEmpty { return isSameName(resultName, readName) }
        return covers(read, distinctiveWords(resultName))
    }

    /// Every word in `needles` has its own match in `haystack`.
    private static func covers(_ needles: [String], _ haystack: [String]) -> Bool {
        var remaining = haystack
        for word in needles {
            guard let index = remaining.firstIndex(where: { wordsMatch(word, $0) }) else { return false }
            remaining.remove(at: index)
        }
        return true
    }

    /// Equal, or a long word one letter off (two for very long words). Short words must be exact, so
    /// "night" and "light" stay different.
    static func wordsMatch(_ a: String, _ b: String) -> Bool {
        if a == b { return true }
        let shorter = min(a.count, b.count)
        let allowed = shorter >= 9 ? 2 : shorter >= 6 ? 1 : 0
        return allowed > 0 && abs(a.count - b.count) <= allowed && editDistance(a, b) <= allowed
    }

    private static func editDistance(_ a: String, _ b: String) -> Int {
        let x = Array(a), y = Array(b)
        var previous = Array(0...y.count)
        for i in 1...max(x.count, 1) where !x.isEmpty {
            var current = [i] + Array(repeating: 0, count: y.count)
            for j in stride(from: 1, through: y.count, by: 1) {
                current[j] = min(previous[j] + 1, current[j - 1] + 1, previous[j - 1] + (x[i - 1] == y[j - 1] ? 0 : 1))
            }
            previous = current
        }
        return x.isEmpty ? y.count : previous[y.count]
    }
}

/// What's compared when deciding whether a new find is already saved.
nonisolated struct DuplicateKey: Sendable {
    var name: String
    var category: ExperienceCategory
    var coordinate: CLLocationCoordinate2D?
    /// MapKit's place identifier, when the place itself was found on the map by its name.
    var placeID: String?
    var eventDate: Date?
    /// Distance between the two photos' Vision feature prints, if both have one (0 is the same picture).
    var imageDistance: Float?
}

/// The rules that say two finds are the same experience. A wrong merge loses a find without a trace, so they
/// lean towards keeping both. Thresholds are a first cut, to be tuned on a tagged set of real photos
/// (photo scanning review, points 5 and 13).
nonisolated enum DuplicateRules {
    /// Feature print distance below which two photos show the same thing (same sign, a burst, a re-saved
    /// screenshot).
    static let similarImageDistance: Float = 0.35
    /// Two finds with the same name further apart than this are different branches of a chain.
    static let sameNameMaxDistance: CLLocationDistance = 500

    static func isDuplicate(_ new: DuplicateKey, of existing: DuplicateKey) -> Bool {
        // Another date of a recurring event is its own experience, whatever else matches.
        if new.category.isDated, existing.category.isDated, let a = new.eventDate, let b = existing.eventDate,
           !Calendar.current.isDate(a, inSameDayAs: b) {
            return false
        }
        // Both found on the map: the same place or not, whatever the names say.
        if let a = new.placeID, let b = existing.placeID { return a == b }

        guard NameMatch.isSameName(new.name, existing.name) else { return false }

        // Same name, both placed: the same place only if close together (else another branch).
        if let a = new.coordinate, let b = existing.coordinate {
            return CLLocation(latitude: a.latitude, longitude: a.longitude)
                .distance(from: CLLocation(latitude: b.latitude, longitude: b.longitude)) <= sameNameMaxDistance
        }
        // No two places to compare: the same name counts when it's the same kind of thing, or the two photos
        // show the same thing.
        let sameKind = new.category == existing.category || new.category == .other || existing.category == .other
        let similarImage = (new.imageDistance ?? .infinity) <= similarImageDistance
        return sameKind || similarImage
    }
}

/// Vision feature prints: a compact description of what a photo looks like, for "same picture" checks.
nonisolated enum ImageFingerprint {
    @concurrent
    static func make(_ image: CGImage) async -> Data? {
        let request = VNGenerateImageFeaturePrintRequest()
        let handler = VNImageRequestHandler(cgImage: image)
        guard (try? handler.perform([request])) != nil,
              let observation = request.results?.first
        else { return nil }
        return try? NSKeyedArchiver.archivedData(withRootObject: observation, requiringSecureCoding: true)
    }

    static func distance(_ a: Data?, _ b: Data?) -> Float? {
        guard let a, let b,
              let x = try? NSKeyedUnarchiver.unarchivedObject(ofClass: VNFeaturePrintObservation.self, from: a),
              let y = try? NSKeyedUnarchiver.unarchivedObject(ofClass: VNFeaturePrintObservation.self, from: b)
        else { return nil }
        var distance: Float = 0
        guard (try? x.computeDistance(&distance, to: y)) != nil else { return nil }
        return distance
    }
}

/// Finds a saved experience that a new find duplicates.
@MainActor
enum DuplicateFinder {
    static func existing(matching key: DuplicateKey, featurePrint: Data?, in context: ModelContext) -> Experience? {
        // Only the fields compared are fetched; thumbnails stay on disk.
        var descriptor = FetchDescriptor<Experience>()
        descriptor.propertiesToFetch = [\.name, \.categoryRaw, \.latitude, \.longitude, \.placeID, \.eventDate, \.featurePrint]
        let saved = (try? context.fetch(descriptor)) ?? []
        // Cheap checks first; the image distance is only worked out for names that are at least loosely alike.
        return saved.first { experience in
            let samePlace = key.placeID != nil && experience.placeID == key.placeID
            guard samePlace || NameMatch.isSameName(key.name, experience.name) else { return false }
            var other = DuplicateKey(name: experience.name, category: experience.category, coordinate: experience.coordinate,
                                     placeID: experience.placeID, eventDate: experience.eventDate)
            var candidate = key
            // The image only matters when there's no place to compare, so it's worked out only for those.
            if candidate.coordinate == nil || other.coordinate == nil,
               let distance = ImageFingerprint.distance(featurePrint, experience.featurePrint) {
                candidate.imageDistance = distance
                other.imageDistance = distance
            }
            return DuplicateRules.isDuplicate(candidate, of: other)
        }
    }

    /// Fills in what the saved one is missing from the new find; never overwrites what's there.
    static func merge(_ new: Experience, into existing: Experience) {
        if existing.address == nil { existing.address = new.address }
        if existing.latitude == nil, let coordinate = new.coordinate {
            existing.latitude = coordinate.latitude
            existing.longitude = coordinate.longitude
        }
        if existing.placeID == nil { existing.placeID = new.placeID }
        if existing.openingHours == nil { existing.openingHours = new.openingHours }
        if existing.eventDate == nil, existing.category.isDated { existing.eventDate = new.eventDate }
        if existing.thumbnail == nil { existing.thumbnail = new.thumbnail }
        if existing.featurePrint == nil { existing.featurePrint = new.featurePrint }
        if existing.sourceURL == nil { existing.sourceURL = new.sourceURL }
    }
}
