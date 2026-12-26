import CoreLocation
import EventKit
import Foundation

/// Reads the calendar for plans with a place. Takes only the time and the place, never the name.
enum CalendarPlans {
    /// Addresses looked up in one go, up to 3 searches each. The rest wait for the next time the digests are planned.
    static let maxLookups = 10

    static func load(from store: EKEventStore, calendars: [EKCalendar], start: Date, end: Date,
                     near here: CLLocation?, home: CLLocation?) async -> [CalendarPlan] {
        guard !calendars.isEmpty, EKEventStore.authorizationStatus(for: .event) == .fullAccess else { return [] }
        // Copied out before the lookups: the events belong to the store.
        let events = store.events(matching: store.predicateForEvents(withStart: start, end: end, calendars: calendars))
            .filter(counts)
            .map { (start: $0.startDate ?? start, place: $0.structuredLocation?.geoLocation?.coordinate, text: $0.location ?? "") }
            .sorted { $0.start < $1.start }

        var places = PlaceLookups.load()
        var lookups = 0
        var plans: [CalendarPlan] = []
        for event in events {
            if let place = event.place {
                plans.append(CalendarPlan(start: event.start, latitude: place.latitude, longitude: place.longitude))
                continue
            }
            guard let text = PlaceLookups.address(in: event.text) else { continue }
            if !places.isKnown(text, now: .now), lookups < maxLookups {
                lookups += 1
                do {
                    places.note(try await PlaceResolver.find(address: text, near: here ?? home), for: text, now: .now)
                    places.save()
                } catch {
                    // Offline, or too many searches: not the address's fault. Try next time.
                    lookups = maxLookups
                }
            }
            if let place = places.place(for: text) {
                plans.append(CalendarPlan(start: event.start, latitude: place.latitude, longitude: place.longitude))
            }
        }
        return plans
    }

    /// Something the person is going to at a set time.
    private static func counts(_ event: EKEvent) -> Bool {
        guard !event.isAllDay, event.status != .canceled else { return false }
        return event.attendees?.first(where: \.isCurrentUser)?.participantStatus != .declined
    }
}
