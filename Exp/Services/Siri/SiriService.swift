import CoreLocation
import Foundation

/// Answers Siri's three shortcuts. The saved set, the finding and the model are the ones Search uses. It never brings up
/// the location prompt.
@MainActor
final class SiriService {
    private let interpreter: any AskInterpreter
    private let availability: () -> AskAvailability
    private let location: AskChat.Location
    private let experiences: () -> [Experience]
    private let hiddenPast: () -> [Experience]
    /// Siri gives an intent about 30 seconds in all, and nobody waits that long.
    private let modelPatience: Duration

    init(interpreter: any AskInterpreter, availability: @escaping () -> AskAvailability = { .current }, location: AskChat.Location,
         modelPatience: Duration = .seconds(10), hiddenPast: @escaping () -> [Experience] = { [] }, experiences: @escaping () -> [Experience]) {
        self.interpreter = interpreter
        self.availability = availability
        self.location = location
        self.modelPatience = modelPatience
        self.hiddenPast = hiddenPast
        self.experiences = experiences
    }

    func nearby(_ kind: ExperienceCategory) async -> SiriAnswer {
        await answer(needsLocation: finder().needsLocation(AskQuery(kinds: [kind], place: .here))) { $0.nearby(kind, missing: $1) }
    }

    func thisWeek() -> SiriAnswer { SiriWriter(finder()).thisWeek() }

    /// Nil when the question has to be answered in the app: no model, or it took too long or failed.
    func answer(_ question: String) async -> SiriAnswer? {
        guard availability() == .available, let draft = await draft(for: question) else { return nil }
        let query = AskQuery(draft: draft, question: question, saved: experiences().map { ($0.id, $0.name) })
        return await answer(needsLocation: finder().needsLocation(query)) { $0.answer(query, question: question, missing: $1) }
    }

    private func answer(needsLocation: Bool, _ write: (SiriWriter, SiriWriter.Missing?) -> SiriAnswer) async -> SiriAnswer {
        guard needsLocation else { return write(SiriWriter(finder()), nil) }
        switch location.access() {
        case .denied: return write(SiriWriter(finder()), .off)
        case .notDetermined: return write(SiriWriter(finder()), .unknown)
        case .whenInUse, .always: break
        }
        guard let here = await location.fix() else { return write(SiriWriter(finder()), .unknown) }
        return write(SiriWriter(finder(here: here)), nil)
    }

    private func finder(here: CLLocation? = nil) -> AskFinder {
        AskFinder(experiences: experiences(), hiddenPast: hiddenPast(), here: here ?? location.current())
    }

    private func draft(for question: String) async -> AskDraft? {
        let (interpreter, patience) = (interpreter, modelPatience)
        return await withTaskGroup(of: AskDraft?.self) { group in
            group.addTask { try? await interpreter.draft(for: question, after: nil) }
            group.addTask {
                try? await Task.sleep(for: patience)
                return nil
            }
            defer { group.cancelAll() }
            return await group.next() ?? nil
        }
    }
}
