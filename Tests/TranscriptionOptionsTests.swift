import Testing

@Suite struct TranscriptionOptionsTests {
    @Test func detectsTheLanguageAndRemovesFillersByDefault() {
        let options = TranscriptionOptions()
        #expect(options.language == nil)
        #expect(options.mainLanguage == nil)
        #expect(options.removesFillers)
    }
}
