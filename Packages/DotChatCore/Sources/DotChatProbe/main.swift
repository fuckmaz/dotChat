import Foundation
import DotChatCore

actor ProbeEvents {
    var connectionUpdates = 0
    var historyInvalidations = 0
    var incomingMessages = 0
    var workingUpdates = 0
    var activityUpdates = 0
    var connected = false
    func record(_ event: DotEvent) {
        switch event {
        case .connection(let status): connectionUpdates += 1; if status == .connected { connected = true }
        case .historyInvalidated: historyInvalidations += 1
        case .message: incomingMessages += 1
        case .working: workingUpdates += 1
        case .activity: activityUpdates += 1
        default: break
        }
    }
    func summary() -> String {
        let fields: [String: Any] = ["connected_event": connected, "connection_updates": connectionUpdates,
         "history_invalidations": historyInvalidations, "incoming_messages": incomingMessages,
         "working_updates": workingUpdates, "activity_updates": activityUpdates]
        let data = (try? JSONSerialization.data(withJSONObject: fields, options: [.sortedKeys])) ?? Data("{}".utf8)
        return String(decoding: data, as: UTF8.self)
    }
}

/// Live runtime probe. Read-only unless --send-test TEXT is explicitly supplied.
/// Never prints names, IDs, tokens, signed URLs, or message bodies.
@main
struct DotChatProbe {
    static func report(_ label: String, _ fields: [String: Any]) {
        let data = (try? JSONSerialization.data(withJSONObject: fields, options: [.sortedKeys])) ?? Data("{}".utf8)
        print(label + ": " + String(decoding: data, as: UTF8.self))
    }
    static func main() async {
        let args = Array(CommandLine.arguments.dropFirst())
        func value(_ option: String) -> String? {
            guard let index = args.firstIndex(of: option), index + 1 < args.count else { return nil }
            return args[index + 1]
        }
        func values(_ option: String) -> [String] {
            args.indices.compactMap { index in
                args[index] == option && index + 1 < args.count ? args[index + 1] : nil
            }
        }
        if let supplied = value("--request-id"), UUID(uuidString: supplied) == nil {
            report("probe_error", ["message": "--request-id must be a UUID"]); exit(2)
        }
        if args.contains("--help") {
            print("DotChatProbe [--codex PATH] [--live-events SECONDS] [--download-test-attachment] [--send-test TEXT [--attach PATH ...] [--request-id UUID]]")
            print("Read-only by default. Attachment downloads select only files named dotChat-test. Sending requires --send-test.")
            return
        }
        if args.contains("--attach"), value("--send-test") == nil {
            report("probe_error", ["message": "--attach requires explicit --send-test"]); exit(2)
        }
        let service = LiveDotService(codexPath: value("--codex"))
        let observations = ProbeEvents()
        let stream = await service.events()
        let observing = Task { for await event in stream { await observations.record(event) } }
        do {
            let session = try await service.connect()
            report("session", ["account_available": !session.account.accountID.isEmpty,
                               "user_available": !session.user.id.isEmpty,
                               "user_name_available": !session.user.name.isEmpty,
                               "dot_name_available": !session.dot.displayName.isEmpty])
            let page = try await service.history(before: nil)
            report("history", ["count": page.messages.count,
                               "human_messages": page.messages.filter { $0.role == .user }.count,
                               "dot_messages": page.messages.filter { $0.role == .assistant }.count,
                               "older_cursor_available": page.olderCursor != nil])
            var messages = page.messages
            if let cursor = page.olderCursor {
                let older = try await service.history(before: cursor)
                report("pagination", ["count": older.messages.count,
                                      "distinct_ids": Set(older.messages.map(\.id)).isDisjoint(with: Set(page.messages.map(\.id)))])
                messages += older.messages
            }
            report("reactions", ["messages_with_reactions": messages.filter { !$0.reactions.isEmpty }.count,
                                  "user_messages_with_reactions": messages.filter { $0.role == .user && !$0.reactions.isEmpty }.count])
            for (kind, url) in [("dot", session.dot.avatarURL), ("user", session.user.avatarURL)] {
                do {
                    guard let url else { report("avatar_" + kind, ["available": false]); continue }
                    let data = try await AvatarLoader.shared.data(for: url)
                    report("avatar_" + kind, ["available": true, "bytes": data.count])
                } catch { report("avatar_" + kind, ["available": false, "error": "Image unavailable"]) }
            }
            if args.contains("--download-test-attachment") {
                // Wire messages can omit filenames. Identify only our explicitly
                // labeled test messages and fetch their authorized file metadata.
                var testAttachments = messages.filter {
                    $0.text.hasPrefix("dotChat attachment test") || $0.text.hasPrefix("dotChat image attachment test")
                }.flatMap(\.attachments).filter { $0.fileID != nil }
                var cursor = page.olderCursor
                var searched = 0
                while testAttachments.isEmpty, let before = cursor, searched < 8 {
                    let older = try await service.history(before: before)
                    cursor = older.olderCursor; searched += 1
                    testAttachments += older.messages.filter {
                        $0.text.hasPrefix("dotChat attachment test") || $0.text.hasPrefix("dotChat image attachment test")
                    }.flatMap(\.attachments).filter { $0.fileID != nil }
                }
                if let attachment = testAttachments.first {
                    let url = try await service.download(attachment)
                    let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
                    report("attachment_download", ["success": true, "bytes": size])
                    try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
                } else { report("attachment_download", ["success": false, "reason": "No labeled test attachment in inspected history"]) }
            }
            if let text = value("--send-test") {
                var attachments: [UploadedAttachment] = []
                for (index, file) in values("--attach").enumerated() {
                    let uploaded = try await service.upload(file: URL(fileURLWithPath: file)) { _ in }
                    attachments.append(uploaded)
                    report("upload", ["index": index + 1, "mime": uploaded.mimeType, "bytes": uploaded.byteCount])
                }
                let request = value("--request-id").flatMap(UUID.init(uuidString:)) ?? UUID()
                let acknowledgment = try await service.send(text: text, attachments: attachments, requestID: request)
                let fresh = try await service.history(before: nil)
                report("send", ["acknowledged": acknowledgment.requestID == request,
                                "history_confirmed": fresh.messages.contains { $0.requestID == request },
                                "attachment_count": acknowledgment.attachments.count])
            }
            let seconds = min(max(Double(value("--live-events") ?? "5") ?? 5, 0), 60)
            try await Task.sleep(for: .seconds(seconds))
            print("live: " + (await observations.summary()))
            await service.disconnect(); observing.cancel()
        } catch {
            await service.disconnect(); observing.cancel()
            report("probe_error", ["message": (error as? DotChatError)?.localizedDescription ?? "The runtime probe could not finish."])
            exit(1)
        }
    }
}
