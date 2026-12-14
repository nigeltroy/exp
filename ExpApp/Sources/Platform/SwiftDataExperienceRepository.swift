import ExpCore
import Foundation
import SwiftData

@Model
final class ExperienceRecord {
    @Attribute(.unique) var experienceID: UUID
    var title: String
    var categoryRaw: String
    var kindRaw: String
    var statusRaw: String
    var externalAssetID: String?
    var neighborhood: String?
    var latitude: Double?
    var longitude: Double?
    var updatedAt: Date
    var payloadData: Data

    init(
        experienceID: UUID,
        title: String,
        categoryRaw: String,
        kindRaw: String,
        statusRaw: String,
        externalAssetID: String?,
        neighborhood: String?,
        latitude: Double?,
        longitude: Double?,
        updatedAt: Date,
        payloadData: Data
    ) {
        self.experienceID = experienceID
        self.title = title
        self.categoryRaw = categoryRaw
        self.kindRaw = kindRaw
        self.statusRaw = statusRaw
        self.externalAssetID = externalAssetID
        self.neighborhood = neighborhood
        self.latitude = latitude
        self.longitude = longitude
        self.updatedAt = updatedAt
        self.payloadData = payloadData
    }
}

/// Production on-device SwiftData persistence adapter for `ExperienceRepository`.
@MainActor
final class SwiftDataExperienceRepository: ExperienceRepository {
    private let container: ModelContainer
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    init(container: ModelContainer) {
        self.container = container
    }

    static func makeDefaultContainer(inMemory: Bool = false) throws -> ModelContainer {
        let schema = Schema([ExperienceRecord.self])
        let configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: inMemory)
        return try ModelContainer(for: schema, configurations: [configuration])
    }

    func fetchAll() async throws -> [Experience] {
        let context = ModelContext(container)
        let descriptor = FetchDescriptor<ExperienceRecord>(
            sortBy: [SortDescriptor(\.updatedAt, order: .reverse)]
        )
        let records = try context.fetch(descriptor)
        return try records.map { try decoder.decode(Experience.self, from: $0.payloadData) }
    }

    func fetch(id: UUID) async throws -> Experience? {
        let context = ModelContext(container)
        let targetID = id
        let descriptor = FetchDescriptor<ExperienceRecord>(
            predicate: #Predicate { $0.experienceID == targetID }
        )
        guard let record = try context.fetch(descriptor).first else {
            return nil
        }
        return try decoder.decode(Experience.self, from: record.payloadData)
    }

    func fetchByExternalAssetID(_ assetID: String) async throws -> Experience? {
        let context = ModelContext(container)
        let targetAssetID: String? = assetID
        let descriptor = FetchDescriptor<ExperienceRecord>(
            predicate: #Predicate { $0.externalAssetID == targetAssetID }
        )
        guard let record = try context.fetch(descriptor).first else {
            return nil
        }
        return try decoder.decode(Experience.self, from: record.payloadData)
    }

    func upsert(_ experience: Experience) async throws {
        let context = ModelContext(container)
        let payload = try encoder.encode(experience)
        let targetID = experience.id

        if let assetID = experience.provenance.externalAssetID {
            let targetAssetID: String? = assetID
            let dupDescriptor = FetchDescriptor<ExperienceRecord>(
                predicate: #Predicate { $0.externalAssetID == targetAssetID && $0.experienceID != targetID }
            )
            let duplicates = try context.fetch(dupDescriptor)
            for duplicate in duplicates {
                context.delete(duplicate)
            }
        }

        let existingDescriptor = FetchDescriptor<ExperienceRecord>(
            predicate: #Predicate { $0.experienceID == targetID }
        )
        if let existing = try context.fetch(existingDescriptor).first {
            existing.title = experience.title
            existing.categoryRaw = experience.category.rawValue
            existing.kindRaw = experience.kind.rawValue
            existing.statusRaw = experience.status.rawValue
            existing.externalAssetID = experience.provenance.externalAssetID
            existing.neighborhood = experience.location?.neighborhood
            existing.latitude = experience.location?.coordinate.latitude
            existing.longitude = experience.location?.coordinate.longitude
            existing.updatedAt = experience.updatedAt
            existing.payloadData = payload
        } else {
            let record = ExperienceRecord(
                experienceID: experience.id,
                title: experience.title,
                categoryRaw: experience.category.rawValue,
                kindRaw: experience.kind.rawValue,
                statusRaw: experience.status.rawValue,
                externalAssetID: experience.provenance.externalAssetID,
                neighborhood: experience.location?.neighborhood,
                latitude: experience.location?.coordinate.latitude,
                longitude: experience.location?.coordinate.longitude,
                updatedAt: experience.updatedAt,
                payloadData: payload
            )
            context.insert(record)
        }
        try context.save()
    }

    func updateStatus(id: UUID, status: ExperienceStatus, updatedAt: Date) async throws {
        guard var experience = try await fetch(id: id) else {
            throw ExperienceRepositoryError.notFound(id)
        }
        experience.status = status
        experience.updatedAt = updatedAt
        try await upsert(experience)
    }

    func delete(id: UUID) async throws {
        let context = ModelContext(container)
        let targetID = id
        let descriptor = FetchDescriptor<ExperienceRecord>(
            predicate: #Predicate { $0.experienceID == targetID }
        )
        let records = try context.fetch(descriptor)
        for record in records {
            context.delete(record)
        }
        try context.save()
    }
}
