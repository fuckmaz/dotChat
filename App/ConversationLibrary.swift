import DotChatCore
import SwiftUI

struct MessageJump: Equatable {
    let id: String
    private let requestID = UUID()
}

struct ConversationLibrary: View {
    enum Tab: String, Identifiable {
        case saved = "Saved Messages"
        case files = "Files"
        var id: Self { self }
    }

    enum Sort: String, CaseIterable {
        case newest = "Newest first", oldest = "Oldest first", name = "A–Z"
    }

    struct Entry: Identifiable {
        struct ID: Hashable { let messageID: String; let fileID: String? }
        let message: Message
        let file: AttachmentReference?
        var id: ID { ID(messageID: message.id, fileID: file?.id) }
        var title: String {
            file?.name ?? (message.text.isEmpty ? message.attachments.first?.name ?? "" : message.text)
        }
    }

    let tab: Tab
    let model: ChatViewModel
    @Environment(\.dismiss) private var dismiss
    @State var query = ""
    @State var sort = Sort.newest

    static func entries(in messages: [Message], tab: Tab, query: String, sort: Sort) -> [Entry] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        var rows: [Entry] = []
        for message in messages {
            let bodyMatches = term.isEmpty || message.text.localizedStandardContains(term)
            switch tab {
            case .saved:
                if bodyMatches || message.attachments.contains(where: { $0.name.localizedStandardContains(term) }) {
                    rows.append(Entry(message: message, file: nil))
                }
            case .files:
                for file in message.attachments where bodyMatches || file.name.localizedStandardContains(term)
                    || file.mimeType?.localizedStandardContains(term) == true {
                    rows.append(Entry(message: message, file: file))
                }
            }
        }
        return rows.sorted { a, b in
            switch sort {
            case .newest: a.message.createdAt > b.message.createdAt
            case .oldest: a.message.createdAt < b.message.createdAt
            case .name: a.title.localizedStandardCompare(b.title) == .orderedAscending
            }
        }
    }

    var body: some View {
        let entries = Self.entries(in: tab == .saved ? model.savedMessages : model.messages,
                                   tab: tab, query: query, sort: sort)
        let loaded = Set(model.messages.map(\.id))
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(tab.rawValue).font(.headline)
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            HStack {
                TextField(tab == .files ? "Find a file or message" : "Find saved messages", text: $query)
                    .textFieldStyle(.roundedBorder)
                if !query.isEmpty {
                    Button("Clear", systemImage: "xmark.circle.fill") { query = "" }
                        .labelStyle(.iconOnly).buttonStyle(.plain)
                }
                Picker("Sort", selection: $sort) {
                    ForEach(Sort.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.labelsHidden().fixedSize().accessibilityLabel("Sort order")
            }
            if entries.isEmpty {
                if !query.isEmpty {
                    ContentUnavailableView.search(text: query)
                } else {
                    ContentUnavailableView(tab == .saved ? "No saved messages" : "No attachments",
                        systemImage: tab == .saved ? "bookmark" : "paperclip",
                        description: Text(tab == .saved ? "Use Save Message in a message’s context menu."
                            : "Files from messages loaded in this chat appear here."))
                }
            } else {
                List(entries) { entry in
                    let message = entry.message
                    VStack(alignment: .leading, spacing: 7) {
                        if let file = entry.file {
                            AttachmentCard(attachment: file, model: model)
                        } else {
                            if !message.text.isEmpty { FindText(message.text).textSelection(.enabled) }
                            ForEach(message.attachments) { AttachmentCard(attachment: $0, model: model) }
                        }
                        HStack {
                            Text(message.createdAt, format: .dateTime.year().month().day().hour().minute())
                                .font(.caption).foregroundStyle(.secondary)
                            Spacer()
                            if loaded.contains(message.id) {
                                Button("Show in Chat") { model.jumpToMessage(message.id) }
                            } else {
                                Text("Outside downloaded history").font(.caption).foregroundStyle(.secondary)
                            }
                            if tab == .saved {
                                Button("Remove Bookmark", systemImage: "bookmark.slash") { model.toggleSaved(message) }
                                    .labelStyle(.iconOnly).help("Remove Bookmark")
                            }
                        }
                    }.padding(.vertical, 6)
                }.listStyle(.inset)
                 .environment(\.findPhrase, query.trimmingCharacters(in: .whitespacesAndNewlines))
            }
        }
        .padding(18)
        .frame(width: 520, height: 390)
    }
}

struct QuoteExcerptView: View {
    @State var excerpt: String
    let onQuote: (String) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Quote in Draft").font(.headline)
            Text("Keep the passage you want to reply to.").foregroundStyle(.secondary)
            TextEditor(text: $excerpt).font(.body).border(.quaternary)
                .accessibilityLabel("Excerpt to quote")
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Add Quote") { dismiss(); onQuote(excerpt) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(excerpt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }.padding(18).frame(width: 480, height: 300)
    }
}
