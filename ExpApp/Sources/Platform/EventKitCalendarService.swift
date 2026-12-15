import EventKit
import ExpCore
import Foundation

enum CalendarServiceError: Error, LocalizedError, Equatable {
    case accessDenied
    case saveFailed(String)

    var errorDescription: String? {
        switch self {
        case .accessDenied:
            return "Calendar access is disabled. Enable Calendar access in iOS Settings to schedule experiences."
        case let .saveFailed(message):
            return message
        }
    }
}

protocol CalendarSchedulingService: Sendable {
    func requestAccess() async -> Bool
    func fetchUpcomingSlots(from referenceDate: Date, days: Int) async -> [CalendarSlot]
    func scheduleExperience(_ experience: Experience, startDate: Date, durationMinutes: Int) async throws -> String
}

/// Real Apple EventKit adapter for reading planned schedule slots and saving new experience visits.
final class EventKitCalendarService: CalendarSchedulingService, @unchecked Sendable {
    private let eventStore = EKEventStore()

    func requestAccess() async -> Bool {
        let status = EKEventStore.authorizationStatus(for: .event)
        switch status {
        case .fullAccess, .writeOnly:
            return true
        case .notDetermined:
            return (try? await eventStore.requestFullAccessToEvents()) ?? false
        default:
            return false
        }
    }

    func fetchUpcomingSlots(from referenceDate: Date, days: Int) async -> [CalendarSlot] {
        guard EKEventStore.authorizationStatus(for: .event) == .fullAccess else {
            return []
        }
        let endDate = referenceDate.addingTimeInterval(TimeInterval(max(1, days)) * 86_400)
        let predicate = eventStore.predicateForEvents(withStart: referenceDate, end: endDate, calendars: nil)
        let events = eventStore.events(matching: predicate)
        return events.map { event in
            let coord = event.structuredLocation?.geoLocation.map {
                GeoCoordinate(latitude: $0.coordinate.latitude, longitude: $0.coordinate.longitude)
            }
            return CalendarSlot(
                id: event.eventIdentifier ?? UUID().uuidString,
                title: event.title ?? "Planned Event",
                startsAt: event.startDate,
                endsAt: event.endDate,
                coordinate: coord
            )
        }
    }

    func scheduleExperience(_ experience: Experience, startDate: Date, durationMinutes: Int) async throws -> String {
        let granted = await requestAccess()
        guard granted else {
            throw CalendarServiceError.accessDenied
        }

        let event = EKEvent(eventStore: eventStore)
        event.title = experience.title
        event.startDate = startDate
        event.endDate = startDate.addingTimeInterval(TimeInterval(max(15, durationMinutes) * 60))
        event.calendar = eventStore.defaultCalendarForNewEvents

        if let location = experience.location {
            let parts = [location.address, location.neighborhood, location.city].compactMap { $0 }
            event.location = parts.isEmpty ? experience.brandOrVenueName : parts.joined(separator: ", ")
            let structured = EKStructuredLocation(title: experience.title)
            structured.geoLocation = CLLocation(
                latitude: location.coordinate.latitude,
                longitude: location.coordinate.longitude
            )
            event.structuredLocation = structured
        }

        var noteLines = [experience.summary]
        if let hours = experience.openingHours?.summaryText {
            noteLines.append("Hours: \(hours)")
        }
        if let firstItem = experience.highlightedItems.first {
            noteLines.append("Highlighted: \(firstItem.name)")
        }
        if let url = experience.websiteURL {
            event.url = url
            noteLines.append("Link: \(url.absoluteString)")
        }
        event.notes = noteLines.joined(separator: "\n")

        do {
            try eventStore.save(event, span: .thisEvent)
            return event.eventIdentifier ?? UUID().uuidString
        } catch {
            throw CalendarServiceError.saveFailed(error.localizedDescription)
        }
    }
}

/// Deterministic mock calendar service for unit tests and simulator previews.
actor MockCalendarService: CalendarSchedulingService {
    struct ScheduledRecord: Equatable, Sendable {
        let experienceID: UUID
        let title: String
        let startDate: Date
        let durationMinutes: Int
    }

    private var accessGranted: Bool
    private var upcomingSlots: [CalendarSlot]
    private(set) var scheduledRecords: [ScheduledRecord] = []

    init(accessGranted: Bool = true, upcomingSlots: [CalendarSlot] = []) {
        self.accessGranted = accessGranted
        self.upcomingSlots = upcomingSlots
    }

    func requestAccess() async -> Bool {
        accessGranted
    }

    func fetchUpcomingSlots(from referenceDate: Date, days: Int) async -> [CalendarSlot] {
        let endDate = referenceDate.addingTimeInterval(TimeInterval(max(1, days)) * 86_400)
        return upcomingSlots.filter { $0.startsAt >= referenceDate && $0.startsAt <= endDate }
    }

    func scheduleExperience(_ experience: Experience, startDate: Date, durationMinutes: Int) async throws -> String {
        guard accessGranted else {
            throw CalendarServiceError.accessDenied
        }
        scheduledRecords.append(
            ScheduledRecord(
                experienceID: experience.id,
                title: experience.title,
                startDate: startDate,
                durationMinutes: durationMinutes
            )
        )
        return "mock-cal-\(experience.id.uuidString)"
    }
}
