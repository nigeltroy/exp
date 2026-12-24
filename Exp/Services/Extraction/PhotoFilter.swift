import Foundation

/// One of Vision's scene labels.
nonisolated struct SceneLabel: Codable, Equatable, Sendable {
    var name: String
    var confidence: Float
}

/// The cheap filter before the AI: only photos that look like information or goods someone kept are read. Tuned on
/// a tagged batch of real photos; `scripts/tagging/score_tags.py` scores it against photo tagging exports, and has a
/// copy of `pass` and `matchingLabels` that must be changed with them.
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

    /// Why a photo passed.
    enum Pass: Equatable {
        case screenshot
        case labels([String])
        case words
    }

    /// Nil when the photo is skipped.
    static func pass(words: Int, labels: [SceneLabel], hasFace: Bool, isScreenshot: Bool) -> Pass? {
        if isScreenshot { return words >= screenshotWords ? .screenshot : nil }
        guard !hasFace else { return nil }
        let matches = matchingLabels(labels)
        if !matches.isEmpty { return .labels(matches) }
        return words >= photoWords ? .words : nil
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
