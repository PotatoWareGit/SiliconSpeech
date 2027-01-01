import AppKit
import Carbon.HIToolbox
import SwiftUI

/// Shows the shortcut, and records a new one when clicked.
struct ShortcutRecorder: View {
    @Environment(AppModel.self) private var model
    @Environment(AppSettings.self) private var settings
    @State private var eventMonitor: Any?
    /// The largest set of modifiers held since recording began.
    @State private var held: ModifierKeys = []

    private var isRecording: Bool { eventMonitor != nil }

    var body: some View {
        HStack {
            if settings.hotkey != .standard && !isRecording {
                Button("Reset", systemImage: "arrow.counterclockwise") { save(.standard) }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .help("Back to left ⌃ and left ⌥")
            }
            Button {
                isRecording ? stop() : start()
            } label: {
                HStack(spacing: 5) {
                    if isRecording && held.isEmpty {
                        Text("Press keys…").foregroundStyle(.secondary)
                    } else {
                        ForEach(isRecording ? held.labels : settings.hotkey.labels, id: \.self) { KeyCap(label: $0) }
                    }
                }
                .frame(minWidth: 110)
            }
            .help("Click, then press the new shortcut")
            .accessibilityLabel("Dictation shortcut")
            .accessibilityValue(isRecording ? "Press the new shortcut, or Escape to cancel" : spokenKeys)
        }
        .onDisappear(perform: stop)
        // Otherwise the shortcut would stay off until the user comes back.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in stop() }
    }

    private var spokenKeys: String {
        ["⌃": "Control", "⌥": "Option", "⇧": "Shift", "⌘": "Command"]
            .reduce(settings.hotkey.labels.joined(separator: ", ")) { $0.replacing($1.key, with: $1.value) }
    }

    private func start() {
        held = []
        model.dictation.monitor.isPaused = true
        eventMonitor = NSEvent.addLocalMonitorForEvents(matching: [.flagsChanged, .keyDown]) { event in
            handle(event)
            return nil
        }
    }

    private func stop() {
        if let eventMonitor { NSEvent.removeMonitor(eventMonitor) }
        eventMonitor = nil
        model.dictation.monitor.isPaused = false
    }

    private func save(_ hotkey: Hotkey) {
        settings.hotkey = hotkey
        model.applyHotkey()
        stop()
    }

    private func handle(_ event: NSEvent) {
        let modifiers = ModifierKeys(eventFlags: UInt64(event.modifierFlags.rawValue))
        if event.type == .flagsChanged {
            if modifiers.isEmpty, !held.isEmpty { return save(Hotkey(modifiers: held)) }
            held.formUnion(modifiers)
            return
        }
        if event.keyCode == kVK_Escape { return stop() }
        let plain = modifiers.subtracting(.function)
        let label = Self.label(for: event)
        // A letter on its own would make it impossible to type.
        let isFunctionKey = label.hasPrefix("F") && label.count > 1
        guard isFunctionKey || !plain.subtracting([.leftShift, .rightShift]).isEmpty else { return NSSound.beep() }
        save(Hotkey(modifiers: plain, keyCode: event.keyCode, keyLabel: label))
    }

    private static func label(for event: NSEvent) -> String {
        let special: [Int: String] = [
            kVK_Space: "Space", kVK_Return: "↩", kVK_Tab: "⇥", kVK_Delete: "⌫", kVK_ForwardDelete: "⌦",
            kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
            kVK_Home: "↖", kVK_End: "↘", kVK_PageUp: "⇞", kVK_PageDown: "⇟",
            kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6", kVK_F7: "F7",
            kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12", kVK_F13: "F13",
            kVK_F14: "F14", kVK_F15: "F15", kVK_F16: "F16", kVK_F17: "F17", kVK_F18: "F18", kVK_F19: "F19",
        ]
        return special[Int(event.keyCode)] ?? event.characters(byApplyingModifiers: [])?.uppercased() ?? "Key \(event.keyCode)"
    }
}

struct KeyCap: View {
    let label: String

    var body: some View {
        Text(label)
            .font(.system(.callout, design: .rounded).weight(.medium))
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(.quaternary, in: .rect(cornerRadius: 6))
    }
}
