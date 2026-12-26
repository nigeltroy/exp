import CoreLocation
import Foundation

/// An answer: a sentence written by exp. from saved data, and the experiences it's about.
nonisolated struct AskReply: Equatable, Sendable {
    enum Action: Equatable, Sendable {
        case useMyLocation, openSettings, tryAgain

        var title: String {
            switch self {
            case .useMyLocation: "Use my location"
            case .openSettings: "Open iOS Settings"
            case .tryAgain: "Try again"
            }
        }
    }

    var text: String
    /// The smaller second line.
    var note: String?
    var rows: [UUID] = []
    var action: Action?
    var suggestions: [String] = []
    /// Answers about saved things carry the "Answered on your iPhone by AI" footnote.
    var isAboutSaved = true

    /// The second line when nothing is saved.
    static let howToAdd = "To add one, share a photo, screenshot or link to exp."
}

/// Finds what a question asks for and writes the answer. No model here: every name, number and date comes from the
/// saved experiences.
struct AskFinder {
    /// The same set as Search: past events only when To-do's Past filter is on.
    let experiences: [Experience]
    /// Past events left out of `experiences`, so an answer doesn't claim they were never saved.
    var hiddenPast: [Experience] = []
    var here: CLLocation?
    var now: Date = .now
    var calendar: Calendar = .current
    var locale: Locale = .current
    /// "350 m" on screen, "350 metres" for Siri to say.
    var spellsOutUnits = false

    // MARK: Finding

    /// Whether the answer depends on where the person is. Not when nothing they saved matches anyway.
    func needsLocation(_ query: AskQuery) -> Bool {
        query.subject == .saved && query.place == .here && !isOnlyFilms(query) && !matches(query).isEmpty
    }

    /// Films have no place, so "films around here" lists them all.
    private func isOnlyFilms(_ query: AskQuery) -> Bool { !query.kinds.isEmpty && query.kinds.allSatisfy { !$0.hasPlace } }

    /// Everything that matches, near or far, closest first and done ones last.
    func matches(_ query: AskQuery) -> [Experience] { matches(query, in: experiences) }

    private func matches(_ query: AskQuery, in experiences: [Experience]) -> [Experience] {
        let found = experiences.filter { experience in
            if !query.named.isEmpty { return query.named.contains(experience.id) }
            if !query.kinds.isEmpty && !query.kinds.contains(experience.category) { return false }
            if let words = query.words, !Self.matches(experience, words: words) { return false }
            if case .area(let area) = query.place, experience.shownAddress?.localizedStandardContains(area) != true { return false }
            if let dates = query.dates {
                guard let date = experience.datedEvent, dates.contains(date, now: now, calendar: calendar) else { return false }
            }
            switch query.status {
            case .any: return true
            case .toTry: return !experience.isDone
            case .done: return experience.isDone
            }
        }
        return sorted(found, byDate: query.dates != nil)
    }

    private static func matches(_ experience: Experience, words: String) -> Bool {
        words.split(separator: " ").allSatisfy { word in
            if experience.matches(query: String(word)) { return true }
            // "Puddings" finds "Sticky date pudding".
            return word.count > 3 && word.hasSuffix("s") && experience.matches(query: String(word.dropLast()))
        }
    }

    func sorted(_ found: [Experience], byDate: Bool) -> [Experience] {
        found.sorted { lhs, rhs in
            if lhs.isDone != rhs.isDone { return rhs.isDone }
            if byDate, let l = lhs.datedEvent, let r = rhs.datedEvent, l != r { return l < r }
            return switch (lhs.distance(from: here), rhs.distance(from: here)) {
            case let (l?, r?) where l != r: l < r
            case (.some, nil): true
            case (nil, .some): false
            default: lhs.createdAt > rhs.createdAt
            }
        }
    }

    // MARK: Answers

    func reply(to query: AskQuery) -> AskReply {
        var reply = switch query.subject {
        case .other: cantHelp()
        case .hours: hours(query)
        case .saved where !query.named.isEmpty: named(query)
        case .saved where query.dates != nil: dated(query)
        case .saved where query.place == .here && isOnlyFilms(query): films(query)
        case .saved where query.place == .here: nearby(query)
        case .saved: all(query)
        }
        if query.asksWhatsOpen && !reply.rows.isEmpty {
            reply.note = "exp. can’t tell what’s open now, so check the hours before you go."
        }
        return reply
    }

    private func nearby(_ query: AskQuery) -> AskReply {
        let found = matches(query)
        guard !found.isEmpty else { return none(query) }
        let radius = Self.nearbyRadius(locale, spelledOut: spellsOutUnits)
        let placed = found.filter { $0.distance(from: here) != nil }
        let near = placed.filter(isNear)
        guard !near.isEmpty else {
            // The closest three of any, then done ones last.
            let closest = placed.sorted { ($0.distance(from: here) ?? 0) < ($1.distance(from: here) ?? 0) }.prefix(3)
            let rows = sorted(Array(closest), byDate: false)
            let text = "No saved \(noun(query, 0, bare: "places"))\(statusSuffix(query)) within \(radius.text)."
            return AskReply(text: text + closestSentence(rows), rows: rows.map(\.id))
        }
        let start = "\(near.count) saved \(noun(query, near.count, bare: "places"))\(statusSuffix(query)) within \(radius.text)"
        if near.count == 1 { return AskReply(text: "\(start): \(near[0].name)\(away(near[0])).", rows: [near[0].id]) }
        return AskReply(text: "\(start).\(closestSentence(near))", rows: near.map(\.id))
    }

    private func films(_ query: AskQuery) -> AskReply {
        let found = matches(query)
        guard !found.isEmpty else { return none(query) }
        let films = noun(query, found.count) + statusSuffix(query)
        return AskReply(text: found.count == 1 ? "You’ve saved 1 \(films): \(found[0].name). It isn’t tied to a place."
                            : "You’ve saved \(found.count) \(films). They aren’t tied to a place, so here are all of them.",
                        rows: found.map(\.id))
    }

    private func all(_ query: AskQuery) -> AskReply {
        let found = matches(query)
        guard !found.isEmpty else { return none(query) }
        let count = found.count
        let kinds = noun(query, count) + areaSuffix(query)
        let been = found.allSatisfy { $0.category == .film } ? "watched" : "been to"
        let only = found[0]
        let text: String
        switch query.status {
        case .toTry:
            text = count == 1 ? "You have 1 \(kinds) still to try: \(only.name)\(away(only))."
                : "You have \(count) \(kinds) still to try.\(closestSentence(found))"
        case .done:
            text = count == 1 ? "You’ve \(been) 1 \(kinds) you saved: \(only.name)." : "You’ve \(been) \(count) \(kinds) you saved."
        case .any:
            let done = found.count(where: \.isDone)
            if count == 1 {
                text = done == 1 ? "You’ve saved 1 \(kinds), \(only.name), and you’ve \(been) it."
                    : "You’ve saved 1 \(kinds): \(only.name)\(away(only))."
            } else {
                text = "You’ve saved \(count) \(kinds)" + (done > 0 ? ", and you’ve \(been) \(done)" : "") + ".\(closestSentence(found))"
            }
        }
        return AskReply(text: text, rows: found.map(\.id))
    }

    private func dated(_ query: AskQuery) -> AskReply {
        var found = matches(query)
        var place = areaSuffix(query)
        if query.place == .here {
            let radius = Self.nearbyRadius(locale, spelledOut: spellsOutUnits)
            found = found.filter(isNear)
            place = " within \(radius.text)"
        }
        let when = (query.dates?.phrase ?? "") + place
        let isAnything = query.kinds.isEmpty && query.words == nil && query.status == .any
        let things = noun(query, found.count) + statusSuffix(query)
        switch found.count {
        case 0:
            // "Nothing" only when that is what was looked for: a market may be on when no concert is.
            return AskReply(text: isAnything ? "Nothing you saved is on \(when)." : "No \(things) you saved are on \(when).")
        case 1:
            return AskReply(text: "1 \(things) you saved is on \(when): \(found[0].name), on \(day(found[0])).", rows: [found[0].id])
        default:
            let first = found.min { ($0.datedEvent ?? .distantFuture) < ($1.datedEvent ?? .distantFuture) } ?? found[0]
            return AskReply(text: "\(found.count) \(things) you saved are on \(when). The first is \(first.name), on \(day(first)).",
                            rows: found.map(\.id))
        }
    }

    private func named(_ query: AskQuery) -> AskReply {
        let found = matches(query)
        guard let first = found.first else { return none(query) }
        if first.datedEvent != nil { return AskReply(text: "\(first.name) is on \(day(first)).", rows: found.map(\.id)) }
        let been = first.category == .film ? "watched it" : first.mapCoordinate == nil ? "explored it" : "been there"
        return AskReply(text: "You’ve saved \(first.name)\(away(first))" + (first.isDone ? ", and you’ve \(been)." : "."),
                        rows: found.map(\.id))
    }

    private func hours(_ query: AskQuery) -> AskReply {
        let found = matches(AskQuery(words: query.words, named: query.named))
        guard let place = found.first else { return none(AskQuery(words: query.words)) }
        // Words that fit several places don't say whose hours to give.
        if query.named.isEmpty && found.count > 1 { return reply(to: AskQuery(words: query.words, asksWhatsOpen: true)) }
        guard let hours = place.openingHours?.trimmingCharacters(in: .whitespacesAndNewlines), !hours.isEmpty else {
            return AskReply(text: "exp. doesn’t have hours for \(place.name).", rows: [place.id])
        }
        return AskReply(text: "The hours you saved for \(place.name) are \(hours)" + (hours.hasSuffix(".") ? "" : "."),
                        note: "exp. read these from your photo, so check before you go.", rows: [place.id])
    }

    private func none(_ query: AskQuery) -> AskReply {
        // Something matches, only not with "haven't tried" or "been to".
        if query.status != .any {
            var any = query
            any.status = .any
            let others = matches(any)
            if !others.isEmpty {
                let kinds = noun(query, 0) + areaSuffix(query)
                let been = others.allSatisfy { $0.category == .film } ? "watched" : "been to"
                return AskReply(text: query.status == .toTry ? "You’ve \(been) all the \(kinds) you saved."
                    : "You haven’t \(been) any \(noun(query, 0, afterAny: true))\(areaSuffix(query)) you saved yet.")
            }
        }
        let past = matches(query, in: hiddenPast)
        if !past.isEmpty {
            let things = noun(query, past.count) + areaSuffix(query)
            return past.count == 1 ? AskReply(text: "\(past[0].name) was on \(day(past[0])).", note: "To see it, turn on Past in To-do.")
                : AskReply(text: "The \(things) you saved have passed.", note: "To see them, turn on Past in To-do.")
        }
        return AskReply(text: "You haven’t saved any \(noun(query, 0, bare: "places", afterAny: true))\(areaSuffix(query)).",
                        note: AskReply.howToAdd)
    }

    // MARK: Replies that aren't about saved things

    func cantHelp() -> AskReply {
        let suggestions = AskSuggestions.make(from: experiences, now: now, calendar: calendar)
        return AskReply(text: "exp. can only answer questions about what you’ve saved." + (suggestions.isEmpty ? "" : " Try one of these:"),
                        suggestions: suggestions, isAboutSaved: false)
    }

    func needsPermission(_ query: AskQuery) -> AskReply {
        AskReply(text: "To find what’s around you, exp. needs your location.", note: areaExample(query).map { "Or name an area, like \($0)." },
                 action: .useMyLocation, isAboutSaved: false)
    }

    func locationOff(_ query: AskQuery) -> AskReply {
        AskReply(text: "Location is off for exp., so it can’t tell what’s around you.",
                 note: areaExample(query).map { "Or name an area, like \($0)." }, action: .openSettings, isAboutSaved: false)
    }

    func noFix(_ query: AskQuery) -> AskReply {
        AskReply(text: "Couldn’t get your location.", note: areaExample(query).map { "Try again, or name an area, like \($0)." },
                 action: .tryAgain, isAboutSaved: false)
    }

    static let failure = AskReply(text: "Couldn’t answer that.", note: "Try again, or search by name or kind of place.",
                                  action: .tryAgain, isAboutSaved: false)

    /// “restaurants in Northgate”, from an address of something that matches, or nil when no address names an area.
    private func areaExample(_ query: AskQuery) -> String? {
        guard let area = matches(query).lazy.compactMap({ Self.area(of: $0.shownAddress) }).first else { return nil }
        return "“\(noun(query, 0, bare: "places")) in \(area)”"
    }

    /// The neighbourhood or city in "1012 Queen St E, Northgate, ON M4M 1K4": the first part after the street that
    /// has no number in it and isn't a state's initials.
    static func area(of address: String?) -> String? {
        address?.split(whereSeparator: { $0 == "," || $0.isNewline }).dropFirst()
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first { $0.count > 2 && !$0.contains(where: \.isNumber) }
    }

    // MARK: Wording

    func isNear(_ experience: Experience) -> Bool {
        guard let distance = experience.distance(from: here) else { return false }
        // As shown, to one decimal: 2.04 km reads "2 km", so it is within 2 km.
        let radius = Self.nearbyRadius(locale).meters
        let unit = locale.measurementSystem == .metric ? 1000 : radius
        return (distance / unit * 10).rounded() <= (radius / unit * 10).rounded()
    }

    /// 2 km, or 1 mile where the locale uses miles.
    static func nearbyRadius(_ locale: Locale, spelledOut: Bool = false) -> (meters: CLLocationDistance, text: String) {
        guard locale.measurementSystem == .metric else { return (1609.344, "1\u{A0}mile") }
        guard spelledOut else { return (2000, "2\u{A0}km") }
        let text = Measurement(value: 2, unit: UnitLength.kilometers).formatted(.measurement(width: .wide, usage: .asProvided).locale(locale))
        return (2000, unbroken(text))
    }

    /// "sushi restaurants", "places to eat", "things". After "any" it's "films or shows", not "films and shows".
    func noun(_ query: AskQuery, _ count: Int, bare: String = "things", afterAny: Bool = false) -> String {
        let one = count == 1
        let kind: String
        if query.kinds.isEmpty {
            let plural = query.words == nil ? bare : "places"
            kind = one ? String(plural.dropLast()) : plural
        } else if query.kinds.count > 1, query.kinds.allSatisfy(\.isEatery) {
            kind = one ? "place to eat" : "places to eat"
        } else if Set(query.kinds) == [.concert, .film] {
            kind = one ? "show" : "shows"
        } else {
            let names = query.kinds.map { kind in
                one ? kind.singular : afterAny ? kind.plural.replacingOccurrences(of: " and shows", with: " or shows") : kind.plural
            }
            kind = names.formatted(.list(type: one || afterAny ? .or : .and).locale(Locale(identifier: "en_US")))
        }
        return [query.words, kind].compactMap { $0 }.joined(separator: " ")
    }

    private func statusSuffix(_ query: AskQuery) -> String {
        switch query.status {
        case .any: ""
        case .toTry: " still to try"
        case .done: isOnlyFilms(query) ? " you’ve watched" : " you’ve been to"
        }
    }

    private func areaSuffix(_ query: AskQuery) -> String {
        if case .area(let area) = query.place { " in \(area)" } else { "" }
    }

    /// ", 350 m away", or nothing without a distance.
    func away(_ experience: Experience) -> String {
        experience.distance(from: here).map { ", \(Self.unbroken(Experience.distanceText($0, locale: locale, spelledOut: spellsOutUnits))) away" } ?? ""
    }

    /// " The closest is …". Done ones are listed last, so when one of them is closer the sentence says what it means.
    func closestSentence(_ rows: [Experience]) -> String {
        guard let first = rows.first, let distance = first.distance(from: here) else { return "" }
        let isClosest = rows.allSatisfy { ($0.distance(from: here) ?? .infinity) >= distance }
        return " The closest \(isClosest ? "" : "still to try ")is \(first.name)\(away(first))."
    }

    /// "Saturday, December 27"
    private func day(_ experience: Experience) -> String {
        var style = Date.FormatStyle(date: .omitted, time: .omitted, locale: locale, calendar: calendar, timeZone: calendar.timeZone)
        style = style.weekday(.wide).month(.wide).day()
        return Self.unbroken(experience.datedEvent?.formatted(style) ?? "")
    }

    /// Keeps a number on the same line as its unit or month.
    static func unbroken(_ text: String) -> String {
        text.replacing(/(\d) (?=\p{L})|(\p{L}) (?=\d)/) { "\($0.1 ?? $0.2 ?? "")\u{A0}" }
    }
}

/// The suggested questions on Search and after a question exp. can't answer.
enum AskSuggestions {
    static func make(from experiences: [Experience], now: Date = .now, calendar: Calendar = .current) -> [String] {
        let open = experiences.filter { !$0.isDone }
        let counts = Dictionary(grouping: open.filter { $0.category != .other }, by: \.category).mapValues(\.count)
        let top = ExperienceCategory.allCases.filter { counts[$0] != nil }.max { (counts[$0] ?? 0, -AskLexicon.order($0)) < (counts[$1] ?? 0, -AskLexicon.order($1)) }

        var suggestions: [String] = []
        if let top, open.contains(where: { $0.category == top && $0.mapCoordinate != nil }) {
            suggestions.append("Any saved \(top.plural) around here?")
        }
        if open.contains(where: { ($0.datedEvent ?? .distantPast) >= calendar.startOfDay(for: now) }) {
            suggestions.append("What’s on this weekend?")
        }
        if let top { suggestions.append("Show me all my \(top.plural)") }
        return suggestions
    }
}
