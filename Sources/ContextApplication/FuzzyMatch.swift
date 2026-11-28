import Foundation

/// Ranks text against a typed query, for the command palette (SR-003).
///
/// Higher scores are better matches, in this order: exact, prefix, word
/// prefix, initials ("gcp" for "Graph Coloring Paper"), substring, and
/// characters in order with gaps. Matching ignores case and diacritics.
public enum FuzzyMatch {
    /// Scores a query against several fields; earlier fields count more.
    /// Every word of the query must match some field, or the result is nil.
    public static func score(_ query: String, fields: [String]) -> Int? {
        let tokens = normalize(query).split(whereSeparator: \.isWhitespace).map(String.init)
        guard !tokens.isEmpty else { return 0 }
        let normalizedFields = fields.map(normalize)

        var total = 0
        for token in tokens {
            var best: Int?
            for (index, field) in normalizedFields.enumerated() {
                guard let score = score(token: token, in: field) else { continue }
                let weighted = score - index * 40
                best = max(best ?? weighted, weighted)
            }
            guard let best else { return nil }
            total += best
        }
        return total
    }

    static func score(token: String, in text: String) -> Int? {
        guard !token.isEmpty, !text.isEmpty else { return nil }
        if text == token { return 1000 }
        if text.hasPrefix(token) { return 900 - min(text.count - token.count, 100) }

        let words = text.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
        if words.contains(where: { $0.hasPrefix(token) }) { return 800 }
        let initials = String(words.compactMap(\.first))
        if token.count >= 2, initials.hasPrefix(token) { return 750 }
        if text.contains(token) { return 600 }
        return subsequence(token, in: text)
    }

    /// Characters of `token` appearing in order in `text`. Tighter matches
    /// score higher, between 100 and 500.
    static func subsequence(_ token: String, in text: String) -> Int? {
        guard token.count >= 2 else { return nil }
        var remaining = text[...]
        var gaps = 0
        for character in token {
            guard let index = remaining.firstIndex(of: character) else { return nil }
            gaps += remaining.distance(from: remaining.startIndex, to: index)
            remaining = remaining[remaining.index(after: index)...]
        }
        return max(100, 500 - gaps * 10)
    }

    static func normalize(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
