import Testing

@Suite struct UnspacedScriptTests {
    @Test func replacesInsideChineseText() {
        let rule = ReplacementRule(phrase: "微信", replacement: "WeChat")
        #expect(TextProcessor.apply([rule], to: "我用微信聊天") == "我用WeChat聊天")
    }

    @Test func toggleModeCancelsForASlowShortcutOfAnotherApp() {
        var interpreter = HotkeyInterpreter(hotkey: .standard, mode: .toggle)
        _ = interpreter.modifiersChanged(to: [.leftControl], at: 0, isRecording: false)
        #expect(interpreter.modifiersChanged(to: [.leftControl, .leftOption], at: 0, isRecording: false) == .start)
        #expect(interpreter.keyDown(123, modifiers: [.leftControl, .leftOption], isRepeat: false, at: 2, isRecording: true).action == .cancel)
    }
}
