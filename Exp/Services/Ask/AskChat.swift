import CoreLocation
import Foundation
import Observation
import SwiftUI

/// The chat in Search. It lives in memory only: closing it or quitting the app ends it, and nothing is logged.
@Observable
final class AskChat {
    struct Turn: Identifiable {
        let id = UUID()
        let question: String
        /// Nil until the question is understood.
        var query: AskQuery?
        /// Nil while the answer is on its way.
        var reply: AskReply?
        /// Where it was answered: the rows keep the distances the sentence gives.
        var here: CLLocation?
        /// "Show all" was tapped.
        var showsAllRows = false
    }

    /// What the chat needs from `LocationService`.
    struct Location {
        var access: () -> LocationAccess
        var current: () -> CLLocation?
        var start: () -> Void
        var request: () async -> LocationAccess
        /// How long to wait for a first fix.
        var patience: Duration = .seconds(5)
    }

    private(set) var turns: [Turn] = []
    var isOpen: Bool { !turns.isEmpty }
    var isThinking: Bool { turns.last.map { $0.reply == nil } ?? false }

    @ObservationIgnored private let interpreter: any AskInterpreter
    @ObservationIgnored private let location: Location
    /// The set Search shows, read again for every answer.
    @ObservationIgnored private let experiences: () -> [Experience]
    @ObservationIgnored private let hiddenPast: () -> [Experience]
    @ObservationIgnored private var work: Task<Void, Never>?

    init(interpreter: any AskInterpreter, location: Location, hiddenPast: @escaping () -> [Experience] = { [] },
         experiences: @escaping () -> [Experience]) {
        self.interpreter = interpreter
        self.location = location
        self.hiddenPast = hiddenPast
        self.experiences = experiences
    }

    /// Asks a question. Ignored, returning false, while an answer is on its way.
    @discardableResult
    func ask(_ question: String) -> Bool {
        let question = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty, !isThinking else { return false }
        turns.append(Turn(question: question))
        answerLastTurn()
        return true
    }

    /// The button in the newest answer. "Open iOS Settings" is the view's.
    func perform(_ action: AskReply.Action) {
        guard !turns.isEmpty, !isThinking else { return }
        switch action {
        case .tryAgain:
            answerLastTurn()
        case .useMyLocation:
            answerLastTurn(asksPermission: true)
        case .openSettings:
            break
        }
    }

    func showAllRows(in turn: Turn.ID) {
        guard let index = turns.firstIndex(where: { $0.id == turn }) else { return }
        turns[index].showsAllRows = true
    }

    func close() {
        work?.cancel()
        work = nil
        turns = []
    }

    /// Waits for the answer on its way. For tests.
    func finish() async { await work?.value }

    // MARK: Answering

    private func answerLastTurn(asksPermission: Bool = false) {
        guard let index = turns.indices.last else { return }
        let id = turns[index].id
        turns[index].reply = nil
        work = Task {
            if asksPermission { _ = await location.request() }
            let reply: AskReply
            do {
                reply = try await answer(id)
            } catch {
                reply = AskFinder.failure
            }
            // Closed meanwhile: nothing to show or say.
            guard !Task.isCancelled, let index = turns.firstIndex(where: { $0.id == id }) else { return }
            withAnimation(.snappy) { turns[index].reply = reply }
            AccessibilityNotification.Announcement(reply.text).post()
        }
    }

    private func answer(_ id: Turn.ID) async throws -> AskReply {
        let query = try await understand(id)
        let finder = finder(for: id, here: location.current())
        guard finder.needsLocation(query) else { return finder.reply(to: query) }

        switch location.access() {
        case .notDetermined: return finder.needsPermission(query)
        case .denied: return finder.locationOff(query)
        case .whenInUse, .always: break
        }
        guard let here = await location.fix() else { return finder.noFix(query) }
        // The wait can outlast a change to what's saved.
        return self.finder(for: id, here: here).reply(to: query)
    }

    private func finder(for id: Turn.ID, here: CLLocation?) -> AskFinder {
        if let index = turns.firstIndex(where: { $0.id == id }) { turns[index].here = here }
        return AskFinder(experiences: experiences(), hiddenPast: hiddenPast(), here: here)
    }

    /// What the turn asks, from the model the first time and remembered for "Try again" and "Use my location".
    private func understand(_ id: Turn.ID) async throws -> AskQuery {
        guard let index = turns.firstIndex(where: { $0.id == id }) else { throw CancellationError() }
        if let query = turns[index].query { return query }
        let question = turns[index].question
        // The last turn that was about saved things: a stray question in between doesn't break a follow-up.
        let earlier = turns[..<index].last { $0.query.map { $0.subject != .other } ?? false }
            .flatMap { turn in turn.query.map { AskContext(question: turn.question, query: $0, rows: turn.reply?.rows ?? []) } }
        let draft = try await interpreter.draft(for: question, after: earlier?.question)
        try Task.checkCancellation()
        let query = AskQuery(draft: draft, question: question, earlier: earlier, saved: experiences().map { ($0.id, $0.name) })
        if let index = turns.firstIndex(where: { $0.id == id }) { turns[index].query = query }
        return query
    }
}

extension AskChat.Location {
    /// Where the iPhone is, waiting a while for a first fix. Never asks for permission.
    func fix() async -> CLLocation? {
        if let here = current() { return here }
        start()
        let deadline = ContinuousClock.now + patience
        while ContinuousClock.now < deadline, !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(100))
            if let here = current() { return here }
        }
        return nil
    }
}

extension AskChat.Location {
    init(_ service: LocationService) {
        self.init(
            access: { service.access },
            current: { service.access.isAuthorized ? service.lastLocation : nil },
            start: { service.startUpdating() },
            request: { await service.requestWhenInUse() }
        )
    }
}
