import SwiftUI

// Reproducible native previews can request the opaque accessibility treatment.
// This only reduces effects; it never overrides the user's accessibility needs.
private struct OpaqueChatControlsKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var opaqueChatControls: Bool {
        get { self[OpaqueChatControlsKey.self] }
        set { self[OpaqueChatControlsKey.self] = newValue }
    }
}

/// A control surface, with a solid alternative for accessibility preferences.
/// Conversation content keeps its own opaque background.
struct ChatGlassSurface: ViewModifier {
    var cornerRadius: CGFloat
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.opaqueChatControls) private var opaqueControls

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        if opaqueControls || reduceTransparency || contrast == .increased {
            content
                .background(ChatPalette.composer(colorScheme), in: shape)
                .overlay(shape.stroke(.primary.opacity(contrast == .increased ? 0.45 : 0.18)))
        } else {
            content.glassEffect(.regular, in: shape)
        }
    }
}

extension View {
    func chatGlassSurface(cornerRadius: CGFloat = 24) -> some View {
        modifier(ChatGlassSurface(cornerRadius: cornerRadius))
    }

    func chatGlassButton(prominent: Bool = false) -> some View {
        modifier(ChatGlassButton(prominent: prominent))
    }
}

private struct ChatGlassButton: ViewModifier {
    let prominent: Bool
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.opaqueChatControls) private var opaqueControls

    @ViewBuilder func body(content: Content) -> some View {
        if opaqueControls || reduceTransparency || contrast == .increased {
            content.buttonStyle(OpaqueChatButtonStyle(prominent: prominent))
        } else {
            if prominent { content.buttonStyle(.glassProminent) }
            else { content.buttonStyle(.glass) }
        }
    }
}

private struct OpaqueChatButtonStyle: ButtonStyle {
    let prominent: Bool
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.colorSchemeContrast) private var contrast

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .padding(10)
            .foregroundStyle(prominent ? Color.white : Color.primary)
            .background(prominent ? Color.accentColor : Color(nsColor: .controlBackgroundColor), in: Capsule())
            .overlay(Capsule().stroke(.primary.opacity(contrast == .increased ? 0.45 : 0.18)))
            .opacity(!isEnabled ? 0.4 : configuration.isPressed ? 0.75 : 1)
    }
}
