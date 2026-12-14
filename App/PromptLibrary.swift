import SwiftUI

struct SavedPrompt: Codable, Equatable, Identifiable {
    var id = UUID()
    var name: String
    var body: String

    static let examples = [
        SavedPrompt(name: "summarize", body: "Summarize the following in three key points:\n"),
        SavedPrompt(name: "polish", body: "Improve the wording while keeping my tone:\n"),
        SavedPrompt(name: "plan", body: "Break this into small steps and suggest where to start:\n")
    ]

    static func validName(_ name: String) -> Bool {
        !name.isEmpty && name.count <= 32 && name.allSatisfy {
            $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_"
        }
    }
}

@MainActor @Observable
final class PromptLibrary {
    private let defaults: UserDefaults?
    private var key: String?
    private(set) var prompts: [SavedPrompt] = []

    init(defaults: UserDefaults?) { self.defaults = defaults }

    func selectConversation(_ conversation: String?) {
        let newKey = conversation.map { "prompts." + $0 }
        guard key != newKey else { return }
        key = newKey
        guard let key else { prompts = []; return }
        prompts = defaults?.data(forKey: key).flatMap {
            try? JSONDecoder().decode([SavedPrompt].self, from: $0)
        } ?? SavedPrompt.examples
    }

    func matches(_ text: String) -> [SavedPrompt] {
        guard text.first == "/", text.utf8.count <= 132 else { return [] }
        let query = text.dropFirst().lowercased()
        return prompts.filter { $0.name.lowercased().hasPrefix(query) }
    }

    func canSave(_ prompt: SavedPrompt) -> Bool {
        key != nil && SavedPrompt.validName(prompt.name)
            && !prompt.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !prompts.contains { $0.id != prompt.id && $0.name.lowercased() == prompt.name.lowercased() }
    }

    func save(_ prompt: SavedPrompt) {
        guard canSave(prompt) else { return }
        if let index = prompts.firstIndex(where: { $0.id == prompt.id }) { prompts[index] = prompt }
        else { prompts.append(prompt) }
        persist()
    }

    func remove(_ prompt: SavedPrompt) {
        prompts.removeAll { $0.id == prompt.id }
        persist()
    }

    private func persist() {
        guard let key, let data = try? JSONEncoder().encode(prompts) else { return }
        defaults?.set(data, forKey: key)
    }
}

struct PromptManager: View {
    let library: PromptLibrary
    @Environment(\.dismiss) private var dismiss
    @State private var editing: SavedPrompt?
    @State private var deleting: SavedPrompt?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Reusable Prompts").font(.headline)
                Spacer()
                Button("New Prompt", systemImage: "plus") { editing = SavedPrompt(name: "", body: "") }
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            Text("Start a draft with / to insert a prompt. Saved on this Mac for this conversation.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            List(library.prompts) { prompt in
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("/" + prompt.name).fontWeight(.medium)
                        Text(prompt.body).foregroundStyle(.secondary).lineLimit(2)
                    }
                    Spacer()
                    Button("Edit") { editing = prompt }
                    Button("Delete", systemImage: "trash", role: .destructive) { deleting = prompt }
                        .labelStyle(.iconOnly)
                }.padding(.vertical, 5)
            }
            .overlay { if library.prompts.isEmpty { Text("No prompts yet").foregroundStyle(.secondary) } }
        }
        .padding(18).frame(width: 420, height: 350)
        .sheet(item: $editing) { PromptEditor(library: library, prompt: $0) }
        .confirmationDialog("Delete this prompt?", isPresented: Binding(
            get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting) { prompt in
                Button("Delete /\(prompt.name)", role: .destructive) { library.remove(prompt) }
            }
    }
}

private struct PromptEditor: View {
    let library: PromptLibrary
    @State var prompt: SavedPrompt
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Prompt").font(.headline)
            HStack { Text("/"); TextField("Shortcut name", text: $prompt.name) }
            Text("Choose a unique name using up to 32 letters, numbers, hyphens or underscores.")
                .font(.caption).foregroundStyle(.secondary)
            TextEditor(text: $prompt.body).font(.body).border(.quaternary)
                .accessibilityLabel("Prompt text")
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") { library.save(prompt); dismiss() }
                    .keyboardShortcut(.defaultAction).disabled(!library.canSave(prompt))
            }
        }.padding(18).frame(width: 385, height: 300)
    }
}
