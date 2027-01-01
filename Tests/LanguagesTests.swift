import Foundation
import Testing

@Suite struct LanguagesTests {
    @Test func everyLanguageHasANameAndTheyAreSorted() {
        let names = Languages.codes.map(Languages.name)
        #expect(Set(Languages.codes).count == Languages.codes.count)
        #expect(zip(names, Languages.codes).allSatisfy { $0 != $1 && !$0.isEmpty })
        #expect(names == names.sorted())
        #expect(Languages.name("pl") == "Polish")
    }

    @Test(arguments: [
        ("pl-PL", "pl"), ("en_US", "en"), ("zh-Hant-TW", "zh"), ("nb-NO", "no"), ("nn", "no"), ("fil-PH", "tl"),
        ("tlh", nil), ("", nil),
    ] as [(String, String?)])
    func readsSystemIdentifiers(identifier: String, expected: String?) {
        #expect(Languages.code(for: identifier) == expected)
    }

    @Test func theSystemLanguageIsOneOfTheMenu() {
        #expect(Languages.systemLanguage.map(Languages.codes.contains) ?? true)
    }

    @Test(arguments: [
        ("en", "pl", 1, "en"), ("en", "pl", 60, "en"),
        (nil, "pl", 3.9, "pl"), (nil, "pl", 4, nil), (nil, nil, 1, nil),
    ] as [(String?, String?, TimeInterval, String?)])
    func shortRecordingsUseTheMainLanguage(selected: String?, fallback: String?, duration: TimeInterval, expected: String?) {
        #expect(Languages.resolve(selected: selected, fallback: fallback, duration: duration) == expected)
    }
}
