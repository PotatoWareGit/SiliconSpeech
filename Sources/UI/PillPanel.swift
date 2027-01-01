import AppKit
import SwiftUI

/// Floats the pill above every app and full-screen space without ever taking the focus from
/// the text field the user is dictating into.
@MainActor
final class PillPanel {
    private static let size = CGSize(width: 560, height: 220)

    private let panel: NSPanel
    private let dictation: DictationController

    init(dictation: DictationController) {
        self.dictation = dictation
        panel = NSPanel(contentRect: CGRect(origin: .zero, size: Self.size),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.isReleasedWhenClosed = false
        panel.contentView = NSHostingView(rootView: PillView().environment(dictation))
        observe()
    }

    private func observe() {
        let isVisible = withObservationTracking { dictation.phase != .idle } onChange: { [weak self] in
            Task { @MainActor in self?.observe() }
        }
        isVisible ? show() : hide()
    }

    private func show() {
        guard !panel.isVisible else { return }
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
        guard let area = screen?.visibleFrame else { return }
        panel.setFrameOrigin(CGPoint(x: area.midX - Self.size.width / 2, y: area.minY + 8))
        panel.orderFrontRegardless()
    }

    private func hide() {
        guard panel.isVisible else { return }
        Task {
            // Let the pill animate out first.
            try? await Task.sleep(for: .milliseconds(350))
            if dictation.phase == .idle { panel.orderOut(nil) }
        }
    }
}
