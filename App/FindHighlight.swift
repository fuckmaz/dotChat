import SwiftUI

extension EnvironmentValues {
    @Entry var findPhrase = ""
}

enum FindHighlight {
    static func apply(_ value: AttributedString, query: String) -> AttributedString {
        guard !query.isEmpty else { return value }
        var result = value
        var position = result.startIndex
        while position < result.endIndex,
              let range = result[position...].range(of: query, options: [.caseInsensitive, .diacriticInsensitive], locale: .current),
              !range.isEmpty {
            result[range].backgroundColor = Color.yellow
            result[range].foregroundColor = Color.black
            position = range.upperBound
        }
        return result
    }
}

struct FindText: View {
    @Environment(\.findPhrase) private var query
    let content: String

    init(_ content: String) { self.content = content }

    var body: some View {
        if query.isEmpty { Text(verbatim: content) }
        else { Text(FindHighlight.apply(AttributedString(content), query: query)) }
    }
}
