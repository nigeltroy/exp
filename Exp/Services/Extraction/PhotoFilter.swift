import Foundation

/// One of Vision's scene labels.
nonisolated struct SceneLabel: Codable, Equatable, Sendable {
    var name: String
    var confidence: Float
}

/// The cheap filter before the AI: only photos that look like information or goods someone kept are read. Tuned on
/// a tagged batch of real photos; `scripts/tagging/score_tags.py` scores it against photo tagging exports, and has a
/// copy of its functions that must be changed with them.
nonisolated enum PhotoFilter {
    /// A screenshot with at least this many words passes, faces or not: film and show clips have them.
    static let screenshotWords = 3
    /// Any other photo needs this many, and no face.
    static let photoWords = 5
    /// Something printed: a flyer, a magazine page. No words needed, because Vision can miss all of them.
    static let printedThreshold: Float = 0.3
    static let printedLabels = ["document", "book", "sticky_note", "poster", "printed_page", "magazine", "newspaper", "flyer"]
    /// A shopfront or venue: any label containing one of these. Low, because real shopfronts score low.
    static let placeThreshold: Float = 0.15
    static let placeHints = ["storefront", "interior_shop", "restaurant", "museum", "gallery", "market", "bakery", "cafe", "boutique"]

    /// exp.'s own screens are never read, or the places on them would be saved again. A picture shows one when it has
    /// any of these phrases, its tab bar, its wordmark or a find's page. All compared as `letters`.
    /// "Your experiences will pop up" and "Go to my map" are from the onboarding before Dec 26: old screenshots still have them.
    static let expPhrases = ["Delete experience", "Search your experiences", "experiences in this photo", "Also in this photo", "Not a place or event",
                             "Not a film or show",
                             "Your experiences will pop up on the map", "Go to my map",
                             "events and films in your photos and screenshots", "Photos are read and saved here",
                             "Words exp. read", "Add one exp. missed"]
    static let expTabs = ["Map", "To-do", "Settings"]

    /// Why a photo passed.
    enum Pass: Equatable {
        case screenshot
        case labels([String])
        case words
    }

    /// Nil when the photo is skipped.
    static func pass(text: [String], labels: [SceneLabel], hasFace: Bool, isScreenshot: Bool) -> Pass? {
        if showsExp(text, isScreenshot: isScreenshot) { return nil }
        let words = wordCount(text)
        if isScreenshot { return words >= screenshotWords ? .screenshot : nil }
        guard !hasFace else { return nil }
        let matches = matchingLabels(labels)
        if !matches.isEmpty { return .labels(matches) }
        return words >= photoWords ? .words : nil
    }

    /// Whether the picture is of exp. itself, from the lines Vision read. Not only for screenshots: one sent through
    /// another app is an ordinary photo to the library. But the wordmark alone, as above a half-open sheet on the Map,
    /// is enough only on a screenshot: a photographed label can say "exp." too.
    static func showsExp(_ text: [String], isScreenshot: Bool) -> Bool {
        let lines = Set(text.map(letters))
        let all = letters(text.joined())
        if expPhrases.contains(where: { all.contains(letters($0)) }) { return true }
        if all.contains(letters(expTabs.joined())) { return true }
        // As written: "EXP." is an expiry date.
        let wordmark = text.contains { ["exp.", "exp"].contains($0.trimmingCharacters(in: .whitespaces)) }
        if wordmark && isScreenshot { return true }
        // With the wordmark on the Map, one tab can be misread.
        let tabs = expTabs.filter { lines.contains(letters($0)) }.count
        if tabs == expTabs.count || (tabs == expTabs.count - 1 && wordmark) { return true }
        return lines.contains("whatitis") && (lines.contains("found") || wordmark)
    }

    /// Only letters and digits, in lower case: Vision varies in spaces, hyphens and apostrophes.
    static func letters(_ text: String) -> String {
        text.lowercased().filter { $0.isLetter || $0.isNumber }
    }

    /// The labels that look like printed matter or somewhere to go.
    static func matchingLabels(_ labels: [SceneLabel]) -> [String] {
        labels.filter { label in
            (label.confidence >= printedThreshold && printedLabels.contains(label.name))
                || (label.confidence >= placeThreshold && placeHints.contains { label.name.contains($0) })
        }.map(\.name)
    }

    static func wordCount(_ text: [String]) -> Int {
        text.joined(separator: " ").split(whereSeparator: \.isWhitespace).count
    }
}
