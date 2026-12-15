import ExpCore
import Foundation
import MapKit
import Observation
import SwiftUI

@Observable
@MainActor
final class ExperienceMapViewModel {
    private let repository: ExperienceRepository
    private let searchEngine: ExperienceSearchEngine
    private let referenceDateProvider: () -> Date

    var allExperiences: [Experience] = []
    var searchText: String = ""
    var selectedLens: ExperienceLens = .all
    var selectedCategory: ExperienceCategory?
    var onlyOpenNow: Bool = false
    var selectedExperience: Experience?
    var userCoordinate: GeoCoordinate?
    var cameraPosition: MapCameraPosition = .automatic
    var isLoading: Bool = false
    var errorMessage: String?

    init(
        repository: ExperienceRepository,
        searchEngine: ExperienceSearchEngine = ExperienceSearchEngine(),
        userCoordinate: GeoCoordinate? = GeoCoordinate(latitude: 49.2815, longitude: -123.1180),
        referenceDateProvider: @escaping () -> Date = { Date() }
    ) {
        self.repository = repository
        self.searchEngine = searchEngine
        self.userCoordinate = userCoordinate
        self.referenceDateProvider = referenceDateProvider
    }

    var matches: [SearchMatch] {
        let categories: Set<ExperienceCategory> = selectedCategory.map { [$0] } ?? []
        let query = SearchQuery(
            text: searchText,
            lens: selectedLens,
            categories: categories,
            onlyOpenNow: onlyOpenNow,
            onlyActive: true,
            userLocation: userCoordinate,
            referenceDate: referenceDateProvider()
        )
        return searchEngine.search(allExperiences, query: query)
    }

    var mapPins: [SearchMatch] {
        matches.filter { $0.experience.hasPhysicalLocation }
    }

    var onlineMatches: [SearchMatch] {
        matches.filter { !$0.experience.hasPhysicalLocation || $0.experience.kind == .onlineItem }
    }

    var activeFilterCount: Int {
        var count = 0
        if selectedLens != .all { count += 1 }
        if selectedCategory != nil { count += 1 }
        if onlyOpenNow { count += 1 }
        if !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { count += 1 }
        return count
    }

    func load(seedIfEmpty: Bool = false) async {
        isLoading = true
        defer { isLoading = false }
        do {
            var loaded = try await repository.fetchAll()
            if loaded.isEmpty && seedIfEmpty {
                let fixtures = SampleExperienceFixtures.sampleSet(referenceDate: referenceDateProvider())
                for item in fixtures {
                    try await repository.upsert(item)
                }
                loaded = try await repository.fetchAll()
            }
            allExperiences = loaded
            focusOnAllPins()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func select(_ experience: Experience) {
        selectedExperience = experience
        if let location = experience.location {
            focus(on: location.coordinate)
        }
    }

    func clearSelection() {
        selectedExperience = nil
    }

    func applyKeywordFilter(_ keyword: String) {
        selectedExperience = nil
        selectedLens = .all
        selectedCategory = nil
        searchText = keyword
        focusOnAllPins()
    }

    func clearFilters() {
        searchText = ""
        selectedLens = .all
        selectedCategory = nil
        onlyOpenNow = false
        focusOnAllPins()
    }

    func toggleCategory(_ category: ExperienceCategory) {
        selectedCategory = selectedCategory == category ? nil : category
    }

    func focus(on coordinate: GeoCoordinate) {
        // Offset center south so the selected marker sits in the open viewport above the bottom sheet.
        let span = MKCoordinateSpan(latitudeDelta: 0.016, longitudeDelta: 0.016)
        let center = CLLocationCoordinate2D(
            latitude: coordinate.latitude - 0.0036,
            longitude: coordinate.longitude
        )
        cameraPosition = .region(MKCoordinateRegion(center: center, span: span))
    }

    func focusOnAllPins() {
        let coords = mapPins.compactMap { $0.experience.location?.coordinate }
        guard !coords.isEmpty else {
            if let userCoordinate {
                let center = CLLocationCoordinate2D(latitude: userCoordinate.latitude, longitude: userCoordinate.longitude)
                let span = MKCoordinateSpan(latitudeDelta: 0.04, longitudeDelta: 0.04)
                cameraPosition = .region(MKCoordinateRegion(center: center, span: span))
            }
            return
        }

        let minLat = coords.map(\.latitude).min() ?? 0
        let maxLat = coords.map(\.latitude).max() ?? 0
        let minLon = coords.map(\.longitude).min() ?? 0
        let maxLon = coords.map(\.longitude).max() ?? 0

        let latDelta = max(0.036, (maxLat - minLat) * 2.8)
        let lonDelta = max(0.032, (maxLon - minLon) * 2.2)
        let center = CLLocationCoordinate2D(
            latitude: (minLat + maxLat) / 2.0 - latDelta * 0.16,
            longitude: (minLon + maxLon) / 2.0
        )
        cameraPosition = .region(
            MKCoordinateRegion(center: center, span: MKCoordinateSpan(latitudeDelta: latDelta, longitudeDelta: lonDelta))
        )
    }

    func upsert(_ experience: Experience) async {
        do {
            try await repository.upsert(experience)
            allExperiences = try await repository.fetchAll()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func updateStatus(for experience: Experience, to status: ExperienceStatus) async {
        do {
            try await repository.updateStatus(id: experience.id, status: status, updatedAt: referenceDateProvider())
            allExperiences = try await repository.fetchAll()
            if selectedExperience?.id == experience.id {
                selectedExperience = allExperiences.first { $0.id == experience.id }
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
