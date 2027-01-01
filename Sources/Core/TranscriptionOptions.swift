import Foundation

struct TranscriptionOptions: Sendable, Equatable {
    /// ISO 639-1 code, or `nil` to let the model detect the language.
    var language: String?
    /// The language to assume on models that can't detect it.
    var mainLanguage: String?
    /// Leaves out "uh", "um" and repeated words, on models that support it.
    var removesFillers = true
}
