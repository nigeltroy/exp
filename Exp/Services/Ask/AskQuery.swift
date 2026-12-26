import Foundation

/// What a question asks for, as conditions `AskFinder` can check against saved experiences. The model only fills in
/// an `AskDraft`; `init(draft:…)` keeps what the question really says and fills in what it plainly says.
nonisolated struct AskQuery: Equatable, Sendable {
    enum Subject: Equatable, Sendable {
        case saved
        /// The opening hours of one place.
        case hours
        /// Not about saved things, or asks to change something.
        case other
    }

    enum Place: Equatable, Sendable {
        case anywhere
        /// Around here: needs the location.
        case here
        /// Matches the saved address: "Northgate".
        case area(String)
    }

    enum Status: Equatable, Sendable {
        case any, toTry, done
    }

    var subject: Subject = .saved
    var kinds: [ExperienceCategory] = []
    /// Other words to match, as Search does: "sushi".
    var words: String?
    /// Saved experiences the question names in full.
    var named: [UUID] = []
    var place: Place = .anywhere
    var dates: AskDates?
    var status: Status = .any
    /// Asked what's open now. exp. never says, so the answer adds a note.
    var asksWhatsOpen = false

    var hasConditions: Bool {
        !kinds.isEmpty || words != nil || !named.isEmpty || place != .anywhere || dates != nil || status != .any
    }
}

/// What the model made of a question, before it's checked against the question itself.
nonisolated struct AskDraft: Equatable, Sendable {
    var subject: AskQuery.Subject = .saved
    /// `ExperienceCategory.rawValue`s.
    var kinds: [String] = []
    var words = ""
    var nearMe = false
    var area = ""
    /// "this weekend", "January", or empty.
    var dates = ""
    var status: AskQuery.Status = .any
    /// Only makes sense with the question before it: "what about cafés?"
    var continues = false
}

/// The earlier turn a follow-up builds on.
nonisolated struct AskContext: Equatable, Sendable {
    var question: String
    var query: AskQuery
    /// The experiences the answer listed, first one first.
    var rows: [UUID]
}

extension AskQuery {
    /// Plain words in the question ("restaurants", "near me", "this weekend") win over the model. In English the model's
    /// own idea of near, dates and status is ignored, so an answer is never narrowed by something nobody asked for.
    nonisolated init(draft: AskDraft, question: String, earlier: AskContext? = nil, saved: [(id: UUID, name: String)] = []) {
        self.init()
        let text = AskText(question)

        // Names can hold any word ("Tonight Bar", "Kensington Market"), so an area and a saved name are taken out before
        // the rest is read.
        let area = Self.area(draft.area, in: text, names: saved.map(\.name))
        let areaTokens = area.map { AskText($0).tokens } ?? []
        let outside = text.removing(areaTokens)
        let names = saved.filter { AskText.isDistinctName($0.name) && outside.names(AskText($0.name).tokens) }
        let longest = names.map { AskText($0.name).tokens.count }.max() ?? 0
        let matched = names.filter { AskText($0.name).tokens.count == longest }
        let nameTokens = matched.first.map { AskText($0.name).tokens } ?? []

        let plain = AskLexicon.read(outside.removing(nameTokens))
        // "Restaurants near Juniper Table" asks about restaurants, not about Juniper Table.
        let isAboutTheName = !matched.isEmpty && plain.kinds.isEmpty && area == nil
        if isAboutTheName { named = matched.map(\.id) }

        let trustsModel = !plain.isEnglish
        dates = plain.dates ?? (trustsModel ? AskDates(phrase: draft.dates) : nil)
        status = plain.status ?? (trustsModel ? draft.status : .any)

        if let area {
            place = .area(area)
        } else if plain.isNear || (trustsModel && draft.nearMe) {
            place = .here
        }

        if !isAboutTheName {
            words = Self.grounded(draft.words, in: text, dropping: plain.used.union(areaTokens).union(nameTokens).union(AskText.fillers))
            kinds = plain.kinds
            // "Somewhere to relax": only the model can tell. With words of its own ("sushi"), those decide.
            if kinds.isEmpty && words == nil && draft.subject != .other {
                kinds = draft.kinds.compactMap(ExperienceCategory.init(rawValue:)).filter { $0 != .other }
            }
        }

        var continues = earlier != nil && (plain.continues || (draft.continues && !plain.startsOver))
        subject = Self.subject(draft.subject, plain: plain, query: self, continues: continues)

        if subject == .hours && named.isEmpty {
            let pointsBack = earlier != nil && (continues || plain.pointsBack) && words == nil && kinds.isEmpty
            // The first place listed that's still saved.
            if pointsBack, let listed = earlier?.rows.first(where: { row in saved.contains { $0.id == row } }) {
                named = [listed]
                return
            }
            // "What's open near me?" names no place: list what matches, without saying what's open. Words that match
            // several places are left to `AskFinder`.
            if words == nil || !kinds.isEmpty || place != .anywhere {
                subject = .saved
                asksWhatsOpen = true
                continues = continues || pointsBack
            }
        }
        if subject == .saved, continues, let earlier { inherit(from: earlier.query, anywhere: plain.saysAnywhere) }
        // "Somewhere to eat on Sunday": a restaurant isn't on a date, so the day can't narrow the list.
        if !kinds.isEmpty && kinds.allSatisfy({ !$0.isDated }) { dates = nil }
        // "Any events this weekend?" means anything that's on, a concert or a market too.
        if kinds == [.event] && dates != nil { kinds = [] }
        if subject == .saved, !hasConditions, !asksWhatsOpen, !plain.mentionsSaved { subject = .other }
    }

    /// Earlier conditions stay unless this question replaces them.
    private nonisolated mutating func inherit(from earlier: AskQuery, anywhere: Bool) {
        if kinds.isEmpty && words == nil && named.isEmpty {
            kinds = earlier.kinds
            words = earlier.words
        }
        if place == .anywhere && !anywhere { place = earlier.place }
        if dates == nil { dates = earlier.dates }
        if status == .any { status = earlier.status }
    }

    private nonisolated static func subject(_ model: Subject, plain: AskLexicon.Reading, query: AskQuery, continues: Bool) -> Subject {
        if plain.isCommand { return .other }
        if plain.asksHours || model == .hours { return .hours }
        // The model is sometimes shy: these are about saved things whatever it says.
        if model == .other {
            let plainlySaved = !query.named.isEmpty || (plain.saysSaved && query.hasConditions) || (continues && query.hasConditions)
            return plainlySaved ? .saved : .other
        }
        return .saved
    }

    /// The model's words that are in the question and not already understood as something else.
    private nonisolated static func grounded(_ words: String, in text: AskText, dropping used: Set<String>) -> String? {
        let kept = words.split(whereSeparator: \.isWhitespace).filter { word in
            let tokens = AskText(String(word)).tokens
            return !tokens.isEmpty && tokens.allSatisfy { text.tokens.contains($0) && !used.contains($0) }
        }
        let joined = kept.joined(separator: " ").trimmingCharacters(in: .punctuationCharacters.union(.whitespaces))
        return joined.isEmpty ? nil : joined
    }

    /// The model's area, if the question names it as a place to look in.
    private nonisolated static func area(_ area: String, in text: AskText, names: [String]) -> String? {
        let tokens = AskText(area).tokens
        guard let start = text.index(of: tokens) else { return nil }
        let plain = AskLexicon.read(AskText(tokens: tokens))
        let vague: Set<String> = ["area", "neighbourhood", "neighborhood", "town", "city", "here"]
        guard plain.dates == nil, !plain.isNear, !tokens.allSatisfy({ AskText.fillers.contains($0) || vague.contains($0) }) else { return nil }

        let before = text.tokens[..<start].last { $0 != "the" }
        let saved = names.map { AskText($0).tokens }.filter { !$0.isEmpty }
        // "Kiln Coffee" is a saved place, unless the question looks in it.
        if saved.contains(where: { AskText(tokens: tokens).contains($0) }) && before != "in" { return nil }
        // "Kensington Market" holds a kind, and "Northgate" may be part of "Northgate Diner": they are areas only after
        // a word that says where.
        let isUnclear = !plain.kinds.isEmpty || saved.contains { AskText(tokens: $0).contains(tokens) }
        if isUnclear && !["in", "on", "at", "near", "around", "by"].contains(before) { return nil }
        return area.trimmingCharacters(in: .punctuationCharacters.union(.whitespaces))
    }
}

/// The days a question asks about.
nonisolated enum AskDates: Equatable, Sendable {
    case today, tonight, tomorrow, thisWeek, thisWeekend, nextWeek, nextWeekend, thisMonth, nextMonth
    /// `Calendar` weekday number (Sunday = 1).
    case weekday(Int)
    /// 1 to 12.
    case month(Int)

    static let months = ["january", "february", "march", "april", "may", "june", "july", "august", "september", "october",
                         "november", "december"]
    static let weekdays = ["sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday"]

    /// Reads one of the values the model can give.
    init?(phrase: String) {
        let phrase = phrase.lowercased()
        switch phrase {
        case "today": self = .today
        case "tonight": self = .tonight
        case "tomorrow": self = .tomorrow
        case "this week": self = .thisWeek
        case "this weekend": self = .thisWeekend
        default:
            guard let month = Self.months.firstIndex(of: phrase) else { return nil }
            self = .month(month + 1)
        }
    }

    /// From the first day to the day after the last. The weekend is Saturday and Sunday, and a week runs to Sunday;
    /// neither includes days already gone.
    func days(now: Date, calendar: Calendar) -> Range<Date> {
        let today = calendar.startOfDay(for: now)
        func day(_ offset: Int) -> Date { calendar.date(byAdding: .day, value: offset, to: today) ?? today }
        let weekday = calendar.component(.weekday, from: today)
        /// 0 on a Sunday.
        let toSunday = (8 - weekday) % 7
        switch self {
        case .today, .tonight: return day(0)..<day(1)
        case .tomorrow: return day(1)..<day(2)
        case .thisWeek: return day(0)..<day(toSunday + 1)
        case .thisWeekend: return day(max(0, toSunday - 1))..<day(toSunday + 1)
        case .nextWeek: return day(toSunday + 1)..<day(toSunday + 8)
        case .nextWeekend: return day(toSunday + 6)..<day(toSunday + 8)
        case .thisMonth:
            return today..<(calendar.dateInterval(of: .month, for: today)?.end ?? day(1))
        case .nextMonth:
            let first = calendar.dateInterval(of: .month, for: today)?.end ?? day(1)
            return first..<(calendar.date(byAdding: .month, value: 1, to: first) ?? first)
        case .weekday(let wanted):
            let offset = (wanted - weekday + 7) % 7
            return day(offset)..<day(offset + 1)
        case .month(let month):
            let current = calendar.component(.month, from: today)
            let year = calendar.component(.year, from: today) + (month < current ? 1 : 0)
            let first = calendar.date(from: DateComponents(year: year, month: month, day: 1)) ?? today
            return first..<(calendar.date(byAdding: .month, value: 1, to: first) ?? first)
        }
    }

    func contains(_ date: Date, now: Date, calendar: Calendar) -> Bool {
        guard days(now: now, calendar: calendar).contains(date) else { return false }
        guard self == .tonight else { return true }
        // Midnight means no time was read, so it could be tonight.
        let time = calendar.dateComponents([.hour, .minute], from: date)
        return (time.hour, time.minute) == (0, 0) || (time.hour ?? 0) >= 17
    }

    /// "is on this weekend", "is on in January".
    var phrase: String {
        switch self {
        case .today: "today"
        case .tonight: "tonight"
        case .tomorrow: "tomorrow"
        case .thisWeek: "this week"
        case .thisWeekend: "this weekend"
        case .nextWeek: "next week"
        case .nextWeekend: "next weekend"
        case .thisMonth: "this month"
        case .nextMonth: "next month"
        case .weekday(let day): "this " + Self.weekdays[day - 1].capitalized
        case .month(let month): "in " + Self.months[month - 1].capitalized
        }
    }
}
