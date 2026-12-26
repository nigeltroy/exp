import Foundation
import SwiftData
import UIKit

/// "Report an issue" on an experience. Kept only on this iPhone, with the photo it came from, so exp. can learn
/// which photos to skip. Nothing is sent anywhere.
@Model
final class ExperienceReport {
    @Attribute(.unique) var id: UUID
    var experienceID: UUID
    /// The experience's name and shared picture, so a rescan can tell a removed find when it comes back.
    var experienceName: String = ""
    var sharedImageID: String?
    /// The source photo's `PHAsset.localIdentifier`, if it came from the library.
    var photoLocalIdentifier: String?
    /// `ReportReason.rawValue`.
    var reasonRaw: String
    var details: String
    /// `AIProvider.rawValue` of the provider that read the photo.
    var provider: String
    /// A small copy of the picture (longest side 256 px), so the report keeps it after the experience is removed.
    @Attribute(.externalStorage) var thumbnail: Data?
    var createdAt: Date
    /// The person chose "Remove from exp." when reporting.
    var removed: Bool

    init(experienceID: UUID, photoLocalIdentifier: String?, reason: ReportReason, details: String, provider: String,
         removed: Bool, thumbnail: Data? = nil, experienceName: String = "", sharedImageID: String? = nil) {
        self.id = UUID()
        self.experienceID = experienceID
        self.photoLocalIdentifier = photoLocalIdentifier
        self.reasonRaw = reason.rawValue
        self.details = details
        self.provider = provider
        self.createdAt = .now
        self.removed = removed
        self.thumbnail = thumbnail
        self.experienceName = experienceName
        self.sharedImageID = sharedImageID
    }

    /// The report's own thumbnail: the experience's, at most 256 px on its longest side.
    static func smallThumbnail(from data: Data?) -> Data? {
        guard let data, let image = UIImage(data: data) else { return nil }
        let scale = min(1, 256 / max(image.size.width, image.size.height))
        let size = CGSize(width: (image.size.width * scale).rounded(), height: (image.size.height * scale).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }.jpegData(compressionQuality: 0.8)
    }

    var reason: ReportReason { ReportReason(rawValue: reasonRaw) ?? .other }
}

/// What's wrong with an experience, in the order the sheet lists them.
nonisolated enum ReportReason: String, CaseIterable, Identifiable, Sendable {
    case notPlace, place, name, category, date, duplicate, other

    var id: String { rawValue }

    /// The reasons that make sense for an experience: a film has no place or date to get wrong.
    static func options(for category: ExperienceCategory) -> [ReportReason] {
        category == .film ? allCases.filter { $0 != .place && $0 != .date } : allCases
    }

    func title(for category: ExperienceCategory) -> String {
        switch self {
        case .notPlace: category == .film ? "Not a film or show" : "Not a place or event"
        case .place: "Wrong place on the map"
        case .name: "Wrong name or details"
        case .category: "Wrong category"
        case .date: "Wrong date or time"
        case .duplicate: "Same as another experience"
        case .other: "Something else"
        }
    }

    func subtitle(for category: ExperienceCategory) -> String? {
        guard self == .notPlace else { return nil }
        return category == .film ? "Nothing here to watch" : "Nothing here to go to or try"
    }

    var detailsPlaceholder: String {
        switch self {
        case .place: "Where is it really? A street or a nearby landmark helps."
        case .name: "What’s the right name?"
        case .date: "When is it really?"
        case .duplicate: "Which one is it the same as?"
        default: "Anything else exp. should know? (optional)"
        }
    }

    /// "Remove from exp." starts on for these.
    var removesByDefault: Bool { self == .notPlace || self == .duplicate }

    static let maxDetailsLength = 500
}
