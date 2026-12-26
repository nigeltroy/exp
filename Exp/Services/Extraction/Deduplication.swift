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

    /// Small words that carry nothing ("Art Gallery *of* Ontario").
    static let functionWords: Set<String> = ["a", "an", "of", "at", "on", "in", "by", "for", "de", "la", "le"]

    /// Words that say what kind of place it is rather than which one ("Café", "Furniture", "Gallery").
    static let kindWords: Set<String> = [
        "lounge", "store", "stores", "shop", "shoppe", "boutique", "studio", "atelier", "gallery", "museum", "art", "arts",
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

    static var descriptorWords: Set<String> { functionWords.union(kindWords) }

    /// The words that identify the place.
    static func distinctiveWords(_ name: String) -> [String] {
        words(name).filter { !descriptorWords.contains($0) }
    }

    /// The words that say what kind of place it is.
    static func kinds(_ name: String) -> Set<String> {
        Set(words(name).filter { kindWords.contains($0) })
    }

    /// Both names say what kind of place they are, and they share no kind: "Hollow Oak Café" and "Hollow Oak
    /// Furniture", "Royal Bar" and "Royal Bakery".
    static func kindsConflict(_ a: String, _ b: String) -> Bool {
        let x = kinds(a), y = kinds(b)
        return !x.isEmpty && !y.isEmpty && x.isDisjoint(with: y)
    }

    /// The same place by name: the same distinctive words (in any order, allowing a misread letter in long
    /// words). Names made only of descriptors ("The Shop", "Pizza Bar") must be the same words.
    static func isSameName(_ a: String, _ b: String) -> Bool {
        let x = distinctiveWords(a), y = distinctiveWords(b)
        if x.isEmpty || y.isEmpty {
            return !words(a).isEmpty && words(a).sorted() == words(b).sorted()
        }
        // Every word matches the other name's, allowing a misread letter: "Corduroy Loungue" is "Corduroy
        // Lounge" even though the misspelt kind word counts as distinctive.
        let all = (words(a), words(b))
        if covers(all.0, all.1) && covers(all.1, all.0) { return true }
        return covers(x, y) && covers(y, x) && !kindsConflict(a, b)
    }

    /// A map result is the place that was read when its name carries every word read, descriptors included
    /// (it may add more: "Hollow Oak Furniture – Queen St W"), or it's the same name (`isSameName`). So
    /// "Massey Hall" doesn't take "Massey College", and "Hollow Oak Furniture" doesn't take "Hollow Oak Café".
    static func resultMatches(_ resultName: String, readName: String) -> Bool {
        // A name of descriptors only ("Pizza") must be the same name, or "Pizza Nova" would do.
        if distinctiveWords(readName).isEmpty { return isSameName(resultName, readName) }
        let read = words(readName).filter { !functionWords.contains($0) }
        return covers(read, words(resultName)) || isSameName(resultName, readName)
    }

    /// Of several map results, the one that is exactly the name read, else the first that matches
    /// (`resultMatches`). So "Hay" prefers "Hay" to "Hay Street Kitchen".
    static func bestResult(_ resultNames: [String], readName: String) -> Int? {
        let read = normalized(readName)
        if let exact = resultNames.firstIndex(where: { normalized($0) == read }) { return exact }
        return resultNames.firstIndex { resultMatches($0, readName: readName) }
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
    var kind = FindKind.place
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
        // A film and a restaurant can share a name.
        guard new.kind == existing.kind else { return false }
        // Two stalls can both sell "Handmade ceramics": only the same picture shows they're the same goods.
        if new.kind == .goods {
            return NameMatch.isSameName(new.name, existing.name) && (new.imageDistance ?? .infinity) <= similarImageDistance
        }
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
            || (new.category.isEatery && existing.category.isEatery)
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
        descriptor.propertiesToFetch = [\.name, \.categoryRaw, \.latitude, \.longitude, \.placeID, \.eventDate, \.kindRaw, \.featurePrint]
        let saved = (try? context.fetch(descriptor)) ?? []
        // Cheap checks first; the image distance is only worked out for names that are at least loosely alike.
        return saved.first { experience in
            let samePlace = key.placeID != nil && experience.placeID == key.placeID
            guard samePlace || NameMatch.isSameName(key.name, experience.name) else { return false }
            // Made a film by hand (photo tagging), it may still have the kind it was read as. A rescan that now reads it
            // as something to watch has found the same film; one that reads it as before still matches its kind.
            let kind = experience.category == .film && key.kind == .watch ? .watch : experience.kind
            var other = DuplicateKey(name: experience.name, category: experience.category, coordinate: experience.coordinate,
                                     placeID: experience.placeID, eventDate: experience.eventDate, kind: kind)
            var candidate = key
            // The image only matters for goods and when there's no place to compare, so it's worked out only for those.
            if candidate.kind == .goods || candidate.coordinate == nil || other.coordinate == nil,
               let distance = ImageFingerprint.distance(featurePrint, experience.featurePrint) {
                candidate.imageDistance = distance
                other.imageDistance = distance
            }
            return DuplicateRules.isDuplicate(candidate, of: other)
        }
    }

    /// Fills in what the saved one is missing from the new find, and keeps the new find's photo as another
    /// source; never overwrites what's there. Returns what was added that a person would notice.
    @discardableResult
    static func merge(_ new: Experience, into existing: Experience) -> [MergedField] {
        var filled: [MergedField] = []
        if existing.address == nil, let address = new.address {
            existing.address = address
            if existing.category.hasPlace { filled.append(.address) }  // A film doesn't show it.
        }
        if existing.latitude == nil, let coordinate = new.coordinate {
            existing.latitude = coordinate.latitude
            existing.longitude = coordinate.longitude
        }
        if existing.placeID == nil { existing.placeID = new.placeID }
        if existing.openingHours == nil, let hours = new.openingHours {
            existing.openingHours = hours
            filled.append(.openingHours)
        }
        if existing.eventDate == nil, existing.category.isDated, let date = new.eventDate {
            existing.eventDate = date
            filled.append(.date)
        }
        // Before the thumbnail is filled in: whether the existing one's first picture was shared decides where the
        // new library photo goes.
        if let photo = new.sourceAssetID {
            existing.addSourcePhoto(photo)
        }
        if existing.thumbnail == nil, let thumbnail = new.thumbnail {
            existing.thumbnail = thumbnail
            if existing.sharedImageID == nil, existing.sourceAssetID == nil { existing.sharedImageID = new.sharedImageID }
            filled.append(.photo)
        }
        if existing.featurePrint == nil { existing.featurePrint = new.featurePrint }
        if existing.sourceURL == nil { existing.sourceURL = new.sourceURL }
        return filled
    }
}

/// What a merge added to a saved experience, for "Added its opening hours to Hollow Oak Furniture."
nonisolated enum MergedField: String, Sendable, CaseIterable {
    case address, openingHours, date, photo

    var phrase: String {
        switch self {
        case .address: "address"
        case .openingHours: "opening hours"
        case .date: "date"
        case .photo: "photo"
        }
    }

    /// "Added its opening hours to Hollow Oak Furniture." or, with nothing added, "It was already on your map."
    /// ("in To-do" for one with no pin).
    static func sentence(_ fields: [MergedField], name: String, onMap: Bool) -> String {
        let phrases = fields.map(\.phrase)
        guard !phrases.isEmpty else { return onMap ? "It was already on your map." : "It was already in To-do." }
        let list = phrases.count == 1
            ? phrases[0]
            : phrases.dropLast().joined(separator: ", ") + " and " + phrases[phrases.count - 1]
        return "Added its \(list) to \(name)."
    }
}

