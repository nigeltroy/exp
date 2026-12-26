import Foundation
import SwiftData

/// Moves experiences saved before Bakery & dessert, Stay and Film & TV existed into them. Runs once, at the first
/// launch with the new categories. Anything the rules don't name stays where it is.
nonisolated enum CategoryMove {
    static let doneKey = "categories.movedToNew"

    private static let bakeryWords = ["bakery", "patisserie", "pastry", "pastries", "dessert", "desserts", "gelato",
                                      "ice cream", "cake", "cakes", "donuts"]
    private static let stayWords = ["hotel", "hostel", "guesthouse", "guest house", "inn", "resort", "cabin", "B&B"]

    /// Where a saved experience goes now, or nil to leave it.
    static func destination(for category: ExperienceCategory, kind: FindKind, summary: String) -> ExperienceCategory? {
        // The kind decides what is a film, whatever category the AI gave it.
        if kind == .watch { return category == .film ? nil : .film }
        return switch category {
        case .other: mentions(stayWords, in: summary) ? .stay : nil
        case .restaurant, .cafe: mentions(bakeryWords, in: summary) ? .bakery : nil
        default: nil
        }
    }

    /// Whole words only, ignoring case, accents and punctuation: "Pâtisserie" and "B & B" count, "Pancakes" doesn't.
    private static func mentions(_ phrases: [String], in summary: String) -> Bool {
        let text = spaced(summary)
        return phrases.contains { text.contains(spaced($0)) }
    }

    /// " ice cream shop "
    private static func spaced(_ text: String) -> String {
        let folded = text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
                                  locale: Locale(identifier: "en_US_POSIX"))
        let words = folded.components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
        return " " + words.joined(separator: " ") + " "
    }

    /// If the store can't be read or saved, nothing changes and the next launch tries again.
    @MainActor
    static func runOnce(in context: ModelContext, defaults: UserDefaults = .standard) {
        guard !defaults.bool(forKey: doneKey) else { return }
        do {
            let corrected = try correctedExperiences(in: context)
            for experience in try context.fetch(FetchDescriptor<Experience>()) where !corrected.contains(experience.id) {
                if let new = destination(for: experience.category, kind: experience.kind, summary: experience.summary) {
                    experience.category = new
                }
            }
            try context.save()
            defaults.set(true, forKey: doneKey)
        } catch {
            context.rollback()
        }
    }

    /// Experiences the person corrected in photo tagging, on any photo. "Not an experience" counts too: its
    /// correction remembers the category exp. chose, which must stay the one it has.
    @MainActor
    private static func correctedExperiences(in context: ModelContext) throws -> Set<UUID> {
        #if DEBUG
        return Set(try context.fetch(FetchDescriptor<PhotoTag>()).flatMap(\.record.corrections).map(\.experienceID))
        #else
        return []
        #endif
    }
}
