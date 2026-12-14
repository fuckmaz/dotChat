import SwiftUI

enum ChatTextSize: Int, CaseIterable, Identifiable {
    case compact = 13, standard = 14, comfortable = 16, large = 18, extraLarge = 20
    static let preferenceKey = "chatTextSize"
    var id: Int { rawValue }
    var points: CGFloat { CGFloat(rawValue) }
    var label: String { "\(rawValue) pt" }
    static func resolved(_ value: Int) -> Self { Self(rawValue: value) ?? .standard }
    func stepped(by offset: Int) -> Self {
        let sizes = Self.allCases
        let index = sizes.firstIndex(of: self) ?? 1
        return sizes[min(max(index + offset, 0), sizes.count - 1)]
    }
}

private struct ChatBodyFontSizeKey: EnvironmentKey {
    static let defaultValue: CGFloat = 14
}
extension EnvironmentValues {
    var chatBodyFontSize: CGFloat {
        get { self[ChatBodyFontSizeKey.self] }
        set { self[ChatBodyFontSizeKey.self] = newValue }
    }
}
