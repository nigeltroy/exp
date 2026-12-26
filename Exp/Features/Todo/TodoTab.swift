import SwiftUI
import SwiftData

/// Large title "To-do", filter chips "To try" and "Done", closest first. "Past" (off by default) shows
/// concerts and events whose day has gone by; the Map and Search follow the same setting.
struct TodoTab: View {
    enum Filter: String, CaseIterable, Identifiable {
        case toTry = "To try"
        case done = "Done"
        var id: String { rawValue }
    }

    @Environment(\.modelContext) private var context
    @Environment(LocationService.self) private var location
    @Environment(AppModel.self) private var model
    @Environment(Preferences.self) private var preferences
    @Query(sort: \Experience.createdAt, order: .reverse) private var experiences: [Experience]
    @State private var filter: Filter = .toTry
    @State private var reporting: Experience?

    private var visible: [Experience] {
        let filtered = experiences.filter { $0.isDone == (filter == .done) && (preferences.showPastEvents || !$0.isPast()) }
        guard filter == .toTry, let here = location.lastLocation else { return filtered }
        // Closest first; ones without a location go last, newest first.
        return filtered.sorted { lhs, rhs in
            switch (lhs.distance(from: here), rhs.distance(from: here)) {
            case let (l?, r?): l < r
            case (.some, nil): true
            case (nil, .some): false
            case (nil, nil): lhs.createdAt > rhs.createdAt
            }
        }
    }

    var body: some View {
        NavigationStack(path: Bindable(model).todoPath) {
            List {
                Section {
                    ForEach(visible) { experience in
                        NavigationLink(value: experience) {
                            ExperienceRow(experience: experience, here: location.lastLocation)
                        }
                        .swipeActions(edge: .leading) {
                            Button(experience.isDone ? "To try" : "Done", systemImage: experience.isDone ? "arrow.uturn.backward" : "checkmark") {
                                toggleDone(experience)
                            }
                            .tint(.cobalt)
                        }
                        .contextMenu {
                            Button("Report an issue", systemImage: "flag") { reporting = experience }
                        }
                        .swipeActions(edge: .trailing) {
                            Button("Delete", systemImage: "trash", role: .destructive) {
                                RemovedFindStore().remember(experience.removedFind)  // A rescan won't bring it back.
                                context.delete(experience)
                                save()
                            }
                        }
                    }
                } header: {
                    filterBar
                }
            }
            .listStyle(.plain)
            .overlay {
                if visible.isEmpty {
                    emptyState
                        .padding(.top, 60)
                }
            }
            .navigationTitle("To-do")
            // Large title in the toolbar row: sits higher than the default large title, which iOS 27 pushes down.
            .toolbarTitleDisplayMode(.inlineLarge)
            .navigationDestination(for: Experience.self) { experience in
                ExperienceDetailView(experience: experience)
            }
            .sheet(item: $reporting) { experience in
                ReportSheet(experience: experience)
            }
        }
        .tabTitleDrop(background: .white)
    }

    private var filterBar: some View {
        HStack(spacing: 8) {
            ForEach(Filter.allCases) { option in
                FilterChip(title: option.rawValue, isSelected: filter == option) {
                    withAnimation(.snappy) { filter = option }
                }
            }
            Spacer()
            FilterChip(title: "Past", systemImage: "clock.arrow.circlepath", isSelected: preferences.showPastEvents) {
                withAnimation(.snappy) { preferences.showPastEvents.toggle() }
            }
            .accessibilityIdentifier("todo.showPast")
            .accessibilityHint("Shows concerts and events that have already happened, on every tab")
        }
        .textCase(nil)
        .listRowInsets(EdgeInsets(top: 0, leading: 20, bottom: 8, trailing: 20))
    }

    @ViewBuilder
    private var emptyState: some View {
        switch filter {
        case .toTry:
            EmptyStateView(
                systemImage: "checklist",
                title: "Nothing to try yet",
                message: "Experiences exp. finds are listed here, closest first. Tick one off once you've been."
            )
        case .done:
            EmptyStateView(
                systemImage: "checkmark",
                title: "Nothing done yet",
                message: "Swipe right on an experience once you've been."
            )
        }
    }

    private func toggleDone(_ experience: Experience) {
        withAnimation {
            experience.isDone.toggle()
            experience.doneAt = experience.isDone ? .now : nil
        }
        save()
    }

    private func save() {
        try? context.save()
        Task { await model.refreshPlans() }
    }
}
