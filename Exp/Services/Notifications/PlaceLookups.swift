import CoreLocation
import Foundation

/// Where Apple Maps put the addresses in calendar events, kept on the iPhone so each is looked up once.
nonisolated struct PlaceLookups: Codable, Equatable, Sendable {
    static let key = "calendar.places"
    /// An address that wasn't found is tried again after a day.
    static let retryAfter: TimeInterval = 24 * 3600
    static let maxKept = 200

    struct Found: Codable, Equatable, Sendable {
        var latitude: Double?
        var longitude: Double?
        var date: Date
    }

    private(set) var found: [String: Found] = [:]

    func isKnown(_ text: String, now: Date) -> Bool {
        guard let entry = found[text] else { return false }
        return entry.latitude != nil || now.timeIntervalSince(entry.date) < Self.retryAfter
    }

    func place(for text: String) -> CLLocationCoordinate2D? {
        guard let entry = found[text], let latitude = entry.latitude, let longitude = entry.longitude else { return nil }
        return CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }

    mutating func note(_ place: CLLocationCoordinate2D?, for text: String, now: Date) {
        found[text] = Found(latitude: place?.latitude, longitude: place?.longitude, date: now)
        if found.count > Self.maxKept, let oldest = found.min(by: { $0.value.date < $1.value.date }) { found[oldest.key] = nil }
    }

    /// The text to look up in an event's location, or nil when it isn't somewhere on a map. Lines about a call (a video
    /// link, a phone number, a meeting ID) are left out, so they're never sent to Apple Maps.
    static func address(in location: String) -> String? {
        let lines = location.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
        let text = lines.filter { $0.contains(where: \.isLetter) && !isAboutACall($0) }.joined(separator: ", ")
        guard !text.isEmpty else { return nil }
        // "Room 4" is only a place with an address after it.
        let isRoom = ["room", "meeting room", "conference room", "boardroom", "desk"].contains { starts(text, with: $0) }
        return isRoom && !text.contains(",") ? nil : text
    }

    private static func isAboutACall(_ line: String) -> Bool {
        let line = line.lowercased()
        return ["://", "www.", ".com/", "@", "zoom", "google meet", "meet.google", "microsoft teams", "teams meeting", "webex", "facetime",
                "skype", "meeting id", "conference id", "passcode", "password", "access code", "dial-in", "dial in", "dial by"]
            .contains { line.contains($0) }
            || ["teams", "virtual", "online", "remote", "tbd", "tba"].contains(line)
            || ["phone", "tel", "call", "video call", "conference call", "video conference", "virtual meeting", "virtual event", "online meeting",
                "online event", "join", "pin"]
            .contains { starts(line, with: $0) }
    }

    /// `text` is `word`, or starts with it as a whole word.
    private static func starts(_ text: String, with word: String) -> Bool {
        let text = text.lowercased()
        return text.hasPrefix(word) && !(text.dropFirst(word.count).first?.isLetter ?? false)
    }

    static func load(_ defaults: UserDefaults = .standard) -> PlaceLookups { defaults.decoded(forKey: key) ?? PlaceLookups() }
    func save(_ defaults: UserDefaults = .standard) { defaults.encode(self, forKey: Self.key) }
}

nonisolated extension UserDefaults {
    func decoded<Value: Decodable>(_ type: Value.Type = Value.self, forKey key: String) -> Value? {
        data(forKey: key).flatMap { try? JSONDecoder().decode(type, from: $0) }
    }

    func encode(_ value: some Encodable, forKey key: String) {
        set(try? JSONEncoder().encode(value), forKey: key)
    }
}
