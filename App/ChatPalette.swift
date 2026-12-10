import AppKit
import SwiftUI

enum ChatPalette {
    static func background(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(red: 0.02, green: 0.02, blue: 0.027) : Color(nsColor: .textBackgroundColor)
    }
    static func composer(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(red: 0.055, green: 0.055, blue: 0.065) : Color(nsColor: .textBackgroundColor)
    }
    static func reply(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(red: 0.065, green: 0.065, blue: 0.075) : Color.primary.opacity(0.035)
    }
}
