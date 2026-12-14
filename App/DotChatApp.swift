import AppKit
import DotChatCore
import SwiftUI
import UserNotifications

// Read the signed resource directly. Launch Services can also know about older
// copies of the app with the same bundle identifier.
@MainActor
enum DotChatIcon {
    static let image = Bundle.main.url(forResource: "dotChatMonochrome", withExtension: "icns")
        .flatMap { NSImage(contentsOf: $0) }
}

struct ConversationWindow: View {
    let model: ChatViewModel

    var body: some View {
        ZStack {
            if model.access.locked {
                LockedConversation(access: model.access)
            } else {
                ChatView(model: model)
            }
        }
        .background(ChatWindowConfiguration(savesFrame: !model.isDemo))
        .frame(minWidth: 400, minHeight: 480)
    }
}

@main
struct DotChatApp: App {
    @NSApplicationDelegateAdaptor(DotChatAppDelegate.self) private var delegate
    @State private var model: ChatViewModel
    @AppStorage(ChatTextSize.preferenceKey) private var textSize = ChatTextSize.standard.rawValue
    @AppStorage("appearance") private var appearance = "system"
    @AppStorage(ChatShortcut.preferenceKey) private var globalShortcut = true
    @AppStorage(ChatShortcut.screenshotPreferenceKey) private var screenshotShortcut = true
    @Environment(\.openWindow) private var openWindow

    static var isDemo: Bool {
        let arguments = ProcessInfo.processInfo.arguments
        let testHost = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
        return arguments.contains("--demo") || arguments.contains("--ui-testing") || testHost
    }

    init() {
        _model = State(initialValue: ChatViewModel(isDemo: Self.isDemo))
    }

    var body: some Scene {
        Window("dotChat", id: "chat") {
            @Bindable var input = delegate.input
            ConversationWindow(model: model)
                .modifier(UpdateAlerts(model: model))
                .task(id: model.access.locked) {
                    if !model.access.locked { await GitHubUpdates.shared.scheduledChecks(model) }
                }
                .sheet(item: $input.editing, onDismiss: { input.editorDismissed(in: model) }) { shot in
                    if model.screenshotTarget == shot.target {
                        ScreenshotEditor(image: shot.image) { png in
                            input.attach(png, screenshot: shot, to: model)
                        }
                    }
                }
                .onChange(of: model.hasDraftOverlay) { _, _ in input.route(to: model) }
                .onChange(of: model.access.revision) { _, _ in input.route(to: model) }
                .onChange(of: model.session?.conversationKey) { _, _ in input.route(to: model) }
                .onChange(of: model.status) { _, _ in input.route(to: model) }
                .onChange(of: model.isConnecting) { _, _ in input.route(to: model) }
                .preferredColorScheme(appearance == "light" ? .light : appearance == "dark" ? .dark : nil)
                .onAppear {
                    delegate.model = model
                    delegate.showChat = { openWindow(id: "chat") }
                    if !model.isDemo {
                        ChatShortcut.shared.toggle = { [weak target = delegate] in target?.toggleChat() }
                        ChatShortcut.shared.register(globalShortcut)
                        ChatShortcut.screenshot.toggle = { [weak target = delegate] in target?.screenshotToDot() }
                        ChatShortcut.screenshot.register(screenshotShortcut)
                        input.route(to: model)
                    }
                    delegate.routeNotification()
                }
                .onChange(of: model.access.locked) { _, locked in
                    input.route(to: model)
                    if !locked {
                        delegate.routeNotification()
                        if model.session != nil && !model.isConnecting {
                            Task { await model.refreshOrReconnect() }
                        }
                    }
                }
                .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.screensDidSleepNotification)) { _ in
                    model.lockConversation()
                }
                .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.sessionDidResignActiveNotification)) { _ in
                    model.lockConversation()
                }
                .onDisappear { model.lockConversation() }
                .onChange(of: model.messages.count) { _, _ in delegate.routeNotification() }
        }
        .defaultLaunchBehavior(.presented)
        .defaultSize(width: 700, height: 720)
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(after: .appInfo) {
                Button("Check for Updates…") {
                    openWindow(id: "chat")
                    Task { await GitHubUpdates.shared.check(model) }
                }.disabled(model.isDemo || model.access.locked || GitHubUpdates.shared.busy)
            }
            CommandGroup(replacing: .newItem) {
                Button("Open dotChat") { openWindow(id: "chat") }.keyboardShortcut("0", modifiers: .command)
            }
            CommandGroup(after: .textEditing) {
                if !model.access.locked {
                    Button("Find in Conversation…") { model.openSearch() }
                        .keyboardShortcut("f", modifiers: .command).disabled(model.session == nil)
                    Button("Find Next") { model.moveSearchResult(forward: true) }
                        .keyboardShortcut("g", modifiers: .command).disabled(model.searchResultIDs.isEmpty)
                    Button("Find Previous") { model.moveSearchResult(forward: false) }
                        .keyboardShortcut("g", modifiers: [.command, .shift]).disabled(model.searchResultIDs.isEmpty)
                    Button("Focus Message") { model.focusComposer() }
                        .keyboardShortcut("l", modifiers: .command)
                }
            }
            CommandMenu("Conversation") {
                if model.access.locked {
                    Button("Unlock…") { openWindow(id: "chat"); Task { await model.access.unlock() } }
                } else {
                    if model.access.enabled {
                        Button("Lock Conversation") { model.lockConversation() }
                        Divider()
                    }
                    Button("Screenshot to Dot…") { delegate.screenshotToDot() }
                        .disabled(model.isDemo || model.screenshotTarget == nil || delegate.input.capturing || delegate.input.editing != nil)
                    Button("Saved Messages…") { openWindow(id: "chat"); model.libraryTab = .saved }
                        .keyboardShortcut("s", modifiers: [.command, .shift]).disabled(model.session == nil || delegate.input.editing != nil)
                    Button("Reusable Prompts…") { openWindow(id: "chat"); model.showingPrompts = true }
                        .disabled(model.session == nil || delegate.input.editing != nil)
                    Button("Files…") { openWindow(id: "chat"); model.libraryTab = .files }
                        .disabled(model.session == nil || delegate.input.editing != nil)
                    Divider()
                    Button("Jump to Latest") { model.jumpToLatest() }
                        .keyboardShortcut("j", modifiers: [.command, .shift]).disabled(model.session == nil)
                    Button("Refresh Conversation") { Task { await model.refreshOrReconnect() } }
                        .keyboardShortcut("r", modifiers: .command).disabled(model.isConnecting || model.isSending)
                }
            }
            CommandGroup(after: .toolbar) {
                Divider()
                Button("Larger Text") { textSize = ChatTextSize.resolved(textSize).stepped(by: 1).rawValue }
                    .keyboardShortcut("+", modifiers: .command)
                    .disabled(ChatTextSize.resolved(textSize) == .extraLarge)
                Button("Smaller Text") { textSize = ChatTextSize.resolved(textSize).stepped(by: -1).rawValue }
                    .keyboardShortcut("-", modifiers: .command)
                    .disabled(ChatTextSize.resolved(textSize) == .compact)
                Button("Default Text Size") { textSize = ChatTextSize.standard.rawValue }
                    .keyboardShortcut("0", modifiers: [.command, .option])
            }
        }
        Settings {
            if model.access.locked { LockedConversation(access: model.access).frame(width: 520, height: 452) }
            else { SettingsView(model: model) }
        }
    }
}

@MainActor
final class DotChatAppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    let input = MacDraftInput()
    weak var model: ChatViewModel?
    var showChat: (() -> Void)?
    private var notificationTarget: (messageID: String, key: String)?

    func applicationWillFinishLaunching(_ notification: Notification) {
        if !DotChatApp.isDemo { NSApp.servicesProvider = self }
    }

    @objc(askDot:userData:error:)
    func askDot(_ pasteboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        guard !DotChatApp.isDemo else { return }
        revealChat()
        let previous = UserDefaults.standard.data(forKey: "lastConversationKey")
            .flatMap { try? JSONDecoder().decode(ConversationKey.self, from: $0) }
        guard let key = model?.session?.conversationKey ?? previous else {
            error.pointee = "Connect dotChat first, then choose Ask Dot again."
            return
        }
        guard let text = pasteboard.string(forType: .string), input.queue(text, for: key) else {
            error.pointee = "Select some text to add to your dotChat draft."
            return
        }
        if let model { input.route(to: model) }
    }

    func screenshotToDot() {
        guard let model else { return }
        input.capture(in: model) { [weak self] in self?.revealChat() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if let icon = DotChatIcon.image { NSApp.applicationIconImage = icon }
        UNUserNotificationCenter.current().delegate = self
    }

    func applicationDidResignActive(_ notification: Notification) {
        // A system authentication dialog can itself take focus.
        guard let model else { return }
        guard model.access.checking else { model.lockConversation(); return }
        // The system authentication panel can take focus. If the user left
        // dotChat during authentication, lock as soon as the panel closes.
        Task {
            while model.access.checking { try? await Task.sleep(for: .milliseconds(100)) }
            if !NSApp.isActive { model.lockConversation() }
        }
    }

    func applicationDidHide(_ notification: Notification) { model?.lockConversation() }

    func toggleChat() {
        let window = NSApp.windows.first { $0.identifier?.rawValue == "dotChatMainWindow" }
        if NSApp.isActive, let window, window.isVisible, !window.isMiniaturized {
            NSApp.hide(nil)
        } else {
            revealChat()
            if model?.access.locked == false { model?.focusComposer() }
        }
    }

    private func revealChat() {
        NSApp.unhide(nil)
        NSApp.activate()
        let window = NSApp.windows.first { $0.identifier?.rawValue == "dotChatMainWindow" }
        if let window, window.isMiniaturized { window.deminiaturize(nil) }
        showChat?()
        window?.makeKeyAndOrderFront(nil)
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            didReceive response: UNNotificationResponse) async {
        guard response.actionIdentifier == UNNotificationDefaultActionIdentifier,
              let id = response.notification.request.content.userInfo["messageID"] as? String,
              let key = response.notification.request.content.userInfo["conversationKey"] as? String else { return }
        await MainActor.run {
            notificationTarget = (id, key)
            showChat?()
            routeNotification()
        }
    }

    func routeNotification() {
        guard let notificationTarget, let model, !model.access.locked,
              let key = model.session?.conversationKey.storageKey else { return }
        guard key == notificationTarget.key else { self.notificationTarget = nil; return }
        guard model.messages.contains(where: { $0.id == notificationTarget.messageID }) else { return }
        model.jumpToMessage(notificationTarget.messageID)
        self.notificationTarget = nil
    }

    private var terminating = false
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard !terminating, let model else { return .terminateNow }
        terminating = true
        Task {
            await model.disconnect(clearView: false)
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}
