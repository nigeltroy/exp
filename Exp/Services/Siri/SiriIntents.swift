import AppIntents
import Foundation
import SwiftUI

/// The kinds Siri can find nearby. Not films, which have no place, nor Other. The titles are `ExperienceCategory.plural`,
/// written out because Xcode reads them from the source; a test keeps the two the same.
nonisolated enum SiriKind: String, AppEnum {
    case restaurant, cafe, bakery, bar, shop, clothing, jewelry, furniture, beauty, market, concert, event, culture, stay, outdoors, activity

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Kind"

    static let caseDisplayRepresentations: [SiriKind: DisplayRepresentation] = [
        .restaurant: DisplayRepresentation(title: "restaurants", synonyms: ["restaurant"]),
        .cafe: DisplayRepresentation(title: "cafés", synonyms: ["café", "coffee", "coffee shops", "coffee shop"]),
        .bakery: DisplayRepresentation(title: "bakeries", synonyms: ["bakery", "dessert", "desserts", "patisseries", "pastries", "ice cream", "gelato", "cake"]),
        .bar: DisplayRepresentation(title: "bars", synonyms: ["bar", "pubs", "pub", "wine bars", "cocktail bars"]),
        .shop: DisplayRepresentation(title: "shops", synonyms: ["shop", "stores", "store"]),
        .clothing: DisplayRepresentation(title: "clothing shops", synonyms: ["clothing", "clothes", "clothes shops", "clothing stores"]),
        .jewelry: DisplayRepresentation(title: "jewelry shops", synonyms: ["jewelry", "jewellery", "jewellery shops", "jewelry stores"]),
        .furniture: DisplayRepresentation(title: "furniture shops", synonyms: ["furniture", "furniture stores"]),
        .beauty: DisplayRepresentation(title: "beauty and wellness places", synonyms: ["beauty", "wellness", "spas", "spa", "saunas", "sauna", "bathhouses"]),
        .market: DisplayRepresentation(title: "markets", synonyms: ["market"]),
        .concert: DisplayRepresentation(title: "concerts and shows", synonyms: ["concerts", "concert", "gigs", "live music", "theatre", "comedy", "dance"]),
        .event: DisplayRepresentation(title: "events", synonyms: ["event"]),
        .culture: DisplayRepresentation(title: "culture spots", synonyms: ["culture", "museums", "museum", "galleries", "gallery", "exhibitions", "landmarks", "libraries", "architecture"]),
        .stay: DisplayRepresentation(title: "places to stay", synonyms: ["hotels", "hotel", "hostels", "guesthouses", "cabins"]),
        .outdoors: DisplayRepresentation(title: "outdoor spots", synonyms: ["outdoors", "parks", "park", "hikes", "trails", "beaches"]),
        .activity: DisplayRepresentation(title: "activities", synonyms: ["activity", "things to do"])
    ]

    var category: ExperienceCategory { ExperienceCategory(rawValue: rawValue) ?? .other }
}

// MARK: The three shortcuts

/// Saved places are personal and Siri speaks aloud, so all three need an unlocked iPhone.
nonisolated struct FindNearbyIntent: AppIntent {
    static let title: LocalizedStringResource = "Find a kind nearby"
    static let description = IntentDescription("Finds the places you saved of one kind, closest first.")
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication

    @Parameter(title: "Kind", requestValueDialog: "What do you want to find?")
    var kind: SiriKind

    @Dependency private var model: AppModel

    static var parameterSummary: some ParameterSummary { Summary("Find \(\.$kind) nearby") }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog & ShowsSnippetIntent {
        let answer = await model.siri.nearby(kind.category)
        return .result(dialog: answer.dialog, snippetIntent: SiriListIntent(answer))
    }
}

nonisolated struct AskIntent: AppIntent {
    static let title: LocalizedStringResource = "Ask exp."
    static let description = IntentDescription("Answers a question about what you’ve saved.")
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication
    /// In the foreground only when Siri can't answer.
    static let supportedModes: IntentModes = [.background, .foreground(.dynamic)]

    @Parameter(title: "Question", requestValueDialog: "What do you want to find?")
    var question: String

    @Dependency private var model: AppModel

    static var parameterSummary: some ParameterSummary { Summary("Ask \(\.$question)") }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog & ShowsSnippetIntent {
        if let answer = await model.siri.answer(question) {
            return .result(dialog: answer.dialog, snippetIntent: SiriListIntent(answer))
        }
        try await continueInForeground(alwaysConfirm: false)
        model.open(.question(question, words: question))
        let handOver = SiriAnswer(spoken: "Here’s Search.")
        return .result(dialog: handOver.dialog, snippetIntent: SiriListIntent(handOver))
    }
}

nonisolated struct ThisWeekIntent: AppIntent {
    static let title: LocalizedStringResource = "What’s on this week"
    static let description = IntentDescription("Lists the events you saved that are on this week.")
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication

    @Dependency private var model: AppModel

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog & ShowsSnippetIntent {
        let answer = model.siri.thisWeek()
        return .result(dialog: answer.dialog, snippetIntent: SiriListIntent(answer))
    }
}

nonisolated struct ExpShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: FindNearbyIntent(),
            phrases: ["Find \(\.$kind) in \(.applicationName)", "Any \(\.$kind) near me in \(.applicationName)"],
            shortTitle: "Find a kind nearby",
            systemImageName: "mappin.and.ellipse"
        )
        AppShortcut(
            intent: AskIntent(),
            phrases: ["Ask \(.applicationName)", "Ask \(.applicationName) a question"],
            shortTitle: "Ask exp.",
            systemImageName: "sparkle"
        )
        AppShortcut(
            intent: ThisWeekIntent(),
            phrases: ["What’s on this week in \(.applicationName)"],
            shortTitle: "What’s on this week",
            systemImageName: "calendar"
        )
    }
}

// MARK: The list and its taps

/// Draws the list under Siri's answer. Buttons only work in a snippet that comes from an intent of its own, which iOS may
/// run again at any time.
nonisolated struct SiriListIntent: SnippetIntent {
    static let title: LocalizedStringResource = "Saved in exp."
    static let isDiscoverable = false

    /// A `SiriAnswer` as JSON.
    @Parameter(title: "Answer")
    var answer: String

    init() {}

    init(_ answer: SiriAnswer) {
        self.answer = (try? JSONEncoder().encode(answer)).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }

    @MainActor
    func perform() async throws -> some IntentResult & ShowsSnippetView {
        .result(view: SiriListView(answer: try? JSONDecoder().decode(SiriAnswer.self, from: Data(answer.utf8))))
    }
}

/// A tap on a row or on "Show all".
nonisolated struct OpenFromSiriIntent: AppIntent {
    static let title: LocalizedStringResource = "Open in exp."
    static let isDiscoverable = false
    static let supportedModes: IntentModes = .foreground

    /// A `SiriLink` as JSON.
    @Parameter(title: "Link")
    var link: String

    @Dependency private var model: AppModel

    init() {}

    init(_ link: SiriLink) {
        self.link = (try? JSONEncoder().encode(link)).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        if let link = try? JSONDecoder().decode(SiriLink.self, from: Data(link.utf8)) { model.open(link) }
        return .result()
    }
}

private extension SiriAnswer {
    nonisolated var dialog: IntentDialog { IntentDialog("\(spoken)") }
}
