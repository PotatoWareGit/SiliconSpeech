import Foundation

/// Modifier keys, told apart by side. The raw values are the device-dependent bits macOS
/// puts in keyboard event flags, plus the Fn bit.
struct ModifierKeys: OptionSet, Codable, Hashable, Sendable {
    let rawValue: UInt64

    static let leftControl = ModifierKeys(rawValue: 0x1)
    static let leftShift = ModifierKeys(rawValue: 0x2)
    static let rightShift = ModifierKeys(rawValue: 0x4)
    static let leftCommand = ModifierKeys(rawValue: 0x8)
    static let rightCommand = ModifierKeys(rawValue: 0x10)
    static let leftOption = ModifierKeys(rawValue: 0x20)
    static let rightOption = ModifierKeys(rawValue: 0x40)
    static let rightControl = ModifierKeys(rawValue: 0x2000)
    static let function = ModifierKeys(rawValue: 0x80_0000)

    static let all: ModifierKeys = [
        .leftControl, .rightControl, .leftOption, .rightOption,
        .leftShift, .rightShift, .leftCommand, .rightCommand, .function,
    ]

    init(rawValue: UInt64) { self.rawValue = rawValue }

    /// Reads the modifiers out of `CGEventFlags` or `NSEvent.ModifierFlags`.
    init(eventFlags: UInt64) { self.init(rawValue: eventFlags & Self.all.rawValue) }

    /// One label per key, in the order macOS writes shortcuts.
    var labels: [String] {
        let names: [(ModifierKeys, String)] = [
            (.function, "fn"), (.leftControl, "left ⌃"), (.rightControl, "right ⌃"),
            (.leftOption, "left ⌥"), (.rightOption, "right ⌥"), (.leftShift, "left ⇧"),
            (.rightShift, "right ⇧"), (.leftCommand, "left ⌘"), (.rightCommand, "right ⌘"),
        ]
        return names.filter { contains($0.0) }.map(\.1)
    }
}

/// A shortcut: either modifiers on their own, or a key with optional modifiers.
struct Hotkey: Codable, Hashable, Sendable {
    var modifiers: ModifierKeys
    var keyCode: UInt16?
    var keyLabel: String?

    static let standard = Hotkey(modifiers: [.leftControl, .leftOption])

    var labels: [String] { modifiers.labels + (keyLabel.map { [$0] } ?? []) }
}

enum ActivationMode: String, Codable, CaseIterable, Sendable {
    /// A quick press starts and stops; holding records until release.
    case automatic
    case toggle
    case hold
}

enum HotkeyAction: Equatable, Sendable { case start, stop, cancel }

/// Turns raw key events into dictation actions. It has no side effects, so every timing and
/// ordering case can be tested.
///
/// Recording starts on key down, before it's known whether the press is a tap or a hold, so
/// the first word is never cut off. If a modifier-only shortcut turns out to be the start of
/// another app's shortcut (⌃⌥ followed by an arrow key, say), the recording is cancelled.
struct HotkeyInterpreter: Sendable {
    var hotkey: Hotkey
    var mode: ActivationMode
    /// Presses at least this long count as holding.
    var holdThreshold: TimeInterval = 0.4

    private enum Phase: Equatable {
        case idle
        case pressed(since: TimeInterval, startedRecording: Bool)
        /// Another key joined in; ignore everything until all modifiers are released.
        case interrupted
    }

    private var phase = Phase.idle
    private var previousModifiers: ModifierKeys = []

    init(hotkey: Hotkey, mode: ActivationMode) {
        self.hotkey = hotkey
        self.mode = mode
    }

    mutating func modifiersChanged(to current: ModifierKeys, at time: TimeInterval, isRecording: Bool) -> HotkeyAction? {
        defer { previousModifiers = current }
        guard hotkey.keyCode == nil, !hotkey.modifiers.isEmpty else { return nil }
        switch phase {
        case .idle:
            // Only a chord that was built up by pressing counts, not what's left of a larger one.
            guard current == hotkey.modifiers, previousModifiers.isStrictSubset(of: current) else { return nil }
            phase = .pressed(since: time, startedRecording: !isRecording)
            return isRecording ? nil : .start
        case let .pressed(since, startedRecording):
            if current == hotkey.modifiers { return nil }
            if current.isStrictSuperset(of: hotkey.modifiers) {
                guard isInterruption(after: time - since, startedRecording) else { return nil }
                phase = .interrupted
                return startedRecording ? .cancel : nil
            }
            phase = current.isEmpty ? .idle : .interrupted
            return released(after: time - since, startedRecording: startedRecording)
        case .interrupted:
            if current.isEmpty { phase = .idle }
            return nil
        }
    }

    /// `consume` is true when the event belongs to the shortcut and shouldn't reach other apps.
    mutating func keyDown(
        _ code: UInt16, modifiers: ModifierKeys, isRepeat: Bool, at time: TimeInterval, isRecording: Bool
    ) -> (action: HotkeyAction?, consume: Bool) {
        if let keyCode = hotkey.keyCode {
            guard code == keyCode, modifiers == hotkey.modifiers || phase != .idle else { return (nil, false) }
            guard !isRepeat, phase == .idle else { return (nil, true) }
            phase = .pressed(since: time, startedRecording: !isRecording)
            return (isRecording ? .stop : .start, true)
        }
        guard case let .pressed(since, startedRecording) = phase,
              isInterruption(after: time - since, startedRecording) else { return (nil, false) }
        phase = .interrupted
        return (startedRecording ? .cancel : nil, false)
    }

    mutating func keyUp(_ code: UInt16, at time: TimeInterval) -> (action: HotkeyAction?, consume: Bool) {
        guard code == hotkey.keyCode, case let .pressed(since, startedRecording) = phase else { return (nil, false) }
        phase = .idle
        return (startedRecording ? released(after: time - since, startedRecording: true) : nil, true)
    }

    /// Whether another key means the chord was the start of a different shortcut. Someone who
    /// has been holding it to talk for a while just brushed a key.
    private func isInterruption(after duration: TimeInterval, _ startedRecording: Bool) -> Bool {
        !startedRecording || mode == .toggle || duration < holdThreshold
    }

    private func released(after duration: TimeInterval, startedRecording: Bool) -> HotkeyAction? {
        guard startedRecording else { return .stop }
        switch mode {
        case .toggle: return nil
        case .hold: return .stop
        case .automatic: return duration >= holdThreshold ? .stop : nil
        }
    }
}
