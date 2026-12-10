import AppKit
import SwiftUI

@main
struct DotChatApp: App {
    @NSApplicationDelegateAdaptor(DotChatAppDelegate.self) private var delegate
    @State private var model: ChatViewModel
    @AppStorage("appearance") private var appearance = "system"
    @Environment(\.openWindow) private var openWindow

    init() {
        let arguments = ProcessInfo.processInfo.arguments
        let testHost = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
        let demo = arguments.contains("--demo") || arguments.contains("--ui-testing") || testHost
        _model = State(initialValue: ChatViewModel(isDemo: demo))
    }

    var body: some Scene {
        Window("dotChat", id: "chat") {
            ChatView(model: model)
                .preferredColorScheme(appearance == "light" ? .light : appearance == "dark" ? .dark : nil)
                .onAppear { delegate.model = model }
        }
        .defaultSize(width: 820, height: 720)
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Open dotChat") { openWindow(id: "chat") }.keyboardShortcut("0", modifiers: .command)
            }
            CommandGroup(after: .textEditing) {
                Button("Find in Conversation…") { model.showingSearch = true }
                    .keyboardShortcut("f", modifiers: .command).disabled(model.session == nil)
                Button("Focus Message") { model.focusRequest = UUID() }
                    .keyboardShortcut("l", modifiers: .command)
            }
        }
        Settings { SettingsView(model: model) }
    }
}

@MainActor
final class DotChatAppDelegate: NSObject, NSApplicationDelegate {
    weak var model: ChatViewModel?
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
