import CoreLocation
import ExpCore
import Foundation
import MapKit

/// Production Apple MapKit + CLGeocoder place enricher resolving neighborhoods, addresses, and brand storefronts.
struct MapKitPlaceEnricher: PlaceEnricher {
    func enrich(draft: ExtractionDraft, near coordinate: GeoCoordinate?) async throws -> PlaceEnrichmentResult? {
        if let queryName = draft.brandOrVenueName ?? (draft.title.isEmpty ? nil : draft.title),
           let mapResult = try await searchMapKit(query: queryName, near: coordinate) {
            return mapResult
        }

        if let coordinate, draft.kind != .onlineItem {
            return await reverseGeocode(coordinate: coordinate, fallbackName: draft.brandOrVenueName)
        }

        return nil
    }

    private func searchMapKit(query: String, near coordinate: GeoCoordinate?) async throws -> PlaceEnrichmentResult? {
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = query
        if let coordinate {
            let center = CLLocationCoordinate2D(latitude: coordinate.latitude, longitude: coordinate.longitude)
            request.region = MKCoordinateRegion(center: center, latitudinalMeters: 5_000, longitudinalMeters: 5_000)
        }

        let search = MKLocalSearch(request: request)
        guard let response = try? await search.start(), let item = response.mapItems.first else {
            return nil
        }

        let placemark = item.placemark
        let resolvedCoord = GeoCoordinate(
            latitude: placemark.coordinate.latitude,
            longitude: placemark.coordinate.longitude
        )
        let streetAddress = [placemark.subThoroughfare, placemark.thoroughfare]
            .compactMap { $0 }
            .joined(separator: " ")

        return PlaceEnrichmentResult(
            resolvedName: item.name,
            address: streetAddress.isEmpty ? nil : streetAddress,
            neighborhood: placemark.subLocality,
            city: placemark.locality,
            coordinate: resolvedCoord,
            mapItemIdentifier: item.identifier?.rawValue,
            websiteURL: item.url
        )
    }

    private func reverseGeocode(coordinate: GeoCoordinate, fallbackName: String?) async -> PlaceEnrichmentResult? {
        let geocoder = CLGeocoder()
        let location = CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)
        guard let placemark = try? await geocoder.reverseGeocodeLocation(location).first else {
            return nil
        }
        let street = [placemark.subThoroughfare, placemark.thoroughfare]
            .compactMap { $0 }
            .joined(separator: " ")
        return PlaceEnrichmentResult(
            resolvedName: fallbackName ?? placemark.name,
            address: street.isEmpty ? nil : street,
            neighborhood: placemark.subLocality,
            city: placemark.locality,
            coordinate: coordinate
        )
    }
}
