import Foundation
import Testing

@Suite struct TextProcessorTests {
    private func apply(_ rules: KeyValuePairs<String, String>, to text: String) -> String {
        TextProcessor.apply(rules.map { ReplacementRule(phrase: $0.key, replacement: $0.value) }, to: text)
    }

    // MARK: Joining

    @Test func repairsASentenceThatWasCutInTwo() {
        #expect(TextProcessor.join(["Ogłosili,", "Że powstał."]) == "Ogłosili, że powstał.")
        #expect(TextProcessor.join(["Zięb Darwina.", "czarnych."]) == "Zięb Darwina czarnych.")
    }

    @Test func leavesSentencesAndNamesAlone() {
        #expect(TextProcessor.join(["Done.", "Next."]) == "Done. Next.")
        #expect(TextProcessor.join(["Well,", "I'm here."]) == "Well, I'm here.")
        #expect(TextProcessor.join(["Then,", "NASA called."]) == "Then, NASA called.")
        #expect(TextProcessor.join(["Byłem w Krakowie,", "Warszawie i Gdańsku."]) == "Byłem w Krakowie, Warszawie i Gdańsku.")
        #expect(TextProcessor.join(["Brot,", "Milch."]) == "Brot, Milch.")
        #expect(TextProcessor.join(["At 5 p.m.", "and then."]) == "At 5 p.m. and then.")
        #expect(TextProcessor.join(["Owoce, np.", "jabłka."]) == "Owoce, np. jabłka.")
        #expect(TextProcessor.join(["I use a Mac.", "iPhone is next."]) == "I use a Mac. iPhone is next.")
    }

    @Test func putsNoSpacesIntoChineseAndJapanese() {
        #expect(TextProcessor.join(["你好。", "世界"]) == "你好。世界")
        #expect(TextProcessor.join(["안녕.", "세계"]) == "안녕. 세계")
        #expect(TextProcessor.join(["So...", "maybe."]) == "So... maybe.")
    }

    @Test func joinsPiecesWithSingleSpaces() {
        #expect(TextProcessor.join([]) == "")
        #expect(TextProcessor.join([" Hello,", "", " \n", "world.\n"]) == "Hello, world.")
    }

    // MARK: Word borders

    @Test func replacesWholeWordsOnly() {
        #expect(apply(["cat": "dog"], to: "cat, concat cats (cat) cat2 cat.") == "dog, concat cats (dog) cat2 dog.")
    }

    @Test(arguments: [
        ("kot", "kotłów skót kot", "kotłów skót pies"),
        ("la", "żółą lać chwilą la", "żółą lać chwilą pies"),
        ("ód", "łódź ód śród", "łódź pies śród"),
        ("żółć", "Żółć, żółćą i ŻÓŁĆ", "pies, żółćą i pies"),
    ]) func polishLettersArePartOfWords(phrase: String, text: String, expected: String) {
        #expect(apply([phrase: "pies"], to: text) == expected)
    }

    /// Vowel signs in Hindi are combining marks, not letters, but they belong to the word.
    @Test func combiningMarksArePartOfWords() {
        #expect(apply(["कम": "X"], to: "कमी कम") == "कमी X")
        #expect(apply(["मत": "X"], to: "कीमत मत") == "कीमत X")
    }

    @Test func phrasesMayStartOrEndWithSymbols() {
        #expect(apply(["c++": "C++", ".net": ".NET"], to: "I use c++ and .net, not c.") == "I use C++ and .NET, not c.")
    }

    @Test func patternCharactersArePlainText() {
        #expect(apply(["a.b": "X", "(x|y)*": "Y"], to: "a.b acb (x|y)* x") == "X acb Y x")
    }

    // MARK: Matching

    @Test func ignoresCaseAndWritesTheReplacementAsTyped() {
        #expect(apply(["SWIFT ui": "SwiftUI"], to: "Swift UI, swift ui, SWIFT UI") == "SwiftUI, SwiftUI, SwiftUI")
    }

    @Test func toleratesExtraSpaces() {
        #expect(apply(["  swift   ui ": "SwiftUI"], to: "swift ui swift\nui swift  ui") == "SwiftUI SwiftUI SwiftUI")
    }

    @Test(arguments: [false, true]) func theLongestPhraseWins(reversed: Bool) {
        var rules = [
            ReplacementRule(phrase: "swift", replacement: "Swift"),
            ReplacementRule(phrase: "swift ui", replacement: "SwiftUI"),
            ReplacementRule(phrase: "swift ui kit", replacement: "Kit"),
        ]
        if reversed { rules.reverse() }
        #expect(TextProcessor.apply(rules, to: "swift ui kit, swift ui, swift") == "Kit, SwiftUI, Swift")
    }

    @Test func theLastOfTwoEqualPhrasesWins() {
        #expect(apply(["a": "1", "A ": "2"], to: "a") == "2")
    }

    // MARK: Replacements

    @Test(arguments: ["$1", "$0 \\0", "C:\\new\\1", "\\", "$", ""])
    func replacementsAreWrittenLiterally(replacement: String) {
        #expect(apply(["price": replacement], to: "the price is") == "the \(replacement) is")
    }

    @Test func replacementsAreNotReplacedAgain() {
        #expect(apply(["a": "b", "b": "a"], to: "a b a") == "b a b")
        #expect(apply(["go": "go go"], to: "go") == "go go")
    }

    @Test func replacementsOfDifferentLengthsStayInPlace() {
        #expect(apply(["a": "long text 👩‍👩‍👧", "long": ""], to: "👍🏽 a long ł a!") == "👍🏽 long text 👩‍👩‍👧  ł long text 👩‍👩‍👧!")
    }

    // MARK: Empty input

    @Test func emptyPhrasesAreIgnored() {
        #expect(!ReplacementRule().isComplete)
        #expect(!ReplacementRule(phrase: "  \t").isComplete)
        #expect(ReplacementRule(phrase: " a ").isComplete)
        #expect(apply(["": "X", "  ": "Y"], to: "Hello, world.") == "Hello, world.")
        #expect(TextProcessor.apply([], to: "Hello") == "Hello")
        #expect(apply(["a": "b"], to: "") == "")
    }

    /// A pasted line break is as empty as a space.
    @Test func aPhraseOfLineBreaksIsIgnored() {
        #expect(apply(["\n": "X"], to: "Hello, world.") == "Hello, world.")
    }
}
