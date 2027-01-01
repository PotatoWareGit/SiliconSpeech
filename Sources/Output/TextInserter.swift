import AppKit
import Carbon.HIToolbox

enum InsertionMethod: String, Codable, CaseIterable, Sendable {
    /// Pastes through the clipboard, then puts back what was there.
    case paste
    /// Types the characters. Slower, for apps that block pasting.
    case type
    /// Only copies.
    case copy
}

/// Puts the finished text into whatever app the user is in.
@MainActor
final class TextInserter {
    enum Outcome: Equatable {
        case inserted
        /// Nothing took the text, and it's on the clipboard.
        case copied
        /// Nothing took the text, and the user has copied something else since.
        case missed
    }

    /// Marks events made here, so the shortcut monitor ignores them.
    nonisolated static let eventMarker: Int64 = 0x5353_5045

    /// Restoring the previous clipboard too early pastes the old content instead of the text.
    /// Rather than guessing a delay, the text is handed over on request: when the receiving app
    /// reads it, this object is asked for it, and only then is the old clipboard put back.
    private final class Provider: NSObject, NSPasteboardItemDataProvider {
        let text: String
        private(set) var wasRead = false

        init(text: String) { self.text = text }

        func pasteboard(_ pasteboard: NSPasteboard?, item: NSPasteboardItem, provideDataForType type: NSPasteboard.PasteboardType) {
            item.setString(text, forType: type)
            wasRead = true
        }
    }

    private struct Snapshot {
        let change: Int
        let items: [[(NSPasteboard.PasteboardType, Data)]]
    }

    private var snapshot: Snapshot?
    /// The clipboard to put back, and the change count that shows nobody has copied since.
    private var pending: (change: Int, items: Snapshot)?
    private var restoreTask: Task<Void, Never>?
    private var lastInsertion: Task<Outcome, Never>?

    /// Remembers the clipboard. Reading it can take a while, for example with a large image, so
    /// this is done when recording starts instead of when the text is ready.
    func prepare(method: InsertionMethod) {
        guard method == .paste else { return }
        restore()
        let pasteboard = NSPasteboard.general
        guard snapshot?.change != pasteboard.changeCount else { return }
        snapshot = nil
        let items = pasteboard.pasteboardItems ?? []
        // Something copied on an iPhone would have to be fetched over the network first.
        guard !items.contains(where: { $0.types.contains(.init("com.apple.is-remote-clipboard")) }) else { return }
        let contents = items.map { item in
            item.types.compactMap { type in item.data(forType: type).map { (type, $0) } }
        }
        // If macOS doesn't let the app read the clipboard, there is nothing to put back, and
        // clearing it would only make things worse.
        guard contents.allSatisfy({ !$0.isEmpty }) else { return }
        snapshot = Snapshot(change: pasteboard.changeCount, items: contents)
    }

    private func restore() {
        restoreTask?.cancel()
        restoreTask = nil
        defer { pending = nil }
        let pasteboard = NSPasteboard.general
        guard let pending, pasteboard.changeCount == pending.change else { return }
        pasteboard.clearContents()
        pasteboard.writeObjects(pending.items.items.map { contents in
            let item = NSPasteboardItem()
            for (type, data) in contents { item.setData(data, forType: type) }
            return item
        })
    }

    /// One text after the other: a second dictation can be ready before the first is typed out.
    func insert(_ text: String, method: InsertionMethod) async -> Outcome {
        let previous = lastInsertion
        let insertion = Task {
            _ = await previous?.value
            return await insertNow(text, method: method)
        }
        lastInsertion = insertion
        return await insertion.value
    }

    private func insertNow(_ text: String, method: InsertionMethod) async -> Outcome {
        // With a password field active, macOS hides keystrokes from other apps and the text
        // would end up somewhere the user can't see.
        guard method != .copy, AXIsProcessTrusted(), !IsSecureEventInputEnabled() else {
            copy(text)
            return .copied
        }
        await waitForModifierRelease()
        if method == .type {
            await type(text)
            return .inserted
        }
        return await paste(text)
    }

    func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    private func paste(_ text: String) async -> Outcome {
        prepare(method: .paste)
        let pasteboard = NSPasteboard.general
        let previous = snapshot
        snapshot = nil
        let provider = Provider(text: text)
        let item = NSPasteboardItem()
        item.setDataProvider(provider, forTypes: [.string])
        // Clipboard managers skip items marked like this. See nspasteboard.org.
        item.setString("", forType: .init("org.nspasteboard.TransientType"))
        item.setString("", forType: .init("org.nspasteboard.AutoGeneratedType"))
        pasteboard.clearContents()
        pasteboard.writeObjects([item])
        let change = pasteboard.changeCount

        press(key: Self.keyCode(for: "v") ?? UInt16(kVK_ANSI_V), flags: .maskCommand)

        for _ in 0 ..< 100 where !provider.wasRead {
            try? await Task.sleep(for: .milliseconds(20))
        }
        guard provider.wasRead else {
            // Nothing took the text, so leave it on the clipboard instead of losing it.
            guard pasteboard.changeCount == change else { return .missed }
            copy(text)
            return .copied
        }
        if let previous {
            pending = (change, previous)
            restoreTask = Task {
                // The first reader may have been a clipboard tool, with the real one still to
                // come. Waiting is harmless: anything the user copies meanwhile wins.
                try? await Task.sleep(for: .seconds(2))
                if !Task.isCancelled { restore() }
            }
        }
        return .inserted
    }

    private func type(_ text: String) async {
        let source = CGEventSource(stateID: .privateState)
        var units: [UniChar] = []
        func flush() {
            for isDown in [true, false] {
                let event = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: isDown)
                event?.flags = []
                event?.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
                event?.setIntegerValueField(.eventSourceUserData, value: Self.eventMarker)
                event?.post(tap: .cghidEventTap)
            }
            units = []
        }
        // An event carries up to 20 UTF-16 units. Whole characters stay together.
        for character in text {
            if units.count + character.utf16.count > 20 {
                flush()
                try? await Task.sleep(for: .milliseconds(6))
            }
            units += Array(character.utf16)
        }
        if !units.isEmpty { flush() }
    }

    private func press(key: UInt16, flags: CGEventFlags) {
        let source = CGEventSource(stateID: .privateState)
        for isDown in [true, false] {
            let event = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: isDown)
            event?.flags = flags
            event?.setIntegerValueField(.eventSourceUserData, value: Self.eventMarker)
            event?.post(tap: .cghidEventTap)
        }
    }

    /// With ⌃ or ⌥ from the shortcut still down, ⌘V would be a different command.
    private func waitForModifierRelease() async {
        let modifiers: CGEventFlags = [.maskControl, .maskAlternate, .maskCommand, .maskShift]
        for _ in 0 ..< 75 {
            if CGEventSource.flagsState(.combinedSessionState).isDisjoint(with: modifiers) { return }
            try? await Task.sleep(for: .milliseconds(20))
        }
    }

    /// The key that types `character` with ⌘ held, which isn't always where it is on a US keyboard.
    private static func keyCode(for character: String) -> UInt16? {
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let pointer = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return nil }
        let data = Unmanaged<CFData>.fromOpaque(pointer).takeUnretainedValue() as Data
        return data.withUnsafeBytes { bytes in
            guard let layout = bytes.bindMemory(to: UCKeyboardLayout.self).baseAddress else { return nil }
            return (0 ..< 128).first { code in
                var deadKeys: UInt32 = 0
                var length = 0
                var characters = [UniChar](repeating: 0, count: 4)
                let status = UCKeyTranslate(
                    layout, code, UInt16(kUCKeyActionDown), UInt32(cmdKey >> 8), UInt32(LMGetKbdType()),
                    OptionBits(kUCKeyTranslateNoDeadKeysMask), &deadKeys, 4, &length, &characters)
                return status == noErr && String(utf16CodeUnits: characters, count: length) == character
            }
        }
    }
}
