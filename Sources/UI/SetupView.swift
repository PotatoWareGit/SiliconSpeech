import SwiftUI

/// First launch: permissions and a model, on one page.
struct SetupView: View {
    @Environment(AppModel.self) private var model
    @Environment(AppSettings.self) private var settings
    @Environment(ModelManager.self) private var models

    private let catalog = Array(ModelCatalog.models.prefix(2))

    var body: some View {
        @Bindable var settings = settings
        VStack(spacing: 0) {
            VStack(spacing: 8) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 84, height: 84)
                Text("Welcome to SiliconSpeech").font(.title.bold())
                Text("Talk, and the text appears in any app. Everything stays on your Mac.")
                    .foregroundStyle(.secondary)
            }
            .padding(.top, 28)

            Form {
                Section { PermissionRows() }
                Section {
                    if let selected = models.selected {
                        LabeledContent {
                            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).imageScale(.large)
                                .accessibilityLabel("Ready")
                        } label: {
                            Text(ModelCatalog.displayName(selected.repository))
                            Text(selected.isShared ? "Already on your Mac" : "Downloaded")
                        }
                    } else {
                        ForEach(catalog) { ModelChoice(model: $0) }
                    }
                }
                Section { LabeledContent("Shortcut") { ShortcutRecorder() } }
            }
            .formStyle(.grouped)
            .scrollDisabled(true)
            .fixedSize(horizontal: false, vertical: true)

            HStack {
                // Downloads go on in the background, so nobody has to wait here.
                Button("Later") { settings.finishedSetup = true }.buttonStyle(.glass)
                Spacer()
                Button("Start Dictating") { settings.finishedSetup = true }
                    .buttonStyle(.glassProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!model.isReady)
            }
            .controlSize(.large)
            .padding(20)
        }
        .frame(width: 520)
    }
}

private struct ModelChoice: View {
    let model: CatalogModel
    @Environment(ModelManager.self) private var models

    var body: some View {
        let variant = model.variants[0]
        LabeledContent {
            if let progress = models.downloads[variant.repository] {
                ProgressView(value: progress).frame(width: 110)
            } else {
                Button("Download") { models.download(variant.repository, thenSelect: true) }
                    .accessibilityLabel("Download \(model.name)")
            }
        } label: {
            Text(model.name)
            Text("\(model.summary) \((Int64(variant.megabytes) * 1_000_000).formatted(.byteCount(style: .file)))")
            if let message = models.downloadErrors[variant.repository] { Text(message).foregroundStyle(.red) }
        }
    }
}
