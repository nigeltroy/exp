import SwiftUI
import SwiftData

/// Large title "Search"; the field sits at the bottom, as iOS does for the search tab. With Apple Intelligence the same
/// field also asks questions, and the answers replace the list until the chat is closed.
struct SearchTab: View {
    @Environment(AppModel.self) private var model
    @Environment(LocationService.self) private var location
    @Environment(Preferences.self) private var preferences
    @Environment(\.scenePhase) private var scenePhase
    @Query(sort: \Experience.createdAt, order: .reverse) private var allExperiences: [Experience]

    /// Follows To-do's Past filter.
    private var experiences: [Experience] {
        preferences.showPastEvents ? allExperiences : allExperiences.filter { !$0.isPast() }
    }
    @State private var query = ""
    @State private var isSearching = false
    @State private var path: [Experience] = []
    @State private var availability = AskAvailability.current

    private var chat: AskChat { model.ask }

    private var canAsk: Bool { availability == .available && !allExperiences.isEmpty }

    private var hasQuery: Bool { query.contains { !$0.isWhitespace } }

    private var results: [Experience] {
        guard hasQuery else { return [] }
        return experiences.filter { $0.matches(query: query) }
    }

    private var prompt: String {
        if chat.isOpen { return "Ask a follow-up" }
        return canAsk ? "Search or ask" : "Search experiences"
    }

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if chat.isOpen {
                    AskChatView(chat: chat, experiences: allExperiences, ask: ask)
                } else {
                    searchList
                }
            }
            .navigationTitle(chat.isOpen ? "Ask exp." : "Search")
            // Large title in the toolbar row: sits higher than the default large title, which iOS 27 pushes down.
            .toolbarTitleDisplayMode(chat.isOpen ? .inline : .inlineLarge)
            .toolbar {
                if chat.isOpen {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("Close", systemImage: "xmark", action: closeChat)
                            .tint(Color.ink)
                            .accessibilityIdentifier("ask.close")
                    }
                }
            }
            .navigationDestination(for: Experience.self) { experience in
                ExperienceDetailView(experience: experience)
            }
        }
        // Always: otherwise the field scrolls away with a long answer, and with it the way to ask a follow-up.
        .searchable(text: $query, isPresented: $isSearching, placement: .navigationBarDrawer(displayMode: .always), prompt: prompt)
        // The chat's title and close button stay while a follow-up is typed.
        .searchPresentationToolbarBehavior(chat.isOpen ? .avoidHidingContent : .automatic)
        .onSubmit(of: .search, submit)
        .onAppear { availability = .current }
        .onChange(of: model.searchLink, initial: true) { _, link in
            guard let link else { return }
            model.searchLink = nil
            open(link)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { availability = .current }
        }
    }

    // MARK: Search

    private var searchList: some View {
        let results = results
        return List {
            ForEach(results) { experience in
                NavigationLink(value: experience) {
                    ExperienceRow(experience: experience, here: location.lastLocation)
                }
            }
            if canAsk && hasQuery {
                Button { ask(query) } label: {
                    AskRow(query: query.trimmingCharacters(in: .whitespacesAndNewlines))
                }
                .accessibilityIdentifier("search.ask")
            }
        }
        .listStyle(.plain)
        .overlay {
            if query.isEmpty {
                idle
            } else if results.isEmpty && !(canAsk && isLikelyQuestion) {
                ContentUnavailableView.search(text: query)
                    // Taps reach the Ask row above it.
                    .allowsHitTesting(false)
            }
        }
    }

    /// Three words or more: "No results" would be beside the point.
    private var isLikelyQuestion: Bool { query.split(whereSeparator: \.isWhitespace).count >= 3 }

    /// Scrolls only when large text makes it taller than the screen.
    private var idle: some View {
        ScrollView {
            VStack(spacing: 0) {
                if canAsk {
                    EmptyStateView(
                        systemImage: "magnifyingglass",
                        title: "Search or ask",
                        message: "Type a name or a kind of place, or ask a question about what you’ve saved."
                    )
                    VStack(spacing: 8) {
                        ForEach(AskSuggestions.make(from: experiences), id: \.self) { question in
                            AskSuggestionButton(question: question) { ask(question) }
                        }
                    }
                    .padding(.top, 24)
                    .padding(.horizontal, 20)
                } else {
                    EmptyStateView(
                        systemImage: "magnifyingglass",
                        title: "Search your experiences",
                        message: "Try a name, a kind of place like “furniture”, or a neighbourhood."
                    )
                    if let note = availability.note {
                        AskUnavailableNote(text: note)
                            .padding(.top, 28)
                    }
                }
            }
            .padding(.vertical, 16)
            .frame(maxWidth: .infinity)
        }
        .defaultScrollAnchor(.center, for: .alignment)
        .scrollBounceBehavior(.basedOnSize)
    }

    // MARK: Asking

    /// Return. In the chat it asks. In Search it asks only when no word matches; otherwise it just closes the keyboard.
    private func submit() {
        if chat.isOpen || (canAsk && results.isEmpty) { ask(query) }
    }

    /// While an answer is on its way nothing is asked, and what's typed stays.
    private func ask(_ question: String) {
        guard chat.ask(question) else { return }
        query = ""
        isSearching = false
    }

    /// From Siri. A question starts a new chat: in an open one it would read as a follow-up.
    private func open(_ link: SiriLink) {
        availability = .current
        switch link {
        case .experience(let id):
            // Back leads to the chat, if one is open.
            guard let experience = allExperiences.first(where: { $0.id == id }) else { return }
            isSearching = false
            path = [experience]
        case .question(let question, let words):
            path = []
            closeChat()
            if canAsk { ask(question) } else { query = words }
        case .week(let question):
            path = []
            closeChat()
            if canAsk { ask(question) }
        }
    }

    private func closeChat() {
        chat.close()
        query = ""
        isSearching = false
    }
}
