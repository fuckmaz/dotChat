import ServiceManagement
import SwiftUI

struct LoginItemSettings: View {
    let demo: Bool
    @State private var status: SMAppService.Status = .notRegistered
    @State private var failure: String?

    static func isRegistered(_ status: SMAppService.Status) -> Bool {
        status == .enabled || status == .requiresApproval
    }

    var body: some View {
        Toggle("Launch at Login", isOn: Binding(
            get: { Self.isRegistered(status) },
            set: { enabled in
                guard !demo else { return }
                do {
                    if enabled { try SMAppService.mainApp.register() }
                    else { try SMAppService.mainApp.unregister() }
                    failure = nil
                } catch {
                    failure = error.localizedDescription
                }
                refresh()
            }))
            .disabled(demo || status == .notFound)
            .onAppear { refresh() }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                refresh()
            }
        if status == .requiresApproval {
            Text("Launch at Login is paused until you allow dotChat in System Settings.")
                .font(.caption).foregroundStyle(.secondary)
            Button("Open Login Items…") { SMAppService.openSystemSettingsLoginItems() }
        } else if status == .notFound {
            Text("macOS couldn’t locate dotChat. Install it in Applications and try again.")
                .font(.caption).foregroundStyle(.secondary)
        }
        if let failure { Text(failure).font(.caption).foregroundStyle(.secondary) }
    }

    private func refresh() {
        guard !demo else { return }
        status = SMAppService.mainApp.status
    }
}
