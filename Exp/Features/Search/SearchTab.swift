import SwiftUI
import SwiftData

/// Large title "Search"; the field sits at the bottom as iOS 26 does for the search tab.
struct SearchTab: View {
    @Environment(LocationService.self) private var location
    @Environment(Preferences.self) private var preferences
    @Query(sort: \Experience.createdAt, order: .reverse) private var allExperiences: [Experience]

    /// Follows To-do's Past filter.
    private var experiences: [Experience] {
        preferences.showPastEvents ? allExperiences : allExperiences.filter { !$0.isPast() }
    }
    @State private var query = ""

    private var results: [Experience] {
        let terms = query.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !terms.isEmpty else { return [] }
        return experiences.filter { experience in
            let haystack = [experience.name, experience.summary, experience.category.rawValue, experience.category.label, experience.address ?? ""]
                .joined(separator: " ")
            return terms.allSatisfy { haystack.localizedStandardContains($0) }
        }
    }

    var body: some View {
        NavigationStack {
            List(results) { experience in
                NavigationLink(value: experience) {
                    ExperienceRow(experience: experience, here: location.lastLocation)
                }
            }
            .listStyle(.plain)
            .overlay {
                if query.isEmpty {
                    EmptyStateView(
                        systemImage: "magnifyingglass",
                        title: "Search your experiences",
                        message: "Try a name, a kind of place like “furniture”, or a neighbourhood."
                    )
                } else if results.isEmpty {
                    ContentUnavailableView.search(text: query)
                }
            }
            .navigationTitle("Search")
            // Large title in the toolbar row: sits higher than the default large title, which iOS 27 pushes down.
            .toolbarTitleDisplayMode(.inlineLarge)
            .navigationDestination(for: Experience.self) { experience in
                ExperienceDetailView(experience: experience)
            }
        }
        .searchable(text: $query, prompt: "Search experiences")
    }
}
