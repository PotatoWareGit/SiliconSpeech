import SwiftData
import SwiftUI

struct HistoryView: View {
    @Environment(AppModel.self) private var model
    @Environment(AppSettings.self) private var settings
    @Environment(DictationController.self) private var dictation
    @Environment(\.modelContext) private var context
    @Query(sort: \Dictation.date, order: .reverse) private var dictations: [Dictation]
    @State private var search = ""
    @State private var selection = Set<PersistentIdentifier>()
    @State private var isConfirmingClear = false
    @State private var pendingDelete = Set<PersistentIdentifier>()
    @State private var isConfirmingDelete = false

    private var results: [Dictation] {
        search.isEmpty ? dictations : dictations.filter { $0.text.localizedStandardContains(search) }
    }

    var body: some View {
        List(selection: $selection) {
            ForEach(results) { item in
                DictationRow(item: item) { dictation.copy(item.text) }.tag(item.persistentModelID)
            }
        }
        .listStyle(.inset)
        .contextMenu(forSelectionType: PersistentIdentifier.self) { ids in
            if !ids.isEmpty {
                Button("Copy") { copy(ids) }
                Button("Delete", role: .destructive) { requestDelete(ids) }
            }
        } primaryAction: { copy($0) }
        .onDeleteCommand { requestDelete(selection) }
        .onCopyCommand { selection.isEmpty ? [] : [NSItemProvider(object: text(of: selection) as NSString)] }
        .overlay {
            if dictations.isEmpty && !model.isReady {
                ContentUnavailableView {
                    Label("Setup Isn't Finished", systemImage: "exclamationmark.triangle")
                } description: {
                    Text("SiliconSpeech needs a model and two permissions.")
                } actions: {
                    Button("Finish Setup") { model.showSetup() }
                }
            } else if dictations.isEmpty {
                ContentUnavailableView {
                    Label("No Dictations Yet", systemImage: "waveform")
                } description: {
                    Text("Press \(settings.hotkey.labels.joined(separator: " + ")) in any app and start talking.")
                }
            } else if results.isEmpty {
                ContentUnavailableView.search(text: search)
            }
        }
        .searchable(text: $search, prompt: "Search")
        .navigationTitle("History")
        .toolbar {
            Button("Clear History", systemImage: "trash") { isConfirmingClear = true }
                .disabled(dictations.isEmpty)
        }
        .confirmationDialog("Delete all dictations?", isPresented: $isConfirmingClear) {
            Button("Delete All", role: .destructive) {
                dictations.forEach(context.delete)
                try? context.save()
            }
        } message: {
            Text("This can't be undone.")
        }
        .confirmationDialog("Delete the selected dictations?", isPresented: $isConfirmingDelete) {
            Button("Delete", role: .destructive) { delete(pendingDelete) }
        } message: {
            Text("This can't be undone.")
        }
    }

    private func text(of ids: Set<PersistentIdentifier>) -> String {
        results.filter { ids.contains($0.persistentModelID) }.reversed().map(\.text).joined(separator: "\n\n")
    }

    private func copy(_ ids: Set<PersistentIdentifier>) { dictation.copy(text(of: ids)) }

    private func requestDelete(_ ids: Set<PersistentIdentifier>) {
        guard ids.count > 1 else { return delete(ids) }
        pendingDelete = ids
        isConfirmingDelete = true
    }

    private func delete(_ ids: Set<PersistentIdentifier>) {
        results.filter { ids.contains($0.persistentModelID) }.forEach(context.delete)
        try? context.save()
        selection = []
    }
}

private struct DictationRow: View {
    let item: Dictation
    let copy: () -> Void
    @State private var isHovered = false

    private var details: String {
        let words = item.text.split(whereSeparator: \.isWhitespace).count
        return [
            item.date.formatted(.relative(presentation: .named)),
            item.appName,
            "\(words) \(words == 1 ? "word" : "words")",
            "ready in \(item.delay.formatted(.number.precision(.fractionLength(1)))) s",
        ].compactMap { $0 }.joined(separator: " · ")
    }

    var body: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 5) {
                Text(item.text).lineLimit(6)
                Text(details).font(.caption).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button("Copy", systemImage: "doc.on.doc", action: copy)
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .help("Copy")
                .opacity(isHovered ? 1 : 0)
        }
        .padding(.vertical, 7)
        .onHover { isHovered = $0 }
    }
}
