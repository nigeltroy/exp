import Foundation
import SwiftData
import CoreLocation
import SwiftUI

/// Something the user meant to try: a shop, a place to eat, an event. Stored locally with SwiftData.
@Model
final class Experience {
    @Attribute(.unique) var id: UUID
    /// "Hay furniture", "Night market"
    var name: String
    /// What it is or what it sells: "Furniture store", "T-shirt brand".
    var summary: String
    var categoryRaw: String
    var address: String?
    var latitude: Double?
    var longitude: Double?
    /// Free-form opening hours as read from the photo or provider, e.g. "Mon-Sat 10 AM-6 PM".
    var openingHours: String?
    /// For dated things (events, markets, pop-ups).
    var eventDate: Date?
    var sourceRaw: String
    /// PHAsset.localIdentifier when the experience came from the photo library: the photo it was first found in.
    var sourceAssetID: String?
    /// Other photos the same experience was found in later (merged duplicates), oldest first.
    var moreSourceAssetIDs: [String] = []
    /// Finds from one picture shared to exp. share this ID ("share-<inbox item id>"), so a shared "10 best" screenshot
    /// groups its experiences like a library photo does. The picture itself is `thumbnail`.
    var sharedImageID: String?
    /// `AIProvider.rawValue` of the provider that read it (Apple when a provider failed and Apple stood in).
    var foundBy: String?
    /// Link shared into exp. (Instagram post, web page).
    var sourceURL: URL?
    @Attribute(.externalStorage) var thumbnail: Data?
    /// MapKit's identifier for the place, when it was found on the map. Two finds with the same one are the same place.
    var placeID: String?
    /// Vision feature print of the source picture (archived `VNFeaturePrintObservation`), to spot the same
    /// picture or sign found twice.
    @Attribute(.externalStorage) var featurePrint: Data?
    /// `FindKind.rawValue`.
    var kindRaw: String = "place"
    var createdAt: Date
    var isDone: Bool
    var doneAt: Date?

    init(
        name: String,
        summary: String,
        category: ExperienceCategory,
        address: String? = nil,
        coordinate: CLLocationCoordinate2D? = nil,
        openingHours: String? = nil,
        eventDate: Date? = nil,
        source: ExperienceSource,
        sourceAssetID: String? = nil,
        sourceURL: URL? = nil,
        thumbnail: Data? = nil
    ) {
        self.id = UUID()
        self.name = name
        self.summary = summary
        self.categoryRaw = category.rawValue
        self.address = address
        self.latitude = coordinate?.latitude
        self.longitude = coordinate?.longitude
        self.openingHours = openingHours
        self.eventDate = eventDate
        self.sourceRaw = source.rawValue
        self.sourceAssetID = sourceAssetID
        self.sourceURL = sourceURL
        self.thumbnail = thumbnail
        self.createdAt = .now
        self.isDone = false
    }

    var category: ExperienceCategory {
        get { ExperienceCategory(stored: categoryRaw) }
        set { categoryRaw = newValue.rawValue }
    }

    var kind: FindKind {
        get { FindKind(rawValue: kindRaw) ?? .place }
        set { kindRaw = newValue.rawValue }
    }

    var source: ExperienceSource {
        ExperienceSource(rawValue: sourceRaw) ?? .shared
    }

    /// Every photo it was found in: the first, then the merged ones.
    var sourceAssetIDs: [String] {
        (sourceAssetID.map { [$0] } ?? []) + moreSourceAssetIDs.filter { $0 != sourceAssetID }
    }

    /// Its first picture was shared to exp., not found in the library: `thumbnail` is that picture. (Shares saved
    /// before `sharedImageID` existed have a thumbnail and no library photo.)
    var hasSharedPicture: Bool {
        sharedImageID != nil || (source == .shared && sourceAssetID == nil && thumbnail != nil)
    }

    /// The picture it was first found in, to group the experiences found together: a library photo or a shared one.
    var firstPictureID: String? { sharedImageID ?? sourceAssetID }

    /// Keeps another library photo it was found in, once. A shared picture stays first; the library photo follows.
    func addSourcePhoto(_ assetID: String) {
        guard assetID != sourceAssetID, !moreSourceAssetIDs.contains(assetID) else { return }
        if sourceAssetID == nil && !hasSharedPicture { sourceAssetID = assetID } else { moreSourceAssetIDs.append(assetID) }
    }

    var coordinate: CLLocationCoordinate2D? {
        guard let latitude, let longitude else { return nil }
        return CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }

    /// Where it goes on the map. A film or show has no place, even if one was read: its coordinates stay stored, so
    /// changing the category back restores the pin.
    var mapCoordinate: CLLocationCoordinate2D? { category.hasPlace ? coordinate : nil }

    /// The address to show, for kinds that have a place.
    var shownAddress: String? { category.hasPlace ? address : nil }

    /// Search: every word typed is somewhere in the name, summary, category or address.
    func matches(query: String) -> Bool {
        let haystack = ([name, summary, category.rawValue, category.label, shownAddress ?? ""] + category.searchWords)
            .joined(separator: " ")
        return query.split(whereSeparator: \.isWhitespace).allSatisfy { haystack.localizedStandardContains($0) }
    }

    /// The event date, for kinds that happen on a date. Older saves may have a post's date on a shop: hidden.
    var datedEvent: Date? { category.isDated ? eventDate : nil }

    /// A dated experience (concert, event…) whose day has gone by. Undated places are never past.
    func isPast(now: Date = .now) -> Bool {
        guard let eventDate, category.isDated else { return false }
        return eventDate < Calendar.current.startOfDay(for: now)
    }

    /// What nudges need to know about it. Nil without a pin.
    var nearbyPlace: NearbyRules.Place? {
        guard let coordinate = mapCoordinate else { return nil }
        return NearbyRules.Place(id: id, category: category, isDone: isDone, eventDate: datedEvent,
                                 latitude: coordinate.latitude, longitude: coordinate.longitude)
    }

    func distance(from location: CLLocation?) -> CLLocationDistance? {
        guard let location, let coordinate = mapCoordinate else { return nil }
        return location.distance(from: CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude))
    }
}

/// Records each library photo the scanner has tried, so a scan can resume across launches and a photo that
/// keeps failing isn't retried forever. The rules live in `ScanPass`; this is their storage.
@Model
final class ScannedPhoto {
    @Attribute(.unique) var localIdentifier: String
    var scannedAt: Date
    var foundExperience: Bool
    /// True once the photo was read to the end (an experience found or not). False while it has only failed.
    var isFinished: Bool = true
    /// Failed tries so far. At `ScanRetryPolicy.maxAttempts` the scanner stops trying until the person retries.
    var failedAttempts: Int = 0
    /// Runs that stopped on this photo (timeout, rate limit, outage) without counting a try.
    var interruptions: Int = 0
    /// The last failure, for the retry UI and for debugging. Nil once read.
    var lastError: String?
    /// `AIProvider.rawValue` of the provider asked on the last failed read. Nil for older rows.
    var failedProvider: String?

    init(localIdentifier: String, record: PhotoRecord) {
        self.localIdentifier = localIdentifier
        self.scannedAt = record.scannedAt
        self.foundExperience = record.foundExperience
        self.isFinished = record.isFinished
        self.failedAttempts = record.failedAttempts
        self.interruptions = record.interruptions
        self.lastError = record.lastError
    }

    /// `lastError` starts with this when the photo itself couldn't be loaded (usually an iCloud download).
    nonisolated static let loadFailurePrefix = "The photo couldn't be loaded"

    /// Settings › Couldn't read: "Couldn't download it from iCloud" or "Claude didn't answer", naming the provider
    /// that was asked (older rows don't know it: `fallback`, the one chosen now).
    func failureReason(fallback: AIProvider) -> String {
        if lastError?.hasPrefix(Self.loadFailurePrefix) == true { return "Couldn’t download it from iCloud" }
        let provider = failedProvider.flatMap(AIProvider.init(rawValue:)) ?? fallback
        return "\(provider.displayName) didn’t answer"
    }

    var record: PhotoRecord {
        get {
            PhotoRecord(isFinished: isFinished, foundExperience: foundExperience, failedAttempts: failedAttempts,
                        interruptions: interruptions, lastError: lastError, scannedAt: scannedAt)
        }
        set {
            isFinished = newValue.isFinished
            foundExperience = newValue.foundExperience
            failedAttempts = newValue.failedAttempts
            interruptions = newValue.interruptions
            lastError = newValue.lastError
            scannedAt = newValue.scannedAt
        }
    }
}

nonisolated enum ExperienceSource: String, Codable, Sendable {
    case photo, screenshot, shared

    /// "From a photo" in the detail and the report.
    var fromLabel: String {
        switch self {
        case .photo: "from a photo"
        case .screenshot: "from a screenshot"
        case .shared: "shared to exp."
        }
    }

    /// Verb for nudges: "the furniture store you snapped".
    var verb: String {
        switch self {
        case .photo: "snapped"
        case .screenshot: "screenshotted"
        case .shared: "saved"
        }
    }
}

/// What a find's name says, which decides whether it can be looked up on the map or matched with another find.
nonisolated enum FindKind: String, Codable, CaseIterable, Sendable {
    /// The name of a place, shop, brand, maker or event.
    case place
    /// The title of a film, show or anime to watch. It has no place.
    case watch
    /// Goods seen at a shop or market with no name in view: a description, not a name.
    case goods
}

/// Broad kinds of experience, shown as "What it is". Kept general on purpose (Restaurant, not
/// "Sticky date puddings"); the specific bit lives in `summary` and stays searchable.
nonisolated enum ExperienceCategory: String, Codable, CaseIterable, Sendable {
    /// In the order of the photo tagging menu.
    case restaurant, cafe, bakery, bar, shop, clothing, jewelry, furniture, beauty, market, concert, event, culture, stay, outdoors,
         activity, film, other

    /// Reads stored and model-returned values, including the older "food" and "drink".
    init(stored raw: String) {
        let raw = raw.lowercased().trimmingCharacters(in: .whitespaces)
        switch raw {
        case "food", "restaurant": self = .restaurant
        case "drink", "cafe", "café", "coffee": self = .cafe
        case "jewellery", "jewelry": self = .jewelry
        case "museum", "gallery", "exhibition": self = .culture
        case "dessert", "patisserie": self = .bakery
        case "hotel", "hostel", "guesthouse": self = .stay
        case "movie", "tv", "show", "anime": self = .film
        default: self = ExperienceCategory(rawValue: raw) ?? .other
        }
    }

    /// "What it is" in the detail view and the second line of a row.
    var label: String {
        switch self {
        case .restaurant: "Restaurant"
        case .cafe: "Café"
        case .bakery: "Bakery & dessert"
        case .bar: "Bar"
        case .shop: "Shop"
        case .clothing: "Clothing"
        case .jewelry: "Jewelry"
        case .furniture: "Furniture"
        case .beauty: "Beauty & wellness"
        case .market: "Market"
        case .concert: "Concert & stage"
        case .event: "Event"
        case .culture: "Culture"
        case .stay: "Stay"
        case .outdoors: "Outdoors"
        case .activity: "Activity"
        case .film: "Film & TV"
        case .other: "Other"
        }
    }

    /// Happens on a date, so it can be in the past. Other kinds are places you can go any time,
    /// so a date read from them (a post's date, a screenshot's clock) is ignored.
    var isDated: Bool {
        switch self {
        case .concert, .event, .market, .culture: true
        default: false
        }
    }

    /// Everything but a film or show: a pin, directions, nudges and "Where".
    var hasPlace: Bool { self != .film }

    /// Places to eat or drink that are easily read as one another: a bakery with tables is a café to one photo and
    /// a bakery to the next.
    var isEatery: Bool { self == .restaurant || self == .cafe || self == .bakery }

    /// More words Search finds the category by. Not shown anywhere.
    var searchWords: [String] {
        switch self {
        case .culture: ["museum", "gallery", "exhibition", "landmark", "library", "architecture"]
        case .concert: ["gig", "live music", "theatre", "theater", "comedy", "dance"]
        case .beauty: ["spa", "sauna", "bathhouse"]
        case .bakery: ["patisserie", "pastry", "ice cream", "gelato", "cake"]
        case .stay: ["hotel", "hostel", "guesthouse", "cabin"]
        case .film: ["movie", "series", "show", "anime"]
        default: []
        }
    }

    /// The glyph's SF Symbol, or nil for `glyphAsset`.
    var systemImage: String? {
        switch self {
        case .restaurant: "fork.knife"
        case .cafe: "cup.and.saucer"
        case .bakery: "birthday.cake"
        case .bar: "wineglass"
        case .shop: "bag"
        case .clothing: "tshirt"
        case .jewelry: nil
        case .furniture: "sofa"
        case .beauty: "comb"
        case .market: "basket"
        case .concert: "music.mic"
        case .event: "calendar"
        case .culture: "building.columns"
        case .stay: "bed.double"
        case .outdoors: "leaf"
        case .activity: "figure.walk"
        case .film: "play.tv"
        case .other: "mappin"
        }
    }

    /// The glyph as a template image, where SF Symbols has none that fits.
    var glyphAsset: String? { self == .jewelry ? "category.gem" : nil }

    var color: Color {
        switch self {
        case .furniture, .shop, .jewelry, .beauty, .other: .cobalt
        case .clothing, .restaurant, .cafe, .bakery, .bar: .accentOrange
        case .event, .concert, .market, .culture: .navy
        case .stay, .outdoors, .activity: .tileNearby
        case .film: .tileWeekly
        }
    }
}
