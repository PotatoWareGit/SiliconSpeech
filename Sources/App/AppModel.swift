import AppKit
import AVFoundation
import Observation

enum SidebarPage: String, CaseIterable, Identifiable {
    case history = "History"
    case models = "Models"
    case dictionary = "Dictionary"
    case settings = "Settings"

    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .history: "clock"
        case .models: "cpu"
        case .dictionary: "character.book.closed"
        case .settings: "gearshape"
        }
    }
}

/// Ties the parts of the app together and watches the permissions they need.
@MainActor @Observable
final class AppModel {
    let settings: AppSettings
    let models: ModelManager
    let dictation: DictationController
    var page = SidebarPage.history

    private(set) var canUseMicrophone = false
    private(set) var canControlKeyboard = false
    @ObservationIgnored var openMainWindow: () -> Void = {}
    @ObservationIgnored private var pill: PillPanel?

    init() {
        let settings = AppSettings()
        let models = ModelManager(settings: settings)
        self.settings = settings
        self.models = models
        dictation = DictationController(settings: settings, models: models)
    }

    var isReady: Bool { canUseMicrophone && canControlKeyboard && models.selected != nil }

    func launch() {
        pill = PillPanel(dictation: dictation)
        dictation.onNeedsSetup = { [weak self] in self?.showSetup() }
        models.warmUp()
        Task {
            while true {
                checkPermissions()
                // The shortcut has to come alive as soon as access is granted. Once it has,
                // an occasional look is enough to notice that access was taken away.
                try? await Task.sleep(for: .seconds(isReady ? 10 : 1))
            }
        }
    }

    func showWindow() {
        NSApp.setActivationPolicy(.regular)
        openMainWindow()
        NSApp.activate()
    }

    /// Opens the page where whatever is missing can be fixed.
    func showSetup() {
        page = models.selected == nil ? .models : .settings
        showWindow()
    }

    func applyHotkey() {
        dictation.monitor.configure(hotkey: settings.hotkey, mode: settings.activation)
    }

    // MARK: Permissions

    func checkPermissions() {
        let microphone = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        if canUseMicrophone != microphone { canUseMicrophone = microphone }
        let keyboard = AXIsProcessTrusted() && dictation.monitor.start()
        if canControlKeyboard != keyboard { canControlKeyboard = keyboard }
    }

    func requestMicrophone() {
        if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
            Task {
                _ = await AVCaptureDevice.requestAccess(for: .audio)
                checkPermissions()
            }
        } else {
            openPrivacySettings("Microphone")
        }
    }

    func requestKeyboard() {
        // Adds the app to the list in System Settings, so the user only has to switch it on.
        let prompt = "AXTrustedCheckOptionPrompt"
        if !AXIsProcessTrustedWithOptions([prompt: true] as CFDictionary) { openPrivacySettings("Accessibility") }
    }

    private func openPrivacySettings(_ section: String) {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_\(section)")!)
    }
}
