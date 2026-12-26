import CoreLocation
import Foundation

/// What Siri says and shows. It travels to the snippet as JSON, so the list doesn't depend on exp. still being in memory.
nonisolated struct SiriAnswer: Codable, Equatable, Sendable {
    struct Row: Codable, Equatable, Identifiable, Sendable {
        var id: UUID
        var name: String
        var category: ExperienceCategory
        /// "Restaurant · 350 m"
        var detail: String
    }

    /// Rows in the list. "Show all" leads to the rest.
    static let mostRows = 3

    /// Stands alone, for AirPods: whole units, and no app name, which Siri shows.
    var spoken: String
    var heading: String?
    var rows: [Row] = []
    /// How many there are, listed or not.
    var total = 0
    var showAll: SiriLink?
}

/// Where a tap in Siri's list, or a question Siri can't answer, leads in exp.
nonisolated enum SiriLink: Codable, Equatable, Sendable {
    case experience(UUID)
    /// Search with the question answered. Without Apple Intelligence it searches for `words` instead.
    case question(String, words: String)
    /// The nearest thing to "What's on this week?" without Apple Intelligence.
    case week(question: String)
}

/// Writes Siri's answers from saved experiences, with `AskFinder` doing the finding. No model here.
struct SiriWriter {
    /// Why there's no location.
    enum Missing { case off, unknown }

    private let finder: AskFinder

    init(_ finder: AskFinder) {
        var finder = finder
        finder.spellsOutUnits = true
        self.finder = finder
    }

    // MARK: Find a kind nearby

    func nearby(_ kind: ExperienceCategory, missing: Missing? = nil) -> SiriAnswer {
        let query = AskQuery(kinds: [kind], place: .here)
        let found = finder.matches(query)
        guard !found.isEmpty else { return SiriAnswer(spoken: spoken(finder.reply(to: query).text)) }
        if let missing { return recent(found, query: query, question: "Show me all my \(kind.plural)", words: kind.label, missing: missing) }

        let near = found.filter(finder.isNear)
        guard !near.isEmpty else {
            // The same rows as in Search: the closest three.
            let closest = finder.reply(to: query).rows.compactMap { id in found.first { $0.id == id } }
            return SiriAnswer(spoken: spoken("You have no saved \(kind.plural) nearby.\(finder.closestSentence(closest))"),
                              heading: closest.isEmpty ? nil : "Closest saved \(kind.plural)", rows: rows(closest), total: closest.count)
        }
        let text = near.count == 1 ? "You saved 1 \(kind.singular) nearby: \(near[0].name)\(finder.away(near[0]))."
            : "You saved \(near.count) \(kind.plural) nearby.\(finder.closestSentence(near))"
        return SiriAnswer(spoken: spoken(text), heading: "\(kind.plural.capitalizedFirst) near you", rows: rows(near), total: near.count,
                          showAll: .question("Any saved \(kind.plural) around here?", words: kind.label))
    }

    // MARK: What's on this week

    func thisWeek() -> SiriAnswer {
        let found = finder.matches(AskQuery(dates: .thisWeek)).sorted { ($0.datedEvent ?? .distantFuture) < ($1.datedEvent ?? .distantFuture) }
        guard let first = found.first else { return SiriAnswer(spoken: "Nothing you saved is on this week.") }
        let text = found.count == 1 ? "1 thing you saved is on this week: \(first.name), on \(weekday(first))."
            : "\(found.count) things you saved are on this week. The first is \(first.name), on \(weekday(first))."
        return SiriAnswer(spoken: spoken(text), heading: "On this week", rows: rows(found), total: found.count, showAll: .week(question: "What’s on this week?"))
    }

    // MARK: Ask exp.

    func answer(_ query: AskQuery, question: String, missing: Missing? = nil) -> SiriAnswer {
        let link = SiriLink.question(question, words: question)
        if query.subject == .other { return SiriAnswer(spoken: "You can ask about places, events and films you’ve saved.") }
        if let missing, finder.needsLocation(query) {
            return recent(finder.matches(query), query: query, question: question, words: question, missing: missing)
        }
        let reply = finder.reply(to: query)
        let saved = Dictionary(finder.experiences.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let listed = reply.rows.compactMap { saved[$0] }
        let note = reply.note == AskReply.howToAdd ? nil : reply.note
        return SiriAnswer(spoken: spoken([reply.text, note].compactMap { $0 }.joined(separator: " ")), heading: heading(query, listed),
                          rows: rows(listed), total: listed.count, showAll: link)
    }

    private func heading(_ query: AskQuery, _ listed: [Experience]) -> String? {
        if listed.isEmpty || !query.named.isEmpty || query.subject == .hours { return nil }
        if let dates = query.dates { return "On \(dates.phrase)" }
        return query.kinds.isEmpty && query.words == nil ? "What you saved" : "Your \(finder.noun(query, 0))"
    }

    // MARK: Without a location

    /// The most recently saved, done ones last.
    private func recent(_ found: [Experience], query: AskQuery, question: String, words: String, missing: Missing) -> SiriAnswer {
        let newest = found.sorted { $0.isDone != $1.isDone ? $1.isDone : $0.createdAt > $1.createdAt }
        let reason = missing == .off ? "Location is off" : "Couldn’t get your location"
        let what = found.count == 1 ? "here’s the \(finder.noun(query, 1)) you saved" : "here are the \(finder.noun(query, found.count)) you saved most recently"
        return SiriAnswer(spoken: spoken("\(reason), so \(what)."), heading: "Your \(finder.noun(query, 0))", rows: rows(newest), total: found.count,
                          showAll: .question(question, words: words))
    }

    // MARK: Wording

    private func rows(_ experiences: [Experience]) -> [SiriAnswer.Row] {
        experiences.prefix(SiriAnswer.mostRows).map {
            SiriAnswer.Row(id: $0.id, name: $0.name, category: $0.category, detail: $0.rowDetail(here: finder.here))
        }
    }

    private func weekday(_ experience: Experience) -> String {
        let style = Date.FormatStyle(date: .omitted, time: .omitted, locale: finder.locale, calendar: finder.calendar, timeZone: finder.calendar.timeZone)
        return experience.datedEvent?.formatted(style.weekday(.wide)) ?? ""
    }

    /// Search's sentences name the app in a few places. Siri already shows it.
    private func spoken(_ text: String) -> String {
        text.replacingOccurrences(of: "\u{A0}", with: " ")
            .replacingOccurrences(of: "exp. can’t tell what’s open now, so check the hours before you go.",
                                  with: "These are saved places, not live hours, so check before you go.")
            .replacingOccurrences(of: "exp. doesn’t have hours for", with: "There are no hours saved for")
            .replacingOccurrences(of: "exp. read these from your photo", with: "They were read from your photo")
    }
}

private extension String {
    nonisolated var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}
