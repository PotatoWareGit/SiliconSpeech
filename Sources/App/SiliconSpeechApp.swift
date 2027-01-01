import SwiftData
import SwiftUI

@main
struct SiliconSpeechApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate

    var body: some Scene {
        Window("SiliconSpeech", id: "main") {
            MainView()
                .environment(delegate.model)
                .environment(delegate.model.settings)
                .environment(delegate.model.models)
                .environment(delegate.model.dictation)
                .modelContainer(HistoryStore.container)
        }
        .defaultSize(width: 860, height: 600)
        .defaultLaunchBehavior(delegate.model.settings.finishedSetup ? .suppressed : .presented)
        .restorationBehavior(.disabled)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandGroup(replacing: .appSettings) {
                Button("Settings…") { show(.settings) }.keyboardShortcut(",")
            }
            CommandGroup(replacing: .help) {
                Link("SiliconSpeech on GitHub", destination: URL(string: "https://github.com/PotatoWareGit/SiliconSpeech")!)
            }
            CommandGroup(before: .sidebar) {
                ForEach(Array(SidebarPage.allCases.enumerated()), id: \.element) { index, page in
                    Button(LocalizedStringKey(page.rawValue)) { show(page) }
                        .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")))
                }
                Divider()
            }
        }

        MenuBarExtra {
            MenuContent()
                .environment(delegate.model)
                .environment(delegate.model.settings)
                .environment(delegate.model.models)
                .environment(delegate.model.dictation)
        } label: {
            MenuBarLabel(model: delegate.model)
        }
    }

    private func show(_ page: SidebarPage) {
        delegate.model.page = page
        delegate.model.showWindow()
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = AppModel()

    func applicationDidFinishLaunching(_ notification: Notification) { model.launch() }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    /// Opening the app again while it runs in the menu bar.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if !hasVisibleWindows { model.showWindow() }
        return true
    }
}

/// The menu bar symbol. It's always on screen, so it also lends the app its way to open windows.
private struct MenuBarLabel: View {
    let model: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Image(systemName: model.dictation.phase.isCapturing ? "waveform.circle.fill" : "waveform")
            .accessibilityLabel("SiliconSpeech")
            .onAppear { model.openMainWindow = { openWindow(id: "main") } }
    }
}

private struct MenuContent: View {
    @Environment(AppModel.self) private var model
    @Environment(AppSettings.self) private var settings
    @Environment(ModelManager.self) private var models
    @Environment(DictationController.self) private var dictation

    var body: some View {
        @Bindable var settings = settings
        if !model.isReady {
            Button("Finish Setup…") { model.showSetup() }
            Divider()
        }
        Button(dictation.phase.isCapturing ? "Stop Dictation" : "Start Dictation") { dictation.toggle() }
            .disabled(dictation.phase == .transcribing)
        if dictation.phase.isCapturing {
            Button("Cancel Dictation") { dictation.cancel() }
        }
        if dictation.canRetry {
            Button("Retry Last Dictation") { dictation.retry() }
        }
        Button("Copy Last Dictation") { dictation.copyLast() }
            .disabled(dictation.lastText == nil)
        Divider()
        Picker("Language", selection: $settings.language) {
            Text("Detect Automatically").tag(String?.none)
            Divider()
            ForEach(Languages.codes, id: \.self) { Text(Languages.name($0)).tag(String?.some($0)) }
        }
        Picker("Microphone", selection: $settings.microphoneID) {
            Text("System Default").tag(String?.none)
            Divider()
            ForEach(Microphone.available()) { Text($0.name).tag(String?.some($0.id)) }
            MissingMicrophone()
        }
        Picker("Model", selection: Binding(get: { settings.modelRepository }, set: { models.select($0) })) {
            ForEach(models.installed.keys.sorted(), id: \.self) { Text(ModelCatalog.displayName($0)).tag($0) }
        }
        Divider()
        Button("Open SiliconSpeech") { model.showWindow() }
        Button("Quit SiliconSpeech") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }
}
