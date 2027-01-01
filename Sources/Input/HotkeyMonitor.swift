import AppKit
import os

/// Watches the keyboard for the dictation shortcut in every app.
///
/// The event tap has its own thread: macOS holds back each keystroke until the tap answers,
/// so a busy main thread would otherwise make typing lag everywhere.
final class HotkeyMonitor: @unchecked Sendable {
    private struct State {
        var interpreter: HotkeyInterpreter
        var isRecording = false
        var isPaused = false
    }

    private static let escape: UInt16 = 53

    private let state: OSAllocatedUnfairLock<State>
    private let onAction: @Sendable (HotkeyAction) -> Void
    private let tap = OSAllocatedUnfairLock<CFMachPort?>(uncheckedState: nil)

    init(hotkey: Hotkey, mode: ActivationMode, onAction: @escaping @Sendable (HotkeyAction) -> Void) {
        state = OSAllocatedUnfairLock(initialState: State(interpreter: .init(hotkey: hotkey, mode: mode)))
        self.onAction = onAction
    }

    func configure(hotkey: Hotkey, mode: ActivationMode) {
        state.withLock { $0.interpreter = HotkeyInterpreter(hotkey: hotkey, mode: mode) }
    }

    var isRecording: Bool {
        get { state.withLock { $0.isRecording } }
        set { state.withLock { $0.isRecording = newValue } }
    }

    /// While a new shortcut is being recorded in Settings.
    var isPaused: Bool {
        get { state.withLock { $0.isPaused } }
        set { state.withLock { $0.isPaused = newValue } }
    }

    /// Makes sure the shortcut works. Returns false without the Accessibility permission.
    /// Call it again at any time: macOS switches the tap off when the permission is withdrawn
    /// and doesn't switch it back on by itself.
    func start() -> Bool {
        if let tap = tap.withLockUnchecked({ $0 }) {
            if CGEvent.tapIsEnabled(tap: tap) { return true }
            // Key releases may have gone unseen.
            state.withLock { $0.interpreter = HotkeyInterpreter(hotkey: $0.interpreter.hotkey, mode: $0.interpreter.mode) }
            CGEvent.tapEnable(tap: tap, enable: true)
            if CGEvent.tapIsEnabled(tap: tap) { return true }
            // This also ends the thread, whose run loop has nothing left to wait for.
            CFMachPortInvalidate(tap)
            self.tap.withLockUnchecked { $0 = nil }
        }
        let types: [CGEventType] = [.flagsChanged, .keyDown, .keyUp]
        let mask = types.reduce(CGEventMask(0)) { $0 | (1 << $1.rawValue) }
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap, eventsOfInterest: mask,
            callback: { _, type, event, context in
                let monitor = Unmanaged<HotkeyMonitor>.fromOpaque(context!).takeUnretainedValue()
                return monitor.handle(type, event) ? nil : Unmanaged.passUnretained(event)
            },
            // The monitor lives as long as the app.
            userInfo: Unmanaged.passUnretained(self).toOpaque())
        else { return false }
        self.tap.withLockUnchecked { $0 = tap }
        let thread = Thread { [self] in
            guard let tap = self.tap.withLockUnchecked({ $0 }) else { return }
            let source = CFMachPortCreateRunLoopSource(nil, tap, 0)
            CFRunLoopAddSource(CFRunLoopGetCurrent(), source, .commonModes)
            CGEvent.tapEnable(tap: tap, enable: true)
            CFRunLoopRun()
        }
        thread.name = "SiliconSpeech.hotkey"
        thread.qualityOfService = .userInteractive
        thread.start()
        return true
    }

    /// Returns true if other apps shouldn't see the event.
    private func handle(_ type: CGEventType, _ event: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap = tap.withLockUnchecked({ $0 }) { CGEvent.tapEnable(tap: tap, enable: true) }
            return false
        }
        // Skip the ⌘V and typing this app sends itself.
        guard event.getIntegerValueField(.eventSourceUserData) != TextInserter.eventMarker else { return false }
        let time = TimeInterval(event.timestamp) / 1e9
        let modifiers = ModifierKeys(eventFlags: event.flags.rawValue)
        let code = UInt16(event.getIntegerValueField(.keyboardEventKeycode))
        let isRepeat = event.getIntegerValueField(.keyboardEventAutorepeat) != 0

        let (action, consume) = state.withLock { state -> (HotkeyAction?, Bool) in
            guard !state.isPaused else { return (nil, false) }
            let isRecording = state.isRecording
            var result: (action: HotkeyAction?, consume: Bool)
            switch type {
            case .flagsChanged:
                result = (state.interpreter.modifiersChanged(to: modifiers, at: time, isRecording: isRecording), false)
            case .keyDown where code == Self.escape && isRecording:
                result = (.cancel, true)
            case .keyDown:
                // Arrow and function keys carry the Fn bit without Fn being held.
                result = state.interpreter.keyDown(
                    code, modifiers: modifiers.subtracting(.function),
                    isRepeat: isRepeat, at: time, isRecording: isRecording)
            case .keyUp:
                result = state.interpreter.keyUp(code, at: time)
            default:
                result = (nil, false)
            }
            // Keep up with fast presses without waiting for the main thread.
            switch result.action {
            case .start: state.isRecording = true
            case .stop, .cancel: state.isRecording = false
            case nil: break
            }
            return result
        }
        if let action { onAction(action) }
        return consume
    }
}
