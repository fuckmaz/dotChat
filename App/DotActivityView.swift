import SwiftUI
import DotChatCore

struct DotActivityView: View {
    let activity: DotActivity
    let dotName: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 8) {
            if reduceMotion { Image(systemName: "ellipsis").frame(width: 12) }
            else { ProgressView().controlSize(.mini).frame(width: 12) }
            if let emoji = activity.emoji { Text(emoji).accessibilityHidden(true) }
            Text(activity.label(dotName: dotName)).font(.callout).lineLimit(2)
            Spacer(minLength: 0)
        }
        .foregroundStyle(.secondary).padding(.horizontal, 4).padding(.vertical, 3)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(activity.label(dotName: dotName))
        .accessibilityIdentifier("dotActivity")
    }
}
