import SwiftUI
import DotChatCore

/// Read-only message metadata, separate from the glass control layer.
struct MessageReactionsView: View {
    @Environment(\.colorScheme) private var colorScheme
    let message: Message
    let userID: String?
    let userName: String
    let dotName: String

    var body: some View {
        HStack(spacing: 5) {
            ForEach(message.reactionSummaries) { reaction in
                HStack(spacing: 4) {
                    Text(reaction.emoji).font(.system(size: 15))
                    if reaction.count > 1 {
                        Text(reaction.count, format: .number).font(.caption.weight(.medium)).foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 7).padding(.vertical, 3)
                .background(colorScheme == .dark ? Color(white: 0.16) : Color(nsColor: .controlBackgroundColor), in: Capsule())
                .overlay(Capsule().stroke(.primary.opacity(0.12)))
                .shadow(color: .black.opacity(0.12), radius: 2, y: 1)
                .help(description(reaction))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(description(reaction))
                .accessibilityIdentifier("messageReaction")
            }
        }
    }

    private func description(_ reaction: MessageReactionSummary) -> String {
        let names = reaction.participantIDs.map { $0 == userID ? userName : dotName }
        return "\(names.joined(separator: " and ")) reacted \(reaction.emoji)"
    }
}
