import SwiftUI

struct ModelsView: View {
    @Environment(ModelManager.self) private var models
    @Environment(AppSettings.self) private var settings
    @State private var newRepository = ""

    var body: some View {
        Form {
            Section { CurrentModelRow() }
            Section("Library") {
                ForEach(ModelCatalog.models) { CatalogRow(model: $0) }
            }
            Section {
                ForEach(models.customRepositories, id: \.self) { repository in
                    LabeledContent {
                        ModelActions(repository: repository)
                    } label: {
                        Text(repository)
                        DownloadErrorText(repository: repository)
                    }
                }
                HStack {
                    TextField("Repository", text: $newRepository, prompt: Text("owner/model"))
                        .labelsHidden()
                        .onSubmit(add)
                    Button("Download", action: add).disabled(ModelCatalog.repository(from: newRepository) == nil)
                }
            } header: {
                Text("From Hugging Face")
            } footer: {
                Text("Any MLX speech model that mlx-audio-swift supports. Only add models from people you trust.")
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Models")
        .onAppear { models.refresh() }
    }

    private func add() {
        guard let repository = ModelCatalog.repository(from: newRepository) else { return }
        models.download(repository)
        newRepository = ""
    }
}

private struct CurrentModelRow: View {
    @Environment(ModelManager.self) private var models
    @Environment(AppSettings.self) private var settings

    private var status: String {
        guard models.selected != nil else { return "Not downloaded" }
        return switch models.loadState {
        case .ready:
            models.speeds[settings.modelRepository].map { "Ready · \($0.formatted(.number.precision(.fractionLength(0))))× real time" } ?? "Ready"
        case .loading: "Loading…"
        case .unloaded: "Loads when you start dictating"
        case let .failed(message): message
        }
    }

    var body: some View {
        LabeledContent {
            if models.benchmarking != nil {
                ProgressView().controlSize(.small)
            } else {
                Button("Test Speed") { Task { await models.benchmark() } }
                    .disabled(models.selected == nil || models.loadState == .loading)
            }
        } label: {
            Text(ModelCatalog.displayName(settings.modelRepository)).font(.headline)
            Text(status)
        }
    }
}

private struct CatalogRow: View {
    let model: CatalogModel
    @Environment(ModelManager.self) private var models
    @Environment(AppSettings.self) private var settings
    @State private var choice: String?

    /// The picked variant, else the one in use, else one that's installed, else the best.
    private var variant: ModelVariant {
        func matching(_ test: (ModelVariant) -> Bool) -> ModelVariant? { model.variants.first(where: test) }
        return matching { $0.repository == choice }
            ?? matching { $0.repository == settings.modelRepository }
            ?? matching { models.installed[$0.repository] != nil }
            ?? model.variants[0]
    }

    var body: some View {
        LabeledContent {
            HStack {
                if model.variants.count > 1 {
                    Picker("Version", selection: Binding(get: { variant.repository }, set: { choice = $0 })) {
                        ForEach(model.variants) { Text($0.label).tag($0.repository) }
                    }
                    .labelsHidden()
                    .fixedSize()
                    .disabled(models.downloads[variant.repository] != nil)
                }
                ModelActions(repository: variant.repository)
            }
        } label: {
            Text(model.name)
            Text(model.summary)
            Text("\(model.languages) · \((Int64(variant.megabytes) * 1_000_000).formatted(.byteCount(style: .file)))")
            DownloadErrorText(repository: variant.repository)
        }
    }
}

private struct ModelActions: View {
    let repository: String
    @Environment(ModelManager.self) private var models
    @Environment(AppSettings.self) private var settings
    @State private var isConfirmingDelete = false

    private var name: String { ModelCatalog.displayName(repository) }

    var body: some View {
        if let progress = models.downloads[repository] {
            HStack(spacing: 8) {
                ProgressView(value: progress).frame(width: 90)
                Text(progress, format: .percent.precision(.fractionLength(0)))
                    .font(.caption.monospacedDigit())
                    .frame(width: 34, alignment: .trailing)
                Button("Cancel", systemImage: "xmark.circle.fill") { models.cancelDownload(repository) }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .help("Cancel")
                    .accessibilityLabel("Cancel download of \(name)")
            }
        } else if let model = models.installed[repository] {
            HStack {
                if repository == settings.modelRepository {
                    Label("In Use", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                } else {
                    Button("Use") { models.select(repository) }.accessibilityLabel("Use \(name)")
                }
                Menu("More", systemImage: "ellipsis") {
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([model.directory]) }
                    if model.isShared {
                        Text("Shared with other Hugging Face apps")
                    } else {
                        Button("Delete…", role: .destructive) { isConfirmingDelete = true }
                    }
                }
                .labelStyle(.iconOnly)
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .accessibilityLabel("More for \(name)")
            }
            .confirmationDialog("Delete \(name)?", isPresented: $isConfirmingDelete) {
                Button("Delete", role: .destructive) { models.delete(repository) }
            } message: {
                Text("You can download it again at any time.")
            }
        } else {
            Button("Download") { models.download(repository) }.accessibilityLabel("Download \(name)")
        }
    }
}

private struct DownloadErrorText: View {
    let repository: String
    @Environment(ModelManager.self) private var models

    var body: some View {
        if let message = models.downloadErrors[repository] {
            HStack {
                Text(message).foregroundStyle(.red)
                Button("Dismiss") { models.dismissError(repository) }.buttonStyle(.link)
            }
        }
    }
}
