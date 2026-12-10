import AppKit
import SwiftUI

struct SettingsView: View {
    @Bindable var model: ChatViewModel
    @AppStorage("appearance") private var appearance = "system"
    @State private var confirmClear = false
    var body: some View {
        TabView {
            Form {
                Section {
                    HStack(spacing: 12) {
                        AvatarView(name: model.session?.user.name ?? "Your account", url: model.session?.user.avatarURL, size: 44)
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
                        Button("Choose…") { chooseCodex() }
                        Button("Reconnect") { Task { await model.reconnectWithSavedPath() } }
                            .disabled(model.isConnecting)
                        Spacer()
                    }
                    Text("Codex manages your ChatGPT sign-in. Disconnecting dotChat keeps your Codex login intact.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                HStack {
                    Button("Open ChatGPT") { model.openChatGPT() }
                    Spacer()
                    Button("Disconnect dotChat") { Task { await model.disconnect() } }
                        .disabled(model.session == nil)
                }
            }
            .formStyle(.grouped).tabItem { Label("Account", systemImage: "person.crop.circle") }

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
            }.formStyle(.grouped).tabItem { Label("Appearance", systemImage: "circle.lefthalf.filled") }

            Form {
                Section("Local storage") {
                    LabeledContent("Downloaded messages", value: "\(model.snapshot?.messages.count ?? 0)")
                    LabeledContent("Pending messages", value: "\(model.snapshot?.pendingSends.count ?? 0)")
                    Button("Clear Downloaded History…") { confirmClear = true }
                        .disabled(model.session == nil || model.isSending)
                    Text("Clears downloaded messages on this Mac. Your drafts, pending messages, and ChatGPT conversation are kept.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Section("Diagnostics") {
                    Button("Export Diagnostics…") { model.exportDiagnostics() }
                    Text("Includes app and system versions, connection status, and message counts. No messages, account identifiers, credentials, or file URLs.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Section {
                    Text("dotChat is an independent app. Its ChatGPT Dot connection may need updates when the service changes.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }.formStyle(.grouped).tabItem { Label("Storage", systemImage: "internaldrive") }
        }
        .frame(width: 520, height: 440)
        .padding(.top, 12)
        .preferredColorScheme(appearance == "light" ? .light : appearance == "dark" ? .dark : nil)
        .confirmationDialog("Clear downloaded history?", isPresented: $confirmClear) {
            Button("Clear Downloaded History", role: .destructive) { Task { await model.clearLocalCache() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Your drafts and pending messages stay on this Mac. Your conversation in ChatGPT is unchanged.")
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
