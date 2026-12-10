import AppKit
import Foundation
import Observation
import UniformTypeIdentifiers
import DotChatCore

@MainActor
@Observable
final class ChatViewModel {
    var snapshot: ConversationSnapshot?
    var status: ConnectionStatus = .disconnected
    var draft = ""
    var draftAttachments: [PendingAttachment] = []
    var notice: String?
    var isConnecting = false
    var isSigningIn = false
    var isSending = false
    var isLoadingOlder = false
    var isWorking = false
    var inlineActivity: DotActivity?
    var searchText = ""
    var showingSearch = false
    var uploadProgress: [UUID: Double] = [:]
    var thumbnailData: [String: Data] = [:]
    var previewURL: URL?
    var focusRequest = UUID()
    var scrollToLatestRequest = UUID()
    var isNearBottom = true
    var hasNewMessages = false
    var codexPath: String
    let isDemo: Bool

    @ObservationIgnored private var service: any DotService
    @ObservationIgnored private var cache: ConversationCache?
    @ObservationIgnored private var eventTask: Task<Void, Never>?
    @ObservationIgnored private var deliveryTask: Task<Void, Never>?
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    @ObservationIgnored private var refreshTask: Task<Void, Never>?
    @ObservationIgnored private var refreshRequested = false
    @ObservationIgnored private var generation = UUID()
    @ObservationIgnored private var thumbnailRequests: Set<String> = []
    @ObservationIgnored private var started = false
    @ObservationIgnored private let demoStagingRoot: URL?
    @ObservationIgnored private let defaults: UserDefaults

    init(service: (any DotService)? = nil, isDemo: Bool = false, cache: ConversationCache? = nil, defaults: UserDefaults = .standard) {
        self.isDemo = isDemo
        self.defaults = defaults
        demoStagingRoot = isDemo ? FileManager.default.temporaryDirectory.appendingPathComponent("dotChat-demo-\(UUID().uuidString)/Staged", isDirectory: true) : nil
        let savedPath = defaults.string(forKey: "codexPath") ?? ""
        codexPath = savedPath
        self.service = service ?? (isDemo ? MockDotService() : LiveDotService(codexPath: savedPath.isEmpty ? nil : savedPath))
        do { self.cache = try cache ?? ConversationCache.make(inMemory: isDemo) }
        catch { notice = "Local storage could not be opened. \(error.localizedDescription)" }
    }

    var session: DotSession? { snapshot?.session }
    var activity: DotActivity? {
        guard status == .connected, session != nil else { return nil }
        return inlineActivity ?? (isWorking ? DotActivity(kind: .working) : nil)
    }
    var messages: [Message] {
        guard let snapshot else { return [] }
        let messages = MessageReconciler.visibleMessages(in: snapshot)
        guard !searchText.isEmpty else { return messages }
        return messages.filter {
            $0.text.localizedCaseInsensitiveContains(searchText)
            || $0.attachments.contains { $0.name.localizedCaseInsensitiveContains(searchText) }
        }
    }
    var canSend: Bool {
        status == .connected && !isConnecting && snapshot != nil && !isSending && (!draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !draftAttachments.isEmpty)
    }
    var statusLabel: String {
        switch status {
        case .connected: activity?.label(dotName: session?.dot.displayName ?? "Your Dot") ?? (isDemo ? "Preview conversation" : "Connected")
        case .connecting: "Connecting…"
        case .reconnecting: "Reconnecting…"
        case .authenticationRequired: "Sign-in needed"
        case .unavailable: "Dot unavailable"
        case .disconnected: "Disconnected"
        }
    }

    func start() async {
        guard !started else { return }
        started = true
        await connect()
    }

    func connect() async {
        guard !isConnecting else { return }
        saveTask?.cancel(); saveTask = nil
        markInterruptedDeliveries()
        let oldSnapshot = snapshotForSaving()
        let token = UUID()
        generation = token
        eventTask?.cancel()
        refreshTask?.cancel(); refreshTask = nil; refreshRequested = false
        deliveryTask?.cancel()
        markInterruptedDeliveries()
        isSending = false
        isWorking = false; inlineActivity = nil
        isConnecting = true
        status = .connecting
        notice = nil
        if let oldSnapshot, let cache { try? await cache.save(oldSnapshot) }
        let stream = await service.events()
        eventTask = Task { [weak self] in
            for await event in stream {
                guard let self, self.generation == token, !Task.isCancelled else { break }
                self.handle(event)
            }
        }
        do {
            try await restoreVerifiedOfflineCache(token: token)
            guard generation == token, !Task.isCancelled else { return }
            let session = try await service.connect()
            guard generation == token, !Task.isCancelled else { return }
            let previous = snapshot?.session.conversationKey
            let restored = try await cache?.load(for: session.conversationKey)
            guard generation == token, !Task.isCancelled else { return }
            if previous != session.conversationKey {
                snapshot = restored ?? ConversationSnapshot(session: session)
                draft = snapshot?.draft ?? ""
                draftAttachments = snapshot?.draftAttachments ?? []
                thumbnailData = [:]
                thumbnailRequests = []
                searchText = ""
            } else {
                snapshot?.session = session
            }
            let page = try await service.history(before: nil)
            guard generation == token, !Task.isCancelled else { return }
            snapshot?.session = session
            if var current = snapshot {
                MessageReconciler.apply(page.messages, to: &current)
                current.olderCursor = page.olderCursor
                snapshot = current
            }
            if !isDemo, let encoded = try? JSONEncoder().encode(session.conversationKey) {
                defaults.set(encoded, forKey: "lastConversationKey")
            }
            status = .connected
            isSigningIn = false
            scheduleSave()
        } catch {
            guard generation == token else { return }
            handleConnectionError(error)
        }
        if generation == token { isConnecting = false }
    }

    private func restoreVerifiedOfflineCache(token: UUID) async throws {
        let identity = try await service.currentAccountIdentity()
        guard generation == token, !Task.isCancelled else { return }
        if let current = snapshot, let identity, current.session.account != identity {
            snapshot = nil; draft = ""; draftAttachments = []
            thumbnailData = [:]; thumbnailRequests = []
        }
        guard snapshot == nil, !isDemo, let cache,
              let data = defaults.data(forKey: "lastConversationKey"),
              let key = try? JSONDecoder().decode(ConversationKey.self, from: data),
              identity == key.account else { return }
        let restored = try await cache.load(for: key)
        guard generation == token, !Task.isCancelled else { return }
        snapshot = restored
        draft = restored?.draft ?? ""
        draftAttachments = restored?.draftAttachments ?? []
    }

    func reconnectWithSavedPath() async {
        let trimmed = codexPath.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty, !FileManager.default.isExecutableFile(atPath: trimmed) {
            notice = "Choose an executable Codex CLI file."
            return
        }
        defaults.set(trimmed, forKey: "codexPath")
        await disconnect(clearView: false)
        service = isDemo ? MockDotService() : LiveDotService(codexPath: trimmed.isEmpty ? nil : trimmed)
        await connect()
    }

    func disconnect(clearView: Bool = true) async {
        saveTask?.cancel(); saveTask = nil
        markInterruptedDeliveries()
        let saved = snapshotForSaving()
        generation = UUID()
        eventTask?.cancel(); eventTask = nil
        refreshTask?.cancel(); refreshTask = nil; refreshRequested = false
        deliveryTask?.cancel(); deliveryTask = nil
        saveTask?.cancel(); saveTask = nil
        markInterruptedDeliveries()
        await service.disconnect()
        if let saved, let cache { try? await cache.save(saved) }
        status = .disconnected
        isConnecting = false; isSending = false; isWorking = false; inlineActivity = nil
        if clearView {
            if let demoStagingRoot { try? FileManager.default.removeItem(at: demoStagingRoot.deletingLastPathComponent()) }
            snapshot = nil; draft = ""; draftAttachments = []
            thumbnailData = [:]; thumbnailRequests = []
        }
    }

    func draftChanged() { scheduleSave() }

    func send() {
        guard canSend, snapshot != nil else { return }
        saveTask?.cancel(); saveTask = nil
        let pending = PendingSend(text: draft.trimmingCharacters(in: .whitespacesAndNewlines), attachments: draftAttachments)
        snapshot?.pendingSends.append(pending)
        draft = ""; draftAttachments = []
        focusRequest = UUID()
        isNearBottom = true
        scrollToLatestRequest = UUID()
        beginDelivery(id: pending.id, reconcileFirst: false)
    }

    func retry(_ requestID: UUID) {
        guard status == .connected, !isSending else { return }
        beginDelivery(id: requestID, reconcileFirst: true)
    }

    func editFailed(_ requestID: UUID) {
        guard !isSending, draft.isEmpty, draftAttachments.isEmpty,
              let pending = snapshot?.pendingSends.first(where: { $0.id == requestID }), pending.delivery == .failed else { return }
        saveTask?.cancel(); saveTask = nil
        draft = pending.text
        draftAttachments = pending.attachments
        snapshot?.pendingSends.removeAll { $0.id == requestID }
        focusRequest = UUID()
        scheduleSave()
    }

    func cancelDelivery() { deliveryTask?.cancel() }

    private func beginDelivery(id: UUID, reconcileFirst: Bool) {
        guard let key = snapshot?.session.conversationKey else { return }
        let token = generation
        isSending = true
        notice = nil
        deliveryTask = Task { [weak self] in
            guard let self else { return }
            var submitted = false
            do {
                if reconcileFirst, let target = self.snapshot?.pendingSends.first(where: { $0.id == id }) {
                    var page = try await self.service.history(before: nil)
                    var visited: Set<String> = []
                    while true {
                        guard self.isCurrent(token, key: key) else { return }
                        if var current = self.snapshot {
                            MessageReconciler.apply(page.messages, to: &current)
                            self.snapshot = current
                        }
                        guard self.snapshot?.pendingSends.contains(where: { $0.id == id }) == true else { break }
                        let oldest = page.messages.map(\.createdAt).min()
                        guard target.delivery == .uncertain, let cursor = page.olderCursor,
                              oldest == nil || oldest! >= target.createdAt else { break }
                        guard visited.insert(cursor).inserted else { throw DotChatError.unexpectedResponse }
                        page = try await self.service.history(before: cursor)
                    }
                }
                guard var pending = self.snapshot?.pendingSends.first(where: { $0.id == id }) else {
                    self.isSending = false; self.scheduleSave(); return
                }
                pending.delivery = .sending
                self.replacePending(pending)
                try await self.persistNow()
                for index in pending.attachments.indices where pending.attachments[index].uploaded == nil {
                    try Task.checkCancellation()
                    let attachment = pending.attachments[index]
                    let uploaded = try await self.service.upload(file: attachment.localURL) { [weak self] progress in
                        Task { @MainActor in
                            guard let self, self.isCurrent(token, key: key) else { return }
                            self.uploadProgress[attachment.id] = progress
                        }
                    }
                    guard self.isCurrent(token, key: key) else { return }
                    pending.attachments[index].uploaded = uploaded
                    self.replacePending(pending)
                    try await self.persistNow()
                }
                try Task.checkCancellation()
                submitted = true
                let message = try await self.service.send(text: pending.text,
                    attachments: pending.attachments.compactMap(\.uploaded), requestID: pending.id)
                guard self.isCurrent(token, key: key) else { return }
                if var current = self.snapshot {
                    MessageReconciler.apply([message], to: &current)
                    self.snapshot = current
                }
                self.cleanStagedFiles(pending.attachments)
            } catch {
                guard self.isCurrent(token, key: key) else { return }
                if var pending = self.snapshot?.pendingSends.first(where: { $0.id == id }) {
                    let definiteRejection: Bool
                    switch error as? DotChatError {
                    case .invalidAttachment, .rateLimited, .dotUnavailable, .notConnected,
                         .authenticationRequired, .accountChanged, .missingCodex, .incompatibleCodex: definiteRejection = true
                    default: definiteRejection = false
                    }
                    pending.delivery = (submitted && !definiteRejection) || (error as? DotChatError) == .deliveryUncertain ? .uncertain : .failed
                    self.replacePending(pending)
                }
                if !(error is CancellationError) { self.notice = error.localizedDescription }
                if (error as? DotChatError) == .accountChanged || (error as? DotChatError) == .authenticationRequired {
                    self.persistBeforeAccountLoss()
                    self.invalidateAccount()
                }
            }
            guard self.isCurrent(token, key: key) else { return }
            self.isSending = false
            self.uploadProgress = [:]
            self.deliveryTask = nil
            self.scheduleSave()
        }
    }

    func loadOlder() async {
        guard let cursor = snapshot?.olderCursor, !isLoadingOlder, let key = snapshot?.session.conversationKey else { return }
        let token = generation
        isLoadingOlder = true
        do {
            let page = try await service.history(before: cursor)
            guard isCurrent(token, key: key) else { return }
            if var current = snapshot {
                MessageReconciler.apply(page.messages, to: &current)
                current.olderCursor = page.olderCursor == cursor ? nil : page.olderCursor
                snapshot = current
            }
            scheduleSave()
        } catch {
            if isCurrent(token, key: key) { notice = error.localizedDescription }
        }
        if isCurrent(token, key: key) { isLoadingOlder = false }
    }

    func refresh() async {
        guard snapshot != nil else { return }
        let token = generation
        let key = snapshot!.session.conversationKey
        do {
            let session = try await service.refreshProfile()
            guard isCurrent(token, key: key) else { return }
            guard session.conversationKey == key else { invalidateAccount(); return }
            snapshot?.session = session
            let page = try await service.history(before: nil)
            guard isCurrent(token, key: key) else { return }
            if var current = snapshot { MessageReconciler.apply(page.messages, to: &current); snapshot = current }
            scheduleSave()
        } catch {
            if isCurrent(token, key: key) { handleConnectionError(error) }
        }
    }

    func chooseAttachments() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.prompt = "Attach"
        panel.message = "Choose up to 10 images or documents, 20 MiB each."
        panel.begin { [weak self] response in
            guard response == .OK else { return }
            let urls = panel.urls
            Task { @MainActor in await self?.addAttachments(urls) }
        }
    }

    func addAttachments(_ urls: [URL]) async {
        let token = generation
        for url in urls {
            guard generation == token else { return }
            guard draftAttachments.count < 10 else { notice = "You can attach up to 10 files per message."; break }
            do {
                let resources = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
                guard resources.isRegularFile == true else { throw DotChatError.invalidAttachment("Choose a regular file.") }
                guard let size = resources.fileSize, size > 0, size <= 20 * 1024 * 1024 else {
                    throw DotChatError.invalidAttachment("Each attachment must be between 1 byte and 20 MiB.")
                }
                let allowed = ["png", "jpg", "jpeg", "webp", "gif", "heic", "heif", "pdf", "txt", "md", "csv"]
                guard allowed.contains(url.pathExtension.lowercased()) else {
                    throw DotChatError.invalidAttachment("Choose an image, PDF, text, Markdown, or CSV file.")
                }
                let id = UUID()
                let destination = try stagingDirectory(for: id).appendingPathComponent(url.lastPathComponent)
                let accessed = url.startAccessingSecurityScopedResource()
                defer { if accessed { url.stopAccessingSecurityScopedResource() } }
                try FileManager.default.copyItem(at: url, to: destination)
                try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: destination.path)
                draftAttachments.append(PendingAttachment(id: id, localURL: destination))
            } catch { notice = error.localizedDescription }
        }
        scheduleSave()
    }

    func addPastedImage(_ data: Data) {
        guard draftAttachments.count < 10, data.count <= 20 * 1024 * 1024 else {
            notice = "Choose up to 10 files, 20 MiB each."; return
        }
        do {
            let id = UUID()
            let url = try stagingDirectory(for: id).appendingPathComponent("Pasted image.png")
            try data.write(to: url, options: [.atomic])
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            draftAttachments.append(PendingAttachment(id: id, localURL: url))
            scheduleSave()
        } catch { notice = error.localizedDescription }
    }

    func removeAttachment(_ id: UUID) {
        let removed = draftAttachments.filter { $0.id == id }
        draftAttachments.removeAll { $0.id == id }
        cleanStagedFiles(removed)
        scheduleSave()
    }

    func preview(_ attachment: AttachmentReference) async {
        let token = generation
        guard let key = snapshot?.session.conversationKey else { return }
        if attachment.kind == .thread || attachment.kind == .unsupported {
            if let url = attachment.destinationURL { openOfficial(url) } else { openChatGPT() }
            return
        }
        do {
            let url = try await service.download(attachment)
            guard isCurrent(token, key: key) else { return }
            previewURL = url
        } catch { if isCurrent(token, key: key) { notice = error.localizedDescription } }
    }

    func saveAttachment(_ attachment: AttachmentReference) async {
        let token = generation
        guard let key = snapshot?.session.conversationKey else { return }
        do {
            let source = try await service.download(attachment)
            guard isCurrent(token, key: key) else { return }
            let panel = NSSavePanel()
            panel.nameFieldStringValue = attachment.name
            guard await panel.begin() == .OK, let destination = panel.url, isCurrent(token, key: key) else { return }
            if FileManager.default.fileExists(atPath: destination.path) { try FileManager.default.removeItem(at: destination) }
            try FileManager.default.copyItem(at: source, to: destination)
        } catch { if isCurrent(token, key: key) { notice = error.localizedDescription } }
    }

    func loadThumbnail(_ attachment: AttachmentReference) async {
        guard attachment.kind == .image, thumbnailData[attachment.id] == nil,
              !thumbnailRequests.contains(attachment.id), let key = snapshot?.session.conversationKey else { return }
        let token = generation
        thumbnailRequests.insert(attachment.id)
        do {
            let url = try await service.download(attachment)
            let data = await Task.detached { ThumbnailRenderer.render(url: url) }.value
            guard isCurrent(token, key: key) else { return }
            thumbnailData[attachment.id] = data
        } catch { /* The file card remains available even when a preview cannot be rendered. */ }
        if isCurrent(token, key: key) { thumbnailRequests.remove(attachment.id) }
    }

    func clearLocalCache() async {
        guard var current = snapshotForSaving(), let cache else { return }
        saveTask?.cancel(); saveTask = nil
        let token = generation
        let key = current.session.conversationKey
        current.messages = []
        current.olderCursor = nil
        snapshot = current
        thumbnailData = [:]
        do {
            try await cache.save(current)
            guard isCurrent(token, key: key) else { return }
            notice = "Downloaded history cleared. Drafts and pending messages are kept."
        } catch {
            if isCurrent(token, key: key) { notice = error.localizedDescription }
        }
    }

    func exportDiagnostics() {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "development"
        let lines = ["dotChat diagnostics", "Version: \(version)", "System: \(ProcessInfo.processInfo.operatingSystemVersionString)",
                     "Connection: \(status.rawValue)", "Demo: \(isDemo)", "Downloaded messages: \(snapshot?.messages.count ?? 0)",
                     "Pending messages: \(snapshot?.pendingSends.count ?? 0)"]
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "dotChat-diagnostics.txt"
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            try? lines.joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
        }
    }

    func openChatGPT() { NSWorkspace.shared.open(URL(string: "https://chatgpt.com/dots")!) }
    func openOfficial(_ url: URL) {
        guard url.scheme == "https", let host = url.host, host == "chatgpt.com" || host.hasSuffix(".chatgpt.com") else { return }
        NSWorkspace.shared.open(url)
    }
    func signIn() async {
        guard let live = service as? LiveDotService else { return }
        do {
            let url = try await live.signInURL()
            isSigningIn = true
            NSWorkspace.shared.open(url)
            notice = "Finish signing in in your browser, then reconnect here."
        } catch { notice = error.localizedDescription }
    }
    func copyLoginCommand() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString("codex login", forType: .string)
        notice = "Copied “codex login”. Run it in Terminal, then reconnect."
    }

    private func handle(_ event: DotEvent) {
        switch event {
        case .message(let message):
            if var current = snapshot {
                MessageReconciler.apply([message], to: &current)
                snapshot = current
                if isNearBottom { scrollToLatestRequest = UUID() } else { hasNewMessages = true }
                scheduleSave()
            }
        case .connection(let value):
            if value == .authenticationRequired {
                persistBeforeAccountLoss()
                invalidateAccount(keepStatus: true)
            }
            status = value
            if value != .connected { isWorking = false; inlineActivity = nil }
        case .working(let value): isWorking = value
        case .activity(let value): inlineActivity = value
        case .profile(let session):
            if snapshot?.session.conversationKey == session.conversationKey { snapshot?.session = session; scheduleSave() }
            else if snapshot != nil && !isConnecting { persistBeforeAccountLoss(); invalidateAccount() }
        case .historyInvalidated:
            requestRefresh()
        case .notice(let message): notice = message
        }
    }

    private func requestRefresh() {
        guard let key = snapshot?.session.conversationKey else { return }
        refreshRequested = true
        guard refreshTask == nil else { return }
        let token = generation
        refreshTask = Task { [weak self] in
            guard let self else { return }
            while self.isCurrent(token, key: key), !Task.isCancelled, self.refreshRequested {
                self.refreshRequested = false
                await self.refresh()
            }
            if self.generation == token { self.refreshTask = nil }
        }
    }

    private func handleConnectionError(_ error: Error) {
        if let error = error as? DotChatError {
            switch error {
            case .authenticationRequired: persistBeforeAccountLoss(); status = .authenticationRequired; invalidateAccount(keepStatus: true)
            case .accountChanged: persistBeforeAccountLoss(); invalidateAccount()
            case .dotUnavailable: status = .unavailable
            default: status = .disconnected
            }
        } else { status = .disconnected }
        notice = error.localizedDescription
    }

    private func persistBeforeAccountLoss() {
        saveTask?.cancel(); saveTask = nil
        guard let current = snapshotForSaving(), let cache else { return }
        Task { try? await cache.save(current) }
    }

    private func invalidateAccount(keepStatus: Bool = false) {
        generation = UUID()
        saveTask?.cancel(); saveTask = nil
        eventTask?.cancel(); deliveryTask?.cancel()
        refreshTask?.cancel(); refreshTask = nil; refreshRequested = false
        snapshot = nil; draft = ""; draftAttachments = []
        thumbnailData = [:]; thumbnailRequests = []
        isWorking = false; inlineActivity = nil; isSending = false; isConnecting = false
        if !keepStatus { status = .authenticationRequired }
    }

    private func isCurrent(_ token: UUID, key: ConversationKey) -> Bool {
        generation == token && snapshot?.session.conversationKey == key
    }
    private func replacePending(_ pending: PendingSend) {
        guard let index = snapshot?.pendingSends.firstIndex(where: { $0.id == pending.id }) else { return }
        snapshot?.pendingSends[index] = pending
    }
    private func markInterruptedDeliveries() {
        guard var current = snapshot else { return }
        for index in current.pendingSends.indices where current.pendingSends[index].delivery == .sending {
            current.pendingSends[index].delivery = .uncertain
        }
        snapshot = current
    }
    private func snapshotForSaving() -> ConversationSnapshot? {
        guard var current = snapshot else { return nil }
        current.draft = draft; current.draftAttachments = draftAttachments
        for index in current.pendingSends.indices where current.pendingSends[index].delivery == .sending {
            current.pendingSends[index].delivery = .uncertain
        }
        return current
    }
    private func scheduleSave() {
        saveTask?.cancel()
        guard let current = snapshotForSaving(), let cache else { return }
        let token = generation
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            do { try await cache.save(current) }
            catch { if self?.generation == token { self?.notice = "Couldn’t save the local conversation cache." } }
        }
    }
    private func persistNow() async throws {
        guard let current = snapshotForSaving(), let cache else {
            throw DotChatError.transport("Local storage is unavailable. Reopen dotChat before sending.")
        }
        try await cache.save(current)
    }
    private func stagingDirectory(for id: UUID) throws -> URL {
        let root: URL
        if let demoStagingRoot { root = demoStagingRoot }
        else {
            root = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                               appropriateFor: nil, create: true)
                .appendingPathComponent("dotChat/Staged", isDirectory: true)
        }
        let url = root.appendingPathComponent(id.uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        return url
    }
    private func cleanStagedFiles(_ attachments: [PendingAttachment]) {
        for attachment in attachments {
            let directory = attachment.localURL.deletingLastPathComponent()
            guard directory.lastPathComponent == attachment.id.uuidString,
                  directory.deletingLastPathComponent().lastPathComponent == "Staged" else { continue }
            try? FileManager.default.removeItem(at: directory)
        }
    }
}

import ImageIO
private enum ThumbnailRenderer {
    nonisolated static func render(url: URL) -> Data? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0,
                [kCGImageSourceCreateThumbnailFromImageAlways: true,
                 kCGImageSourceThumbnailMaxPixelSize: 700,
                 kCGImageSourceCreateThumbnailWithTransform: true] as CFDictionary) else { return nil }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return output as Data
    }
}
