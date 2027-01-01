import Foundation

enum Languages {
    /// Languages offered in the menus. Each model uses the ones it knows.
    static let codes = [
        "af", "ar", "az", "be", "bg", "bn", "bs", "ca", "cs", "cy", "da", "de", "el", "en", "es", "et",
        "eu", "fa", "fi", "fr", "gl", "he", "hi", "hr", "hu", "hy", "id", "is", "it", "ja", "ka", "kk",
        "ko", "lt", "lv", "mk", "mr", "ms", "ne", "nl", "no", "pl", "pt", "ro", "ru", "sk", "sl", "sq",
        "sr", "sv", "sw", "ta", "th", "tl", "tr", "uk", "ur", "vi", "zh",
    ].sorted { name($0) < name($1) }

    static func name(_ code: String) -> String {
        Locale(identifier: "en").localizedString(forLanguageCode: code)?.capitalized ?? code
    }

    /// The Mac's first language. `Locale.current` would only give a language the app is
    /// translated into.
    static var systemLanguage: String? { Locale.preferredLanguages.first.flatMap(code) }

    /// The menu's code for a system identifier such as `pl-PL`, or `nil` if it isn't offered.
    static func code(for identifier: String) -> String? {
        let code = Locale(identifier: identifier).language.languageCode?.identifier
        // macOS tells the two written forms of Norwegian apart. The models don't.
        let plain = code == "nb" || code == "nn" ? "no" : code == "fil" ? "tl" : code
        return plain.flatMap { codes.contains($0) ? $0 : nil }
    }

    /// Detection needs a few seconds of speech. Below that, a wrong guess is more likely than
    /// a switch of language, so short recordings use the user's main language.
    static let detectionMinimum = 4.0

    static func resolve(selected: String?, fallback: String?, duration: TimeInterval) -> String? {
        selected ?? (duration < detectionMinimum ? fallback : nil)
    }
}
