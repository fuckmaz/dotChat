import AppKit
import SwiftUI
import DotChatCore

struct AvatarView: View {
    let name: String
    let url: URL?
    var size: CGFloat = 32
    var isDot = false
    @State private var data: Data?

    var body: some View {
        ZStack {
            Circle().fill(Color.secondary.opacity(0.13))
            if let data, let image = NSImage(data: data) {
                Image(nsImage: image).resizable().scaledToFit()
            } else if isDot, let icon = DotChatIcon.image {
                Image(nsImage: icon).resizable().scaledToFit().scaleEffect(1.25)
            } else {
                Text(initials).font(.system(size: size * 0.34, weight: .semibold)).foregroundStyle(.secondary)
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .accessibilityLabel("\(name) avatar")
        .task(id: url) {
            data = nil
            guard let url else { return }
            let loaded = try? await AvatarLoader.shared.data(for: url)
            guard !Task.isCancelled else { return }
            data = loaded
        }
    }
    private var initials: String {
        let words = name.split(separator: " ")
        return words.prefix(2).compactMap(\.first).map(String.init).joined().uppercased()
    }
}
