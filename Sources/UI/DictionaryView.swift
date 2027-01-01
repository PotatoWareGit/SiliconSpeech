import SwiftUI

struct DictionaryView: View {
    @Environment(AppSettings.self) private var settings
    @FocusState private var focused: UUID?

    var body: some View {
        @Bindable var settings = settings
        Form {
            Section {
                ForEach($settings.rules) { $rule in
                    HStack {
                        TextField("Heard", text: $rule.phrase, prompt: Text("silicon speech"))
                            .focused($focused, equals: rule.id)
                        Image(systemName: "arrow.right").foregroundStyle(.tertiary).accessibilityHidden(true)
                        TextField("Written", text: $rule.replacement, prompt: Text("SiliconSpeech"))
                        Button("Delete", systemImage: "minus.circle") { settings.rules.removeAll { $0.id == rule.id } }
                            .labelStyle(.iconOnly)
                            .buttonStyle(.borderless)
                            .help("Delete")
                    }
                    .labelsHidden()
                }
                Button("Add Word", systemImage: "plus", action: add)
            } footer: {
                Text("When the model writes the word on the left, SiliconSpeech replaces it with the one on the right. Capital letters don't matter, and only whole words are replaced.")
            }
        }
        .formStyle(.grouped)
        .opacity(settings.rules.isEmpty ? 0 : 1)
        .overlay {
            if settings.rules.isEmpty {
                ContentUnavailableView {
                    Label("No Words Yet", systemImage: "character.book.closed")
                } description: {
                    Text("Add a name or word the model keeps getting wrong, and how it should be written.")
                } actions: {
                    Button("Add Word", action: add)
                }
            }
        }
        .navigationTitle("Dictionary")
    }

    private func add() {
        let rule = ReplacementRule()
        settings.rules.append(rule)
        focused = rule.id
    }
}
