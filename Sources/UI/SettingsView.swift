import ServiceManagement
import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(AppSettings.self) private var settings
    @Environment(ModelManager.self) private var models
    @State private var opensAtLogin = SMAppService.mainApp.status == .enabled
    @State private var loginError: String?

    var body: some View {
        @Bindable var settings = settings
        Form {
            if !model.canUseMicrophone || !model.canControlKeyboard {
                Section("Permissions") { PermissionRows() }
            }
            Section("Shortcut") {
                LabeledContent("Dictate") { ShortcutRecorder() }
                Picker("When pressed", selection: $settings.activation) {
                    Text("Tap to start and stop, or hold to talk").tag(ActivationMode.automatic)
                    Text("Tap to start and stop").tag(ActivationMode.toggle)
                    Text("Hold to talk").tag(ActivationMode.hold)
                }
                LabeledContent("Cancel", value: "esc")
            }
            Section("Speech") {
                Picker("Language", selection: $settings.language) {
                    Text("Detect automatically").tag(String?.none)
                    Divider()
                    ForEach(Languages.codes, id: \.self) { Text(Languages.name($0)).tag(String?.some($0)) }
                }
                if settings.language == nil {
                    Picker(selection: $settings.shortClipLanguage) {
                        Text("Detect automatically").tag(String?.none)
                        Divider()
                        ForEach(Languages.codes, id: \.self) { Text(Languages.name($0)).tag(String?.some($0)) }
                    } label: {
                        Text("Language for short dictations")
                        Text("Under 4 seconds there's too little speech to detect it reliably.")
                    }
                }
                Picker("Microphone", selection: $settings.microphoneID) {
                    Text("System default").tag(String?.none)
                    Divider()
                    ForEach(Microphone.available()) { Text($0.name).tag(String?.some($0.id)) }
                    MissingMicrophone()
                }
                Toggle(isOn: $settings.removesFillers) {
                    Text("Leave out fillers")
                    Text("Skips “um” and repeated words. Works with Cohere Transcribe 2.")
                }
                Toggle("Show text while talking", isOn: $settings.showsPreview)
            }
            Section("Text") {
                Picker("Insert by", selection: $settings.insertion) {
                    Text("Pasting").tag(InsertionMethod.paste)
                    Text("Typing").tag(InsertionMethod.type)
                    Text("Copying only").tag(InsertionMethod.copy)
                }
                Toggle("Add a space at the end", isOn: $settings.addsSpace)
                Toggle(isOn: $settings.savesHistory) {
                    Text("Keep history")
                    Text("Only text, only on this Mac. Audio is never saved.")
                }
            }
            Section("Model") {
                Picker("Keep in memory", selection: $settings.unloadMinutes) {
                    Text("Always").tag(Int?.none)
                    ForEach([5, 15, 60], id: \.self) { Text("For \($0) minutes after use").tag(Int?.some($0)) }
                }
                Picker(selection: $settings.precision) {
                    Text("Automatic").tag(ComputePrecision.automatic)
                    Text("As published").tag(ComputePrecision.original)
                    Text("Float16").tag(ComputePrecision.float16)
                } label: {
                    Text("Precision")
                    Text("Affects models published in bfloat16.")
                }
            }
            Section("App") {
                Toggle(isOn: $opensAtLogin) {
                    Text("Open at login")
                    if let loginError { Text(loginError).foregroundStyle(.red) }
                }
                Toggle("Play sounds", isOn: $settings.playsSounds)
                if let licenses = Bundle.main.url(forResource: "Acknowledgements", withExtension: "txt") {
                    LabeledContent("Open source licenses") {
                        Button("Show") { NSWorkspace.shared.open(licenses) }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Settings")
        .onChange(of: settings.activation) { model.applyHotkey() }
        .onChange(of: settings.precision) { models.reload() }
        .onChange(of: settings.unloadMinutes) { models.scheduleUnload() }
        .onChange(of: opensAtLogin) { _, isOn in
            guard isOn != (SMAppService.mainApp.status == .enabled) else { return }
            do {
                try isOn ? SMAppService.mainApp.register() : SMAppService.mainApp.unregister()
                loginError = nil
            } catch {
                loginError = error.localizedDescription
                opensAtLogin = !isOn
            }
        }
    }
}

/// Stands in for a chosen microphone that isn't connected, so the picker isn't empty.
struct MissingMicrophone: View {
    @Environment(AppSettings.self) private var settings

    var body: some View {
        if let id = settings.microphoneID, !Microphone.available().contains(where: { $0.id == id }) {
            Text("Not connected (using system default)").tag(String?.some(id))
        }
    }
}

struct PermissionRows: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        row("Microphone", "Hears you while you dictate.", symbol: "mic.fill",
            isGranted: model.canUseMicrophone, action: model.requestMicrophone)
        row("Accessibility", "Notices the shortcut and puts the text into other apps.", symbol: "keyboard.fill",
            isGranted: model.canControlKeyboard, action: model.requestKeyboard)
    }

    private func row(_ title: LocalizedStringKey, _ detail: LocalizedStringKey, symbol: String,
                     isGranted: Bool, action: @escaping () -> Void) -> some View {
        LabeledContent {
            if isGranted {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).imageScale(.large)
                    .accessibilityLabel("Allowed")
            } else {
                Button("Allow…", action: action)
            }
        } label: {
            Label {
                Text(title)
                Text(detail).font(.callout).foregroundStyle(.secondary)
            } icon: {
                Image(systemName: symbol)
            }
        }
    }
}
