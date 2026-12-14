import Foundation

/// Normalizes and expands keywords across categories, brands, neighborhoods, and highlighted items.
public enum KeywordNormalizer: Sendable {
    public static func normalizePhrase(_ raw: String) -> String {
        let folded = raw
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
            .lowercased()
        let cleaned = folded.unicodeScalars.map { scalar -> Character in
            if CharacterSet.alphanumerics.contains(scalar) || scalar == " " || scalar == "-" {
                return Character(scalar)
            }
            return " "
        }
        return String(cleaned)
            .split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
    }

    public static func compactForm(_ raw: String) -> String {
        normalizePhrase(raw)
            .replacingOccurrences(of: "-", with: "")
            .replacingOccurrences(of: " ", with: "")
    }

    public static func tokenize(_ raw: String) -> [String] {
        let phrase = normalizePhrase(raw)
        guard !phrase.isEmpty else { return [] }

        var results: [String] = []
        var seen: Set<String> = []

        func appendUnique(_ token: String) {
            guard !token.isEmpty, seen.insert(token).inserted else { return }
            results.append(token)
        }

        for word in phrase.split(separator: " ").map(String.init) {
            appendUnique(word)
            if word.contains("-") {
                let joined = word.replacingOccurrences(of: "-", with: "")
                appendUnique(joined)
                if let singularJoined = singularize(joined) {
                    appendUnique(singularJoined)
                }
                for part in word.split(separator: "-").map(String.init) {
                    appendUnique(part)
                    if let singularPart = singularize(part) {
                        appendUnique(singularPart)
                    }
                }
            }
            if let singular = singularize(word) {
                appendUnique(singular)
            }
        }
        return results
    }

    public static func normalizeKeywordList(_ rawKeywords: [String]) -> [String] {
        var normalized: [String] = []
        var seen: Set<String> = []
        for keyword in rawKeywords {
            let phrase = normalizePhrase(keyword)
            guard !phrase.isEmpty, seen.insert(phrase).inserted else { continue }
            normalized.append(phrase)
        }
        return normalized
    }

    public static func indexedTerms(for experience: Experience) -> Set<String> {
        var terms: Set<String> = []
        var sources: [String] = [
            experience.title,
            experience.brandOrVenueName ?? "",
            experience.category.rawValue,
            experience.category.displayName,
            experience.location?.neighborhood ?? "",
            experience.location?.city ?? "",
            experience.location?.address ?? "",
        ]
        sources.append(contentsOf: experience.keywords)
        for item in experience.highlightedItems {
            sources.append(item.name)
            if let detail = item.detail {
                sources.append(detail)
            }
        }

        for source in sources {
            let phrase = normalizePhrase(source)
            if !phrase.isEmpty {
                terms.insert(phrase)
                terms.insert(compactForm(phrase))
            }
            for token in tokenize(source) {
                terms.insert(token)
            }
        }
        return terms
    }

    private static func singularize(_ token: String) -> String? {
        guard token.count > 4 else { return nil }
        if token.hasSuffix("ies") {
            return String(token.dropLast(3)) + "y"
        }
        if token.hasSuffix("es") && !token.hasSuffix("ses") {
            return String(token.dropLast(1))
        }
        if token.hasSuffix("s") && !token.hasSuffix("ss") {
            return String(token.dropLast(1))
        }
        return nil
    }
}
