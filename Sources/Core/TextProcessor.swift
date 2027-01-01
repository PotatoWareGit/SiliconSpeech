import Foundation

/// A word or phrase the model keeps getting wrong, and what to write instead.
struct ReplacementRule: Codable, Hashable, Identifiable, Sendable {
    var id = UUID()
    var phrase = ""
    var replacement = ""

    var isComplete: Bool { !phrase.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
}

enum TextProcessor {
    /// Joins separately transcribed pieces into one text. The model doesn't know that a piece
    /// stops in the middle of a sentence, so it may end one too early or start a new one.
    static func join(_ pieces: [String]) -> String {
        var text = ""
        for var piece in pieces.map({ $0.trimmingCharacters(in: .whitespacesAndNewlines) }) where !piece.isEmpty {
            if text.hasSuffix("."), !text.hasSuffix(".."), piece.first!.isLowercase {
                text.removeLast()
            } else if text.hasSuffix(","), startsLikeASentence(piece) {
                piece = piece.prefix(1).lowercased() + piece.dropFirst()
            }
            text += text.isEmpty ? piece : " " + piece
        }
        return text
    }

    /// Whether the first word is capitalized, but is not "I" or an abbreviation like "NASA".
    private static func startsLikeASentence(_ piece: String) -> Bool {
        let word = piece.prefix { $0.isLetter || $0 == "'" || $0 == "’" }
        guard word.first?.isUppercase == true, !word.dropFirst().contains(where: \.isUppercase) else { return false }
        return word != "I" && !word.hasPrefix("I'") && !word.hasPrefix("I’")
    }

    /// Applies the dictionary to whole words, ignoring case. Longer phrases go first, so
    /// "Swift UI" wins over "Swift". One pass over the text, so a replacement is never
    /// replaced again.
    static func apply(_ rules: [ReplacementRule], to text: String) -> String {
        var replacements: [String: String] = [:]
        for rule in rules where rule.isComplete {
            replacements[key(rule.phrase)] = rule.replacement
        }
        guard !replacements.isEmpty else { return text }
        let alternatives = replacements.keys.sorted { $0.count > $1.count }
            .map(pattern).joined(separator: "|")
        guard let expression = try? NSRegularExpression(
            pattern: alternatives, options: .caseInsensitive)
        else { return text }

        var result = text
        let matches = expression.matches(in: text, range: NSRange(text.startIndex..., in: text))
        for match in matches.reversed() {
            guard let range = Range(match.range, in: result),
                  let replacement = replacements[key(String(result[range]))] else { continue }
            result.replaceSubrange(range, with: replacement)
        }
        return result
    }

    /// Matches whole words only. Chinese, Japanese, Korean and Thai don't put spaces around every
    /// word, so a phrase that begins or ends in those scripts may touch other letters there.
    private static func pattern(for phrase: String) -> String {
        let unspaced = "[\\p{Han}\\p{Hiragana}\\p{Katakana}\\p{Hangul}\\p{Thai}]"
        let words = NSRegularExpression.escapedPattern(for: phrase).replacingOccurrences(of: " ", with: "\\s+")
        let startsUnspaced = phrase.range(of: "^" + unspaced, options: .regularExpression) != nil
        let endsUnspaced = phrase.range(of: unspaced + "$", options: .regularExpression) != nil
        return (startsUnspaced ? "" : "(?<![\\p{L}\\p{N}\\p{M}])") + words
            + (endsUnspaced ? "" : "(?![\\p{L}\\p{N}\\p{M}])")
    }

    private static func key(_ phrase: String) -> String {
        phrase.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}
