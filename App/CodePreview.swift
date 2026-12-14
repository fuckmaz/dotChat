import DotChatCore
import SwiftUI

struct CodeSample: Sendable {
    let lines: [String]
    let byteCount: Int64

    static func read(_ url: URL) -> CodeSample? {
        guard let file = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? file.close() }
        guard let size = try? file.seekToEnd(), size > 0, size <= AttachmentPolicy.maxBytes,
              (try? file.seek(toOffset: 0)) != nil,
              var bytes = try? file.read(upToCount: 8192) else { return nil }
        // The byte limit can split the final Unicode scalar.
        if bytes.count == 8192, bytes.count < size,
           let start = bytes.lastIndex(where: { $0 & 0xC0 != 0x80 }) {
            let lead = bytes[start]
            let required = lead >= 0xF0 ? 4 : lead >= 0xE0 ? 3 : lead >= 0xC2 ? 2 : 1
            if bytes.endIndex - start < required { bytes.removeSubrange(start...) }
        }
        guard AttachmentPolicy.validText(bytes) else { return nil }
        let source = String(decoding: bytes, as: UTF8.self)
        let lines = source.split(maxSplits: 3, omittingEmptySubsequences: false, whereSeparator: \.isNewline)
            .prefix(3).map { String($0.prefix(160)) }
        return CodeSample(lines: lines, byteCount: Int64(size))
    }
}

enum CodeSyntax {
    // Limit both parsing and attribute runs. Large blocks remain selectable as plain text.
    private static let tokens = try! NSRegularExpression(
        pattern: ##"(//[^\r\n]*|#[^\r\n]*|-- [^\r\n]*)|("(?:[^"\\\r\n]|\\.)*"|'(?:[^'\\\r\n]|\\.)*')|(\b\d+(?:\.\d+)?\b)|\b(?:func|let|var|const|return|guard|if|else|switch|case|break|continue|for|while|in|of|try|catch|throw|throws|do|defer|async|await|import|from|as|public|private|static|class|enum|struct|protocol|actor|type|interface|export|default|function|def|fn|mut|new|self|this|nil|null|true|false|True|False|None|ERROR|WARN|INFO|DEBUG)\b|(?<![\w.-])[\w.-]+(?=:\s)"##)

    static func highlight(_ code: String, dark: Bool) -> AttributedString {
        var result = AttributedString(code)
        guard code.utf8.count <= 16_384 else { return result }
        for match in tokens.matches(in: code, range: NSRange(code.startIndex..., in: code)).prefix(600) {
            guard let bounds = Range(match.range, in: code),
                  let start = AttributedString.Index(bounds.lowerBound, within: result),
                  let end = AttributedString.Index(bounds.upperBound, within: result) else { continue }
            let color: Color
            if match.range(at: 1).location != NSNotFound { color = .secondary }
            else if match.range(at: 2).location != NSNotFound {
                color = dark ? Color(red: 0.55, green: 0.88, blue: 0.76) : Color(red: 0.0, green: 0.40, blue: 0.28)
            } else if match.range(at: 3).location != NSNotFound {
                color = dark ? Color(red: 1, green: 0.72, blue: 0.46) : Color(red: 0.68, green: 0.25, blue: 0.02)
            } else {
                color = dark ? Color(red: 1, green: 0.63, blue: 0.88) : Color(red: 0.60, green: 0.04, blue: 0.53)
            }
            result[start..<end].foregroundColor = color
        }
        return result
    }

    static func filename(_ language: String?) -> String {
        let aliases = ["python": "py", "javascript": "js", "typescript": "ts", "ruby": "rb",
                       "shell": "sh", "rust": "rs", "c++": "cpp", "c#": "cs", "kotlin": "kt", "markdown": "md"]
        let key = language?.lowercased().split(whereSeparator: \.isWhitespace).first.map(String.init) ?? ""
        let ext = aliases[key] ?? key
        return AttachmentPolicy.developerExtensions.contains(ext) || ["md", "csv"].contains(ext) ? "Code." + ext : "Code.txt"
    }

    static func write(_ code: String, to url: URL) throws {
        try Data(code.utf8).write(to: url, options: .atomic)
    }
}

struct CodePreview: View {
    let name: String
    let byteCount: Int64?
    let sample: CodeSample?
    let opening: Bool
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 7) {
                Image(systemName: "chevron.left.forwardslash.chevron.right").foregroundStyle(.secondary)
                FindText(name).fontWeight(.semibold).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
                if let size = byteCount ?? sample?.byteCount {
                    Text(ByteCountFormatter.string(fromByteCount: size, countStyle: .file))
                        .font(.caption2).foregroundStyle(.secondary).fixedSize()
                }
                if opening { ProgressView().controlSize(.mini) }
                else { Image(systemName: "arrow.up.right").foregroundStyle(.secondary) }
            }
            .font(.caption).padding(.horizontal, 10).frame(height: 31)
            .background(.primary.opacity(0.045))
            if let sample {
                Divider()
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(sample.lines.indices, id: \.self) { i in
                        Text(CodeSyntax.highlight(sample.lines[i], dark: scheme == .dark))
                            .font(.system(size: 11, design: .monospaced)).lineLimit(1)
                    }
                }
                .padding(.horizontal, 10).padding(.vertical, 7)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(scheme == .dark ? Color.black.opacity(0.32) : Color.white.opacity(0.67))
        .clipShape(RoundedRectangle(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(.primary.opacity(0.11)))
        .contentShape(Rectangle())
    }
}

struct DraftCodePreview: View {
    let file: PendingAttachment
    @State private var sample: CodeSample?
    var body: some View {
        CodePreview(name: file.name, byteCount: nil, sample: sample, opening: false)
            .task(id: file.id) {
                let url = file.localURL
                let result = await Task.detached(priority: .utility) { CodeSample.read(url) }.value
                if !Task.isCancelled { sample = result }
            }
    }
}
