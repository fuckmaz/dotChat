import AppKit
import SwiftUI
import UserNotifications

struct SettingsView: View {
    @Bindable var model: ChatViewModel
    @AppStorage(ChatTextSize.preferenceKey) private var textSize = ChatTextSize.standard.rawValue
    @AppStorage("appearance") private var appearance = "system"
    @AppStorage("sendWithCommandReturn") private var sendWithCommandReturn = false
    @AppStorage("replyNotifications") private var replyNotifications = false
    @AppStorage("replyNotificationPreviews") private var replyNotificationPreviews = false
    @AppStorage(ChatShortcut.preferenceKey) private var globalShortcut = true
    @AppStorage(ChatShortcut.screenshotPreferenceKey) private var screenshotShortcut = true
    @AppStorage(MacDraftInput.editorPreference) private var editScreenshots = false
    @State private var managingPrompts = false
    @State private var notificationStatus: String?
    @State private var requestingNotifications = false
    @State private var confirmClear = false
    enum Tab: String, CaseIterable { case account, appearance, chat, storage, updates }
    @State var selectedTab: Tab = .account

    var body: some View {
        TabView(selection: $selectedTab) {
            Form {
                Section {
                    HStack(spacing: 12) {
                        if let user = model.session?.user {
                            AvatarView(name: user.name, url: user.avatarURL, size: 44)
                        } else {
                            Image(systemName: "person.crop.circle")
                                .resizable().frame(width: 44, height: 44).foregroundStyle(.secondary)
                                .accessibilityHidden(true)
                        }
                        VStack(alignment: .leading, spacing: 3) {
                            Text(model.session?.user.name ?? "ChatGPT account").font(.headline)
                            Text(model.statusLabel).foregroundStyle(.secondary).font(.callout)
                        }
                    }.padding(.vertical, 5)
                    if let dot = model.session?.dot {
                        HStack(spacing: 9) {
                            AvatarView(name: dot.displayName, url: dot.avatarURL, size: 28, isDot: true)
                            Text(dot.displayName)
                            Spacer()
                            Button("Edit in ChatGPT") { model.openChatGPT() }.buttonStyle(.borderless)
                        }
                    }
                }
                Section("Connection") {
                    TextField("Codex executable", text: $model.codexPath, prompt: Text("Automatically detected"))
                        .textFieldStyle(.roundedBorder)
                        .help("Leave empty to find your installed Codex CLI automatically.")
                    HStack {
                        Button("Choose…") { chooseCodex() }.chatGlassButton()
                        Button("Reconnect") { Task { await model.reconnectWithSavedPath() } }
                            .chatGlassButton(prominent: true)
                            .disabled(model.isConnecting || model.isSending)
                        Spacer()
                    }
                    Text("Codex manages your ChatGPT sign-in. Disconnecting dotChat keeps your Codex login intact.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                HStack {
                    Button("Open ChatGPT") { model.openChatGPT() }.chatGlassButton()
                    Spacer()
                    Button("Disconnect dotChat") { Task { await model.disconnect() } }.chatGlassButton()
                        .disabled(model.session == nil)
                }
            }
            .formStyle(.grouped).tabItem { Label("Account", systemImage: "person.crop.circle") }.tag(Tab.account)

            Form {
                Section("Appearance") {
                    Picker("Theme", selection: $appearance) {
                        Text("System").tag("system")
                        Text("Light").tag("light")
                        Text("Dark").tag("dark")
                    }.pickerStyle(.segmented)
                    Text("Follow your Mac’s appearance or choose a theme for dotChat.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Section("Reading") {
                    Picker("Text size", selection: $textSize) {
                        ForEach(ChatTextSize.allCases) { size in Text(size.label).tag(size.rawValue) }
                    }
                    Text("A little more room for your thoughts.")
                        .font(.system(size: ChatTextSize.resolved(textSize).points))
                        .padding(.vertical, 4)
                    Text("Applies to messages and the message editor. You can also use the View menu.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }.formStyle(.grouped).tabItem { Label("Appearance", systemImage: "circle.lefthalf.filled") }.tag(Tab.appearance)

            Form {
                Section("Startup") {
                    LoginItemSettings(demo: model.isDemo)
                }
                Section("Shortcuts") {
                    Toggle("Show or hide dotChat with ⌃⌥D", isOn: Binding(
                        get: { globalShortcut },
                        set: { enabled in
                            globalShortcut = enabled
                            ChatShortcut.shared.register(enabled)
                        }))
                        .disabled(model.isDemo)
                    if globalShortcut && ChatShortcut.shared.unavailable {
                        Text("Shortcut unavailable. Free Control–Option–D and re-enable it here.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Toggle("Screenshot to Dot with ⌃⌥S", isOn: Binding(
                        get: { screenshotShortcut },
                        set: { enabled in
                            screenshotShortcut = enabled
                            ChatShortcut.screenshot.register(enabled)
                        }))
                        .disabled(model.isDemo)
                    if screenshotShortcut && ChatShortcut.screenshot.unavailable {
                        Text("Shortcut unavailable. Free Control–Option–S and re-enable it here.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Toggle("Edit screenshots before attaching", isOn: $editScreenshots)
                        .disabled(model.isDemo)
                    Text("Crop, highlight or redact before adding a screenshot to your draft. To add selected text, choose Services → Ask Dot in another app.")
                        .font(.caption).foregroundStyle(.secondary)
                    Button("Manage Reusable Prompts…") { managingPrompts = true }
                        .disabled(model.session == nil)
                }
                Section("Composer") {
                    Picker("Send messages with", selection: $sendWithCommandReturn) {
                        Text("Return").tag(false)
                        Text("Command–Return").tag(true)
                    }
                }
                Section("Privacy") {
                    Toggle("Lock conversation with Touch ID", isOn: Binding(
                        get: { model.access.enabled },
                        set: { enabled in
                            Task {
                                await model.access.setEnabled(enabled)
                                if model.access.enabled {
                                    UNUserNotificationCenter.current().removeAllDeliveredNotifications()
                                }
                            }
                        }))
                        .disabled(model.isDemo || model.access.checking)
                    Text("Locks when you leave dotChat and hides notification previews. Unlock with Touch ID or your Mac login. Local files are unchanged.")
                        .font(.caption).foregroundStyle(.secondary)
                    if let error = model.access.error {
                        Text(error).font(.caption).foregroundStyle(.secondary)
                    }
                }
                Section("Notifications") {
                    Toggle("Notify me of new replies", isOn: Binding(
                        get: { replyNotifications },
                        set: { enabled in
                            if enabled { Task { await enableNotifications() } }
                            else {
                                replyNotifications = false
                                UNUserNotificationCenter.current().removeAllDeliveredNotifications()
                            }
                        }))
                        .disabled(requestingNotifications || model.isDemo)
                    Toggle("Show message previews", isOn: Binding(
                        get: { !model.access.enabled && replyNotificationPreviews },
                        set: { replyNotificationPreviews = $0 }))
                        .disabled(!replyNotifications || model.isDemo || model.access.enabled)
                    Text("Replies can notify you while dotChat is running in the background.")
                        .font(.caption).foregroundStyle(.secondary)
                    if let notificationStatus {
                        Text(notificationStatus).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }.formStyle(.grouped).tabItem { Label("Chat", systemImage: "bubble.left") }.tag(Tab.chat)

            Form {
                Section("Message history") {
                    Picker("Load messages", selection: $model.historyRange) {
                        ForEach(MessageHistoryRange.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    Text("Limits chat and search on this Mac. Older messages, bookmarks and drafts are kept.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Section("Local storage") {
                    LabeledContent("Downloaded messages", value: "\(model.snapshot?.messages.count ?? 0)")
                    LabeledContent("Pending messages", value: "\(model.snapshot?.pendingSends.count ?? 0)")
                    Button("Clear Downloaded History…") { confirmClear = true }
                        .disabled(model.session == nil || model.isSending || model.isConnecting)
                    Text("Clears downloaded messages on this Mac. Your saved messages, drafts, pending messages, and ChatGPT conversation are kept.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Section("Diagnostics") {
                    Button("Export Diagnostics…") { model.exportDiagnostics() }
                    Text("Includes app and system versions, sync time, connection status, message and transfer counts. No messages, account identifiers, credentials, or file URLs.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Section {
                    Text("dotChat is an independent app. Its ChatGPT Dot connection may need updates when the service changes.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }.formStyle(.grouped).tabItem { Label("Storage", systemImage: "internaldrive") }.tag(Tab.storage)
            UpdateSettings(model: model)
                .tabItem { Label("Updates", systemImage: "arrow.down.circle") }.tag(Tab.updates)
        }
        .frame(width: 520, height: 440)
        .padding(.top, 12)
        .preferredColorScheme(appearance == "light" ? .light : appearance == "dark" ? .dark : nil)
        .sheet(isPresented: $managingPrompts) {
            PromptManager(library: model.prompts)
                .id(model.session?.conversationKey)
        }
        .confirmationDialog("Clear downloaded history?", isPresented: $confirmClear) {
            Button("Clear Downloaded History", role: .destructive) { Task { await model.clearLocalCache() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Your saved messages, drafts and pending messages stay on this Mac. Your conversation in ChatGPT is unchanged.")
        }
    }
    private func enableNotifications() async {
        requestingNotifications = true
        defer { requestingNotifications = false }
        do {
            replyNotifications = try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert])
            notificationStatus = replyNotifications ? nil : "Allow dotChat notifications in System Settings."
        } catch {
            notificationStatus = "Couldn’t enable notifications. " + error.localizedDescription
        }
    }

    private func chooseCodex() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.message = "Choose the Codex command-line executable."
        panel.prompt = "Choose"
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            model.codexPath = url.path
        }
    }
}
