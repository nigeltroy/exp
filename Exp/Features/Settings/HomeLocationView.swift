import MapKit
import SwiftUI

/// Settings › Photos › Home. Picks the city exp. searches around when a photo has no location
/// and none can be borrowed from photos taken around the same time.
struct HomeLocationView: View {
    @Environment(Preferences.self) private var preferences
    @Environment(LocationService.self) private var location
    @Environment(\.dismiss) private var dismiss
    @Environment(AppModel.self) private var model

    @State private var search = CitySearch()
    @State private var isLocating = false
    @State private var errorText: String?

    var body: some View {
        List {
            if let home = preferences.homeLocation, search.query.isEmpty {
                Section {
                    HStack(spacing: 12) {
                        Image(systemName: "house.fill")
                            .foregroundStyle(Color.cobalt)
                        Text(home.name)
                            .font(.bodyMedium)
                            .foregroundStyle(Color.ink)
                        Spacer()
                        Image(systemName: "checkmark")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(Color.cobalt)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("home.current")
                    Button("Remove home location", role: .destructive) {
                        preferences.homeLocation = nil
                    }
                    .font(.bodyMedium)
                } header: {
                    SectionHeader("Home")
                }
            }

            Section {
                Button(action: useCurrentLocation) {
                    HStack(spacing: 12) {
                        Image(systemName: "location.fill")
                        Text("Use where I am now")
                        Spacer()
                        if isLocating { ProgressView() }
                    }
                    .font(.bodyMedium)
                    .foregroundStyle(Color.cobalt)
                }
                .disabled(isLocating)
                ForEach(search.results, id: \.self) { completion in
                    Button { pick(completion) } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(completion.title)
                                .font(.bodyMedium)
                                .foregroundStyle(Color.ink)
                            if !completion.subtitle.isEmpty {
                                Text(completion.subtitle)
                                    .font(.captionSmall)
                                    .foregroundStyle(Color.muted)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                }
            } footer: {
                SectionFooter(errorText ?? "Used only for photos with no location, when exp. can't borrow one from photos you took around the same time. It's set once and stays put, even when you travel.")
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(Color.groupedBackground)
        .searchable(text: $search.query, placement: .navigationBarDrawer(displayMode: .always), prompt: "City or neighbourhood")
        .navigationTitle("Home location")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func pick(_ completion: MKLocalSearchCompletion) {
        Task {
            guard let item = try? await MKLocalSearch(request: MKLocalSearch.Request(completion: completion)).start().mapItems.first else {
                errorText = "Couldn't find that place. Try another name."
                return
            }
            let name = [completion.title, completion.subtitle].filter { !$0.isEmpty }.joined(separator: ", ")
            preferences.homeLocation = HomeLocation(
                name: name,
                latitude: item.location.coordinate.latitude,
                longitude: item.location.coordinate.longitude
            )
            Task { await model.placeExperiencesWithoutLocation() }
            dismiss()
        }
    }

    /// One-off: reads the phone's location now and stores it. Later trips don't move it.
    private func useCurrentLocation() {
        isLocating = true
        errorText = nil
        Task {
            defer { isLocating = false }
            if location.access == .notDetermined { _ = await location.requestWhenInUse() }
            guard location.access.isAuthorized else {
                errorText = "Location is off for exp. Search for your city instead, or allow location in iOS Settings."
                return
            }
            location.startUpdating()
            var current = location.lastLocation
            for _ in 0..<20 where current == nil {
                try? await Task.sleep(for: .milliseconds(250))
                current = location.lastLocation
            }
            guard let current else {
                errorText = "Couldn't get your location. Search for your city instead."
                return
            }
            let request = MKReverseGeocodingRequest(location: current)
            let item = try? await request?.mapItems.first
            let name = item?.addressRepresentations?.cityWithContext ?? item?.name ?? "Current location"
            preferences.homeLocation = HomeLocation(
                name: name,
                latitude: current.coordinate.latitude,
                longitude: current.coordinate.longitude
            )
            Task { await model.placeExperiencesWithoutLocation() }
            dismiss()
        }
    }
}

/// Live city suggestions as the person types.
@Observable
final class CitySearch: NSObject, MKLocalSearchCompleterDelegate {
    var query = "" { didSet { completer.queryFragment = query } }
    private(set) var results: [MKLocalSearchCompletion] = []

    @ObservationIgnored private let completer = MKLocalSearchCompleter()

    override init() {
        super.init()
        completer.resultTypes = .address
        completer.delegate = self
    }

    nonisolated func completerDidUpdateResults(_ completer: MKLocalSearchCompleter) {
        let results = completer.results
        MainActor.assumeIsolated { self.results = Array(results.prefix(8)) }
    }

    nonisolated func completer(_ completer: MKLocalSearchCompleter, didFailWithError error: any Error) {
        MainActor.assumeIsolated { self.results = [] }
    }
}
