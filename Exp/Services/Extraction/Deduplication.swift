import CoreGraphics
import CoreLocation
import Foundation
import SwiftData
import Vision

/// Compares place names the way a person would: case, accents, punctuation, "the", "&" and trailing business
/// words ("Café", "Co.", "Store") don't count.
nonisolated enum NameMatch {
    /// Words dropped from the end or start of a name before comparing ("Hollow Oak Furniture Co." → "hollow oak furniture").
    private static let fillerWords: Set<String> = [
        "the", "and", "co", "company", "inc", "ltd", "llc", "store", "shop", "official"
    ]

    static func normalized(_ name: String) -> String {
        let folded = name
            .folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .replacingOccurrences(of: "&", with: " and ")
            .replacingOccurrences(of: "'", with: "")
            .replacingOccurrences(of: "’", with: "")
        let words = folded
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty && !fillerWords.contains($0) }
        return words.joined(separator: " ")
    }

    /// 0 (nothing alike) to 1 (the same name). 0.9 when one name starts the other ("Hay", "HAY Furniture"),
    /// otherwise the higher of word overlap and letter-pair overlap, so a misread ("Corduroy Loungue") still
    /// scores high.
    static func similarity(_ a: String, _ b: String) -> Double {
        let x = normalized(a), y = normalized(b)
        guard !x.isEmpty, !y.isEmpty else { return 0 }
        if x == y { return 1 }
        let compactX = x.replacingOccurrences(of: " ", with: ""), compactY = y.replacingOccurrences(of: " ", with: "")
        if compactX == compactY { return 1 }
        // One name extends the other ("hay" → "hay furniture", "hollow oak" → "hollow oak furniture queen st"):
        // the shorter name's words start the longer one.
        let wordsX = words(x), wordsY = words(y)
        let (shorter, longer) = wordsX.count <= wordsY.count ? (wordsX, wordsY) : (wordsY, wordsX)
        if shorter.joined().count >= 3, Array(longer.prefix(shorter.count)) == shorter {
            return 0.9
        }
        return max(dice(words(x), words(y)), dice(bigrams(compactX), bigrams(compactY)))
    }

    /// Same place by name alone.
    static func isSameName(_ a: String, _ b: String, threshold: Double = DuplicateRules.nameThreshold) -> Bool {
        similarity(a, b) >= threshold
    }

    private static func words(_ s: String) -> [String] { s.split(separator: " ").map(String.init) }

    private static func bigrams(_ s: String) -> [String] {
        let characters = Array(s)
        guard characters.count > 1 else { return [s] }
        return (0..<(characters.count - 1)).map { String(characters[$0...$0 + 1]) }
    }

    /// Sørensen–Dice coefficient on multisets.
    private static func dice(_ a: [String], _ b: [String]) -> Double {
        guard !a.isEmpty, !b.isEmpty else { return 0 }
        var counts: [String: Int] = [:]
        for item in a { counts[item, default: 0] += 1 }
        var shared = 0
        for item in b where (counts[item] ?? 0) > 0 {
            shared += 1
            counts[item]! -= 1
        }
        return 2 * Double(shared) / Double(a.count + b.count)
    }
}

/// What's compared when deciding whether a new find is already saved.
nonisolated struct DuplicateKey: Sendable {
    var name: String
    var category: ExperienceCategory
    var coordinate: CLLocationCoordinate2D?
    /// MapKit's place identifier, when the place was found on the map.
    var placeID: String?
    var eventDate: Date?
    /// Distance between the two photos' Vision feature prints, if both have one (0 is the same picture).
    var imageDistance: Float?
}

/// The rules that say two finds are the same experience. Thresholds are a first cut, to be tuned on a tagged
/// set of real photos (photo scanning review, points 5 and 13).
nonisolated enum DuplicateRules {
    /// Name similarity that alone (with nothing contradicting it) means the same place.
    static let nameThreshold = 0.8
    /// With near-identical photos, names this similar are enough (the model read the same sign differently).
    static let nameThresholdWithSimilarImage = 0.5
    /// Feature print distance below which two photos show the same thing (same sign, a burst, a re-saved
    /// screenshot).
    static let similarImageDistance: Float = 0.35
    /// Two finds with the same name further apart than this are different branches of a chain.
    static let sameNameMaxDistance: CLLocationDistance = 500

    static func isDuplicate(_ new: DuplicateKey, of existing: DuplicateKey) -> Bool {
        // The same MapKit place.
        if let a = new.placeID, let b = existing.placeID, a == b { return true }

        let similarImage = (new.imageDistance ?? .infinity) <= similarImageDistance
        let threshold = similarImage ? nameThresholdWithSimilarImage : nameThreshold
        guard NameMatch.isSameName(new.name, existing.name, threshold: threshold) else { return false }

        // Same name, but clearly different places: another branch of a chain.
        if let a = new.coordinate, let b = existing.coordinate {
            let distance = CLLocation(latitude: a.latitude, longitude: a.longitude)
                .distance(from: CLLocation(latitude: b.latitude, longitude: b.longitude))
            if distance > sameNameMaxDistance { return false }
        }
        // Same name, but a different day: another date of a recurring event.
        if new.category.isDated, existing.category.isDated, let a = new.eventDate, let b = existing.eventDate,
           !Calendar.current.isDate(a, inSameDayAs: b) {
            return false
        }
        return true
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
            guard experience.placeID.map({ $0 == key.placeID }) == true
                    || NameMatch.similarity(key.name, experience.name) >= DuplicateRules.nameThresholdWithSimilarImage
            else { return false }
            var other = DuplicateKey(name: experience.name, category: experience.category, coordinate: experience.coordinate,
                                     placeID: experience.placeID, eventDate: experience.eventDate)
            var candidate = key
            if let distance = ImageFingerprint.distance(featurePrint, experience.featurePrint) {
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
