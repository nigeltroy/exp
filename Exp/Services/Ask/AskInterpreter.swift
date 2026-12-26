import Foundation
import FoundationModels

/// Turns a question into an `AskDraft`. It is given only the questions, never saved experiences, so text read from a
/// photo can't instruct the model.
nonisolated protocol AskInterpreter: Sendable {
    func draft(for question: String, after earlier: String?) async throws -> AskDraft
}

/// Whether Search can answer questions: Apple's on-device model, whichever provider reads photos.
nonisolated enum AskAvailability: Equatable, Sendable {
    case available
    /// Apple Intelligence is turned off.
    case off
    case downloading
    /// This iPhone can't run it.
    case unavailable

    static var current: AskAvailability {
        #if DEBUG
        switch UserDefaults.standard.string(forKey: "uitest.ask") {
        case "available": return .available
        case "off": return .off
        case "downloading": return .downloading
        case "unavailable": return .unavailable
        default: break
        }
        #endif
        return AskAvailability(SystemLanguageModel.default.availability)
    }

    init(_ availability: SystemLanguageModel.Availability) {
        switch availability {
        case .available: self = .available
        case .unavailable(.appleIntelligenceNotEnabled): self = .off
        case .unavailable(.modelNotReady): self = .downloading
        case .unavailable: self = .unavailable
        }
    }

    /// The note under Search's empty state.
    var note: String? {
        switch self {
        case .off: "To ask questions here, turn on Apple Intelligence in iOS Settings."
        case .downloading: "You can ask questions here once Apple Intelligence finishes downloading."
        case .available, .unavailable: nil
        }
    }
}

/// The values the model picks from. Outside `GeneratedAsk`, because its macros can't refer to the type they build.
nonisolated enum AskChoices {
    static let kinds = ExperienceCategory.allCases.filter { $0 != .other }.map(\.rawValue)
    static let dates = ["none", "today", "tonight", "tomorrow", "this week", "this weekend"] + AskDates.months.map(\.capitalized)
}

/// Guided-generation schema for one question.
@Generable(description: "What a question about someone's saved places, events and films asks for")
nonisolated struct GeneratedAsk {
    @Guide(description: "saved: asks which places, events or films they saved. hours: asks when one place opens or closes. other: anything else, such as the weather, general knowledge, or a request to change or delete something",
           .anyOf(["saved", "hours", "other"]))
    var about: String

    @Guide(description: "The kinds asked for. Empty if no kind is asked for", .maximumCount(4), .element(.anyOf(AskChoices.kinds)))
    var kinds: [String]

    @Guide(description: "A dish, style or name to look for, copied from the question, e.g. sushi. Otherwise an empty string")
    var words: String

    @Guide(description: "True only if the question asks for things close to where the person is now")
    var nearMe: Bool

    @Guide(description: "The street, neighbourhood or city named in the question, copied from it. Otherwise an empty string")
    var area: String

    @Guide(description: "The days asked about, or none", .anyOf(AskChoices.dates))
    var dates: String

    @Guide(description: "toTry: only ones they haven't been to. done: only ones they have been to. Otherwise any", .anyOf(["any", "toTry", "done"]))
    var status: String

    @Guide(description: "True only if the question makes no sense without the earlier question, e.g. What about cafés?")
    var continues: Bool
}

nonisolated struct AppleAskInterpreter: AskInterpreter {
    static let instructions = """
    A person keeps a list of places, events and films they want to try. You turn their question about that list into \
    search conditions. You can't see the list and you never answer the question.
    Copy names, dishes and areas exactly as the person wrote them. Fill in only what the question says.
    Examples:
    "Any saved restaurants around here?": about saved, kinds restaurant, nearMe true.
    "Do I have any sushi places in Northgate?": about saved, no kinds, words sushi, area Northgate.
    "Somewhere to relax": about saved, kinds beauty.
    "What's on this weekend?": about saved, dates this weekend.
    "Is Juniper Table open late?": about hours, words Juniper Table.
    "What's the weather tomorrow?": about other.
    "Delete the last one": about other.
    """

    /// A new session for each question, so a long chat never outgrows the model.
    func draft(for question: String, after earlier: String?) async throws -> AskDraft {
        let session = LanguageModelSession(instructions: Self.instructions)
        let prompt = (earlier.map { "Earlier question: \($0)\n" } ?? "") + "Question: \(question)"
        let answer = try await session.respond(to: prompt, generating: GeneratedAsk.self, options: GenerationOptions(samplingMode: .greedy)).content
        return AskDraft(
            subject: answer.about == "hours" ? .hours : answer.about == "other" ? .other : .saved,
            kinds: answer.kinds,
            words: answer.words,
            nearMe: answer.nearMe,
            area: answer.area,
            dates: answer.dates,
            status: answer.status == "toTry" ? .toTry : answer.status == "done" ? .done : .any,
            continues: answer.continues
        )
    }
}

#if DEBUG
/// UI tests (`-uitest.ask available`): stands in for the model, which simulators on CI don't have. Everything else is
/// the real thing. "Crash test" fails, like a question the model refuses.
nonisolated struct ScriptedAskInterpreter: AskInterpreter {
    func draft(for question: String, after earlier: String?) async throws -> AskDraft {
        // Long enough to see the thinking line.
        let seconds = UserDefaults.standard.double(forKey: "uitest.askSeconds")
        if seconds > 0 { try await Task.sleep(for: .seconds(seconds)) }
        let text = AskText(question)
        if text.contains("crash test") { throw CocoaError(.featureUnsupported) }
        var draft = AskDraft()
        if text.contains("weather") { draft.subject = .other }
        if text.contains("sushi") { draft.words = "sushi" }
        if text.contains("northgate") { draft.area = "Northgate" }
        return draft
    }
}
#endif
