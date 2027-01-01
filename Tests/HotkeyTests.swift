import Foundation
import Testing

/// Feeds an interpreter the events a real keyboard would send, and keeps track of whether a
/// recording is running the way the app does.
private struct Keyboard {
    var interpreter: HotkeyInterpreter
    var held: ModifierKeys = []
    var time: TimeInterval = 100
    var isRecording = false

    init(_ hotkey: Hotkey = .standard, _ mode: ActivationMode = .automatic, isRecording: Bool = false) {
        interpreter = HotkeyInterpreter(hotkey: hotkey, mode: mode)
        self.isRecording = isRecording
    }

    mutating func wait(_ seconds: TimeInterval) { time += seconds }

    mutating func press(_ keys: ModifierKeys) -> HotkeyAction? { change(to: held.union(keys)) }
    mutating func release(_ keys: ModifierKeys) -> HotkeyAction? { change(to: held.subtracting(keys)) }

    mutating func keyDown(_ code: UInt16, isRepeat: Bool = false) -> (action: HotkeyAction?, consume: Bool) {
        let result = interpreter.keyDown(code, modifiers: held, isRepeat: isRepeat, at: time, isRecording: isRecording)
        track(result.action)
        return result
    }

    mutating func keyUp(_ code: UInt16) -> (action: HotkeyAction?, consume: Bool) {
        let result = interpreter.keyUp(code, at: time)
        track(result.action)
        return result
    }

    private mutating func change(to keys: ModifierKeys) -> HotkeyAction? {
        held = keys
        let action = interpreter.modifiersChanged(to: keys, at: time, isRecording: isRecording)
        track(action)
        return action
    }

    private mutating func track(_ action: HotkeyAction?) {
        switch action {
        case .start: isRecording = true
        case .stop, .cancel: isRecording = false
        case nil: break
        }
    }
}

private let chord: ModifierKeys = [.leftControl, .leftOption]
private let letterA: UInt16 = 0
private let space: UInt16 = 49

@Suite struct ModifierKeysTests {
    @Test func readsSidesFromEventFlags() {
        // Real flags of left ⌃ + left ⌥: the side bits plus the side-independent ones.
        #expect(ModifierKeys(eventFlags: 0xC0000 | 0x100 | 0x1 | 0x20) == chord)
        #expect(ModifierKeys(eventFlags: 0x80000 | 0x40) == .rightOption)
        // Caps Lock isn't part of any shortcut.
        #expect(ModifierKeys(eventFlags: 0x10000).isEmpty)
    }

    @Test func labelsFollowTheSystemOrder() {
        #expect(Hotkey.standard.labels == ["left ⌃", "left ⌥"])
        #expect(Hotkey(modifiers: [.rightCommand, .leftShift, .function], keyCode: 49, keyLabel: "Space").labels
            == ["fn", "left ⇧", "right ⌘", "Space"])
        #expect(ModifierKeys.all.labels.count == 9)
    }

    @Test func survivesSaving() throws {
        let hotkey = Hotkey(modifiers: [.rightOption], keyCode: 49, keyLabel: "Space")
        #expect(try JSONDecoder().decode(Hotkey.self, from: JSONEncoder().encode(hotkey)) == hotkey)
    }
}

@Suite struct ModifierHotkeyTests {
    @Test func standardIsLeftControlAndLeftOption() {
        #expect(Hotkey.standard.modifiers == chord)
        #expect(Hotkey.standard.keyCode == nil)
    }

    @Test func tapStartsAndNextTapStops() {
        var keyboard = Keyboard()
        #expect(keyboard.press(.leftControl) == nil)
        #expect(keyboard.press(.leftOption) == .start)
        keyboard.wait(0.1)
        #expect(keyboard.release(.leftOption) == nil)
        #expect(keyboard.release(.leftControl) == nil)
        #expect(keyboard.isRecording)

        keyboard.wait(3)
        #expect(keyboard.press(.leftControl) == nil)
        #expect(keyboard.press(.leftOption) == nil)
        keyboard.wait(0.1)
        #expect(keyboard.release(.leftOption) == .stop)
        #expect(keyboard.release(.leftControl) == nil)
        #expect(!keyboard.isRecording)

        // And it's ready for another round.
        #expect(keyboard.press(.leftControl) == nil)
        #expect(keyboard.press(.leftOption) == .start)
    }

    @Test(arguments: [(0.39, nil), (0.41, HotkeyAction.stop), (5, .stop)] as [(Double, HotkeyAction?)])
    func automaticModeStopsOnReleaseOnlyAfterHolding(duration: Double, expected: HotkeyAction?) {
        var keyboard = Keyboard()
        #expect(keyboard.press(chord) == .start)
        keyboard.wait(duration)
        #expect(keyboard.release(chord) == expected)
    }

    @Test func holdModeStopsEvenAfterAShortPress() {
        var keyboard = Keyboard(.standard, .hold)
        #expect(keyboard.press(chord) == .start)
        keyboard.wait(0.05)
        #expect(keyboard.release(chord) == .stop)
    }

    @Test func toggleModeKeepsRecordingAfterALongPress() {
        var keyboard = Keyboard(.standard, .toggle)
        #expect(keyboard.press(chord) == .start)
        keyboard.wait(5)
        #expect(keyboard.release(chord) == nil)
        #expect(keyboard.press(chord) == nil)
        keyboard.wait(5)
        #expect(keyboard.release(chord) == .stop)
    }

    @Test(arguments: ActivationMode.allCases)
    func aPressStopsARecordingStartedElsewhere(mode: ActivationMode) {
        var keyboard = Keyboard(.standard, mode, isRecording: true)
        #expect(keyboard.press(chord) == nil)
        #expect(keyboard.release(chord) == .stop)
    }

    @Test(arguments: [ModifierKeys.leftControl, .leftOption], [ModifierKeys.leftControl, .leftOption])
    func eitherOrderWorks(firstDown: ModifierKeys, firstUp: ModifierKeys) {
        var keyboard = Keyboard()
        #expect(keyboard.press(firstDown) == nil)
        #expect(keyboard.press(chord.subtracting(firstDown)) == .start)
        keyboard.wait(1)
        // The first key up ends it, the second does nothing.
        #expect(keyboard.release(firstUp) == .stop)
        #expect(keyboard.release(chord.subtracting(firstUp)) == nil)
        #expect(keyboard.press(chord) == .start)
    }

    @Test func aRepeatedFlagsEventChangesNothing() {
        var keyboard = Keyboard()
        #expect(keyboard.press(chord) == .start)
        #expect(keyboard.press(chord) == nil)
        keyboard.wait(1)
        #expect(keyboard.release(chord) == .stop)
        #expect(keyboard.release(chord) == nil)
    }

    // MARK: Other shortcuts

    @Test(arguments: ActivationMode.allCases)
    func anotherKeyCancelsARecordingThisPressStarted(mode: ActivationMode) {
        var keyboard = Keyboard(.standard, mode)
        #expect(keyboard.press(chord) == .start)
        let result = keyboard.keyDown(letterA)
        #expect(result.action == .cancel)
        #expect(!result.consume, "the other app's shortcut still has to work")
        // Auto-repeat and the release stay quiet.
        #expect(keyboard.keyDown(letterA, isRepeat: true).action == nil)
        #expect(!keyboard.keyUp(letterA).consume)
        keyboard.wait(1)
        #expect(keyboard.release(.leftOption) == nil)
        #expect(keyboard.release(.leftControl) == nil)
        #expect(keyboard.press(chord) == .start)
    }

    @Test(arguments: ActivationMode.allCases)
    func anotherKeyLeavesARunningRecordingAlone(mode: ActivationMode) {
        var keyboard = Keyboard(.standard, mode, isRecording: true)
        #expect(keyboard.press(chord) == nil)
        #expect(keyboard.keyDown(letterA) == (nil, false))
        keyboard.wait(1)
        #expect(keyboard.release(chord) == nil)
        #expect(keyboard.isRecording)
    }

    @Test(arguments: [ModifierKeys.leftCommand, .rightCommand, .leftShift, .rightShift, .rightOption, .rightControl, .function])
    func anotherModifierCancels(extra: ModifierKeys) {
        var keyboard = Keyboard()
        #expect(keyboard.press(chord) == .start)
        #expect(keyboard.press(extra) == .cancel)
        // Back to just the chord must not start again.
        #expect(keyboard.release(extra) == nil)
        #expect(keyboard.release(chord) == nil)
        #expect(!keyboard.isRecording)
    }

    @Test func anotherModifierLeavesARunningRecordingAlone() {
        var keyboard = Keyboard(isRecording: true)
        #expect(keyboard.press(chord) == nil)
        #expect(keyboard.press(.leftCommand) == nil)
        #expect(keyboard.release(.leftCommand) == nil)
        #expect(keyboard.release(chord) == nil)
        #expect(keyboard.isRecording)
    }

    @Test(arguments: [(.automatic, .stop), (.hold, .stop)] as [(ActivationMode, HotkeyAction?)])
    func brushingAKeyWhileTalkingChangesNothing(mode: ActivationMode, onRelease: HotkeyAction?) {
        var keyboard = Keyboard(.standard, mode)
        #expect(keyboard.press(chord) == .start)
        keyboard.wait(0.5)
        #expect(keyboard.keyDown(letterA) == (nil, false))
        #expect(keyboard.press(.leftShift) == nil)
        #expect(keyboard.release(.leftShift) == nil)
        #expect(keyboard.isRecording)
        #expect(keyboard.release(chord) == onRelease)
    }

    @Test func aBrushedModifierStillHeldAtTheEndDoesNotBlockTheStop() {
        var keyboard = Keyboard()
        #expect(keyboard.press(chord) == .start)
        keyboard.wait(1)
        #expect(keyboard.press(.leftShift) == nil)
        #expect(keyboard.release(.leftOption) == .stop)
        #expect(keyboard.release([.leftControl, .leftShift]) == nil)
        #expect(keyboard.press(chord) == .start)
    }

    @Test(arguments: [(0.39, .cancel), (0.41, nil)] as [(Double, HotkeyAction?)])
    func onlyAnEarlyKeyOrModifierCancels(delay: Double, expected: HotkeyAction?) {
        var withKey = Keyboard(), withModifier = Keyboard()
        #expect(withKey.press(chord) == .start)
        #expect(withModifier.press(chord) == .start)
        withKey.wait(delay)
        withModifier.wait(delay)
        #expect(withKey.keyDown(letterA) == (expected, false))
        #expect(withModifier.press(.leftCommand) == expected)
    }

    @Test func releasingALargerChordNeverTriggers() {
        var keyboard = Keyboard()
        #expect(keyboard.press(.leftCommand) == nil)
        #expect(keyboard.press(.leftControl) == nil)
        #expect(keyboard.press(.leftOption) == nil)
        #expect(keyboard.release(.leftCommand) == nil)
        keyboard.wait(1)
        #expect(keyboard.release(.leftOption) == nil)
        #expect(keyboard.release(.leftControl) == nil)
        #expect(!keyboard.isRecording)
    }

    @Test func swappingAModifierForTheMissingOneNeverTriggers() {
        var keyboard = Keyboard()
        #expect(keyboard.press([.leftControl, .leftShift]) == nil)
        // ⇧ up and ⌥ down in the same event: the chord wasn't built up from nothing.
        #expect(keyboard.interpreter.modifiersChanged(to: chord, at: 101, isRecording: false) == nil)
    }

    // MARK: Typing

    @Test func rightOptionWithLettersNeverTriggers() {
        var keyboard = Keyboard()
        // "ą" and "ł": ⌥ stays down for both letters.
        #expect(keyboard.press(.rightOption) == nil)
        for code: UInt16 in [0, 37] {
            #expect(keyboard.keyDown(code) == (nil, false))
            #expect(keyboard.keyUp(code) == (nil, false))
        }
        #expect(keyboard.release(.rightOption) == nil)
        #expect(!keyboard.isRecording)
    }

    @Test(arguments: [
        .rightOption, .leftOption, .leftControl, [.leftControl, .rightOption], [.rightControl, .leftOption],
        [.rightControl, .rightOption], [.leftShift, .rightOption],
    ] as [ModifierKeys])
    func otherModifiersNeverTrigger(keys: ModifierKeys) {
        var keyboard = Keyboard()
        #expect(keyboard.press(keys) == nil)
        keyboard.wait(1)
        #expect(keyboard.release(keys) == nil)
    }

    @Test func typingDuringARecordingIsLeftAlone() {
        var keyboard = Keyboard(isRecording: true)
        #expect(keyboard.keyDown(letterA) == (nil, false))
        #expect(keyboard.keyUp(letterA) == (nil, false))
        #expect(keyboard.press(.rightOption) == nil)
        #expect(keyboard.keyDown(letterA) == (nil, false))
        #expect(keyboard.release(.rightOption) == nil)
        #expect(keyboard.isRecording)
    }

    @Test func anEmptyHotkeyNeverTriggers() {
        var keyboard = Keyboard(Hotkey(modifiers: []))
        #expect(keyboard.press(.leftControl) == nil)
        #expect(keyboard.release(.leftControl) == nil)
        #expect(keyboard.keyDown(letterA) == (nil, false))
    }
}

@Suite struct KeyHotkeyTests {
    private let hotkey = Hotkey(modifiers: [.leftControl], keyCode: space, keyLabel: "Space")

    @Test func tapStartsAndNextPressStopsAtOnce() {
        var keyboard = Keyboard(hotkey)
        #expect(keyboard.press(.leftControl) == nil)
        #expect(keyboard.keyDown(space) == (.start, true))
        keyboard.wait(0.1)
        #expect(keyboard.keyUp(space) == (nil, true))
        keyboard.wait(2)
        #expect(keyboard.keyDown(space) == (.stop, true))
        keyboard.wait(2)
        #expect(keyboard.keyUp(space) == (nil, true))
        #expect(!keyboard.isRecording)
    }

    @Test func holdingStopsOnRelease() {
        var keyboard = Keyboard(hotkey)
        _ = keyboard.press(.leftControl)
        #expect(keyboard.keyDown(space) == (.start, true))
        keyboard.wait(1)
        #expect(keyboard.keyUp(space) == (.stop, true))
    }

    @Test(arguments: [(.automatic, 0.1, nil), (.automatic, 1, .stop), (.toggle, 1, nil), (.hold, 0.1, .stop)]
        as [(ActivationMode, Double, HotkeyAction?)])
    func releaseFollowsTheMode(mode: ActivationMode, duration: Double, expected: HotkeyAction?) {
        var keyboard = Keyboard(Hotkey(modifiers: [], keyCode: 96, keyLabel: "F5"), mode)
        #expect(keyboard.keyDown(96) == (.start, true))
        keyboard.wait(duration)
        #expect(keyboard.keyUp(96) == (expected, true))
    }

    @Test func autoRepeatIsSwallowed() {
        var keyboard = Keyboard(hotkey)
        _ = keyboard.press(.leftControl)
        #expect(keyboard.keyDown(space) == (.start, true))
        for _ in 0 ..< 5 {
            keyboard.wait(0.1)
            #expect(keyboard.keyDown(space, isRepeat: true) == (nil, true))
        }
        #expect(keyboard.keyUp(space) == (.stop, true))
        #expect(keyboard.keyUp(space) == (nil, false))
    }

    @Test func releasingTheModifierFirstStillBelongsToTheShortcut() {
        var keyboard = Keyboard(hotkey)
        _ = keyboard.press(.leftControl)
        #expect(keyboard.keyDown(space) == (.start, true))
        keyboard.wait(1)
        #expect(keyboard.release(.leftControl) == nil)
        // Otherwise the held key would type spaces into the document.
        #expect(keyboard.keyDown(space, isRepeat: true) == (nil, true))
        #expect(keyboard.keyUp(space) == (.stop, true))
        #expect(keyboard.keyDown(space) == (nil, false))
    }

    @Test(arguments: [[], .rightControl, [.leftControl, .leftShift]] as [ModifierKeys])
    func needsExactlyItsModifiers(keys: ModifierKeys) {
        var keyboard = Keyboard(hotkey)
        _ = keyboard.press(keys)
        #expect(keyboard.keyDown(space) == (nil, false))
        #expect(keyboard.keyUp(space) == (nil, false))
    }

    @Test func otherKeysPassThrough() {
        var keyboard = Keyboard(hotkey)
        _ = keyboard.press(.leftControl)
        #expect(keyboard.keyDown(letterA) == (nil, false))
        #expect(keyboard.keyDown(space) == (.start, true))
        #expect(keyboard.keyDown(letterA) == (nil, false))
        #expect(keyboard.keyUp(letterA) == (nil, false))
        #expect(keyboard.isRecording)
    }

    @Test func modifiersAloneDoNothing() {
        var keyboard = Keyboard(Hotkey(modifiers: chord, keyCode: space, keyLabel: "Space"))
        #expect(keyboard.press(chord) == nil)
        keyboard.wait(1)
        #expect(keyboard.release(chord) == nil)
    }
}
