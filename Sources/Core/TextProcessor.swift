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
            let word = String(piece.prefix(while: \.isLetter))
            if endsWithAFullStop(text), piece.first!.isLowercase, word == word.lowercased() {
                text.removeLast()
            } else if text.hasSuffix(","), linkingWords.contains(word.lowercased()) {
                piece = piece.prefix(1).lowercased() + piece.dropFirst()
            }
            let isUnspaced = isChineseOrJapanese(text.last) && isChineseOrJapanese(piece.first)
            text += text.isEmpty || isUnspaced ? piece : " " + piece
        }
        return text
    }

    /// A full stop that isn't part of "…", "p.m." or an abbreviation.
    private static func endsWithAFullStop(_ text: String) -> Bool {
        guard text.hasSuffix(".") else { return false }
        let last = text.dropLast().split(whereSeparator: \.isWhitespace).last ?? ""
        return !last.contains(".") && !abbreviations.contains(last.lowercased())
    }

    private static let abbreviations: Set = [
        "np", "itd", "itp", "tzn", "tzw", "nr", "ul", "prof", "dr", "mr", "mrs", "ms", "st", "vs", "no", "etc",
        "inc", "ltd", "co", "bzw", "usw", "ca", "sr", "sra", "p", "pp",
    ]

    /// Words that are never names, so a capital after a comma can only come from a cut. Any other
    /// word keeps its capital: that looks better than a name or a German noun without one.
    private static let linkingWords: Set = Set("""
        a o w z ze że żeby aby ale albo lub czy bo więc to jak jeśli jeżeli gdy kiedy który która które \
        którzy którym której którego których gdzie ponieważ dlatego oraz nie na do po od za co też także chociaż \
        and but or so that which who when where because if then the an it in on of to with for as while although \
        und oder aber dass weil wenn der die das den dem ein eine wie als \
        et mais ou que qui quand parce le la les un une des \
        y pero cuando porque el los las una e ma che quando perché il lo gli mas os um uma \
        en maar dat omdat de het een
        """.split(separator: " ").map(String.init))

    private static func isChineseOrJapanese(_ character: Character?) -> Bool {
        character.map { String($0).range(
            of: "[\\p{Han}\\p{Hiragana}\\p{Katakana}\\x{3000}-\\x{303F}\\x{FF00}-\\x{FFEF}]", options: .regularExpression) != nil
        } ?? false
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
