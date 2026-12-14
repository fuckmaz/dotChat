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
    @State var gallery = false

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
                if tab == .files {
                    Picker("File layout", selection: $gallery) {
                        Label("List", systemImage: "list.bullet").tag(false)
                        Label("Gallery", systemImage: "square.grid.2x2").tag(true)
                    }
                    .labelsHidden().labelStyle(.iconOnly).pickerStyle(.segmented).fixedSize()
                    .accessibilityLabel("File layout")
                }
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
            } else if tab == .files && gallery {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 165), spacing: 12, alignment: .top)], spacing: 16) {
                        ForEach(entries) { entry in
                            if let file = entry.file {
                                VStack(alignment: .leading, spacing: 6) {
                                    AttachmentCard(attachment: file, model: model)
                                    HStack {
                                        Text(entry.message.createdAt, format: .dateTime.month().day())
                                            .font(.caption).foregroundStyle(.secondary)
                                        Spacer()
                                        Button("Show in Chat") { model.jumpToMessage(entry.message.id) }
                                            .controlSize(.small)
                                            .accessibilityLabel("Show " + file.name + " in Chat")
                                    }
                                }
                            }
                        }
                    }.padding(3)
                }
                .environment(\.findPhrase, query.trimmingCharacters(in: .whitespacesAndNewlines))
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
        .frame(minWidth: 380, idealWidth: 520, maxWidth: 760, minHeight: 340, idealHeight: 420, maxHeight: 700)
    }
}

struct ReplyLink: View {
    let target: ReplyReference
    let model: ChatViewModel
    var composing = false

    var body: some View {
        let name = model.senderName(for: target.role)
        let label = composing ? "Replying to " + name : "In reply to " + name
        Button { model.jumpToOriginal(target) } label: {
            HStack(spacing: 5) {
                Image(systemName: "square.3.layers.3d")
                Text(label + " · " + target.excerpt).lineLimit(1)
            }
            .font(.caption).foregroundStyle(.secondary)
            .padding(.horizontal, 4).frame(minHeight: 18)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(composing ? "A short quotation will be sent with your reply. Click to show the original." : "Show original message")
        .accessibilityLabel(label + ", " + target.excerpt)
        .accessibilityHint("Show original message")
    }
}

struct ReplyThreadView: View {
    let parentID: String
    let model: ChatViewModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 14) {
            HStack {
                Text("Replies").font(.headline)
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            ScrollView {
                LazyVStack(spacing: 16) {
                    if let original = model.messages.first(where: { $0.id == parentID }) {
                        threadRow(original)
                    } else {
                        Text("Original message unavailable").foregroundStyle(.secondary)
                    }
                    Divider()
                    ForEach(model.replies(to: parentID)) { reply in
                        threadRow(reply)
                    }
                }
            }
        }
        .padding(18)
        .frame(minWidth: 370, idealWidth: 500, minHeight: 320, idealHeight: 420)
    }

    private func threadRow(_ message: Message) -> some View {
        VStack(alignment: .trailing, spacing: 4) {
            MessageRow(message: message, isSearchResult: false, startsGroup: true,
                       model: model, inThread: true)
            Button("Show in Chat") { model.jumpToMessage(message.id) }
                .buttonStyle(.link).font(.caption)
        }
    }
}
