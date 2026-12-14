import Foundation

/// Central unified experience record backing map pins, search, reminders, and online queues.
public struct Experience: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var title: String
    public var brandOrVenueName: String?
    public var summary: String
    public var category: ExperienceCategory
    public var kind: ExperienceKind
    public var status: ExperienceStatus
    public var location: ExperienceLocation?
    public var openingHours: OpeningHours?
    public var occurrences: [ScheduledOccurrence]
    public var highlightedItems: [HighlightedItem]
    public var keywords: [String]
    public var websiteURL: URL?
    public var provenance: SourceProvenance
    public var createdAt: Date
    public var updatedAt: Date

    public init(
        id: UUID = UUID(),
        title: String,
        brandOrVenueName: String? = nil,
        summary: String,
        category: ExperienceCategory,
        kind: ExperienceKind,
        status: ExperienceStatus = .saved,
        location: ExperienceLocation? = nil,
        openingHours: OpeningHours? = nil,
        occurrences: [ScheduledOccurrence] = [],
        highlightedItems: [HighlightedItem] = [],
        keywords: [String] = [],
        websiteURL: URL? = nil,
        provenance: SourceProvenance,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.title = title
        self.brandOrVenueName = brandOrVenueName
        self.summary = summary
        self.category = category
        self.kind = kind
        self.status = status
        self.location = location
        self.openingHours = openingHours
        self.occurrences = occurrences
        self.highlightedItems = highlightedItems
        self.keywords = keywords
        self.websiteURL = websiteURL
        self.provenance = provenance
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    public var hasPhysicalLocation: Bool {
        location != nil
    }

    public var isActive: Bool {
        status == .saved || status == .scheduled
    }

    public func nextUpcomingOccurrence(from referenceDate: Date) -> ScheduledOccurrence? {
        occurrences
            .filter { $0.startsAt >= referenceDate }
            .min { $0.startsAt < $1.startsAt }
    }
}
