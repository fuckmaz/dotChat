import Foundation

public enum AttachmentPolicy {
    public static let maxBytes = 20 * 1024 * 1024
    public static let maxCount = 10

    private static let types = [
        "png": "image/png", "jpg": "image/jpeg", "jpeg": "image/jpeg", "webp": "image/webp",
        "gif": "image/gif", "heic": "image/heic", "heif": "image/heif", "pdf": "application/pdf",
        "txt": "text/plain", "md": "text/markdown", "csv": "text/csv"
    ]
    public static let developerExtensions: Set<String> = [
        "swift", "m", "mm", "c", "h", "cc", "cpp", "cxx", "hpp", "cs", "go", "rs", "java", "kt", "kts",
        "py", "pyi", "rb", "php", "lua", "r", "dart", "scala", "pl", "ex", "exs", "zig", "sql",
        "js", "mjs", "cjs", "ts", "tsx", "jsx", "vue", "svelte", "html", "htm", "css", "scss",
        "sh", "zsh", "bash", "fish", "ps1", "json", "jsonl", "jsonc", "xml", "yaml", "yml",
        "toml", "ini", "conf", "log", "diff", "patch", "graphql"
    ]

    public static func isDeveloperFile(_ name: String) -> Bool {
        developerExtensions.contains((name as NSString).pathExtension.lowercased())
    }

    /// Keep the original filename and use the existing plain-text upload format for code.
    /// Stage and upload the exact bytes that passed validation, even if the source changes.
    public static func read(_ file: URL) throws -> (data: Data, name: String, mime: String) {
        guard file.isFileURL else { throw DotChatError.invalidAttachment("Choose a local file.") }
        // URL resource values may be cached across an edit or a second upload.
        let attributes = try FileManager.default.attributesOfItem(atPath: file.path)
        guard attributes[.type] as? FileAttributeType == .typeRegular else {
            throw DotChatError.invalidAttachment("Choose a regular file.")
        }
        guard let size = (attributes[.size] as? NSNumber)?.intValue, (1...maxBytes).contains(size) else {
            throw DotChatError.invalidAttachment("Files must be nonempty and no larger than 20 MiB.")
        }
        let name = file.lastPathComponent
        guard name.count <= 128, !name.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else {
            throw DotChatError.invalidAttachment("Choose a file with a shorter, valid filename.")
        }
        guard let mime = types[file.pathExtension.lowercased()] ?? (isDeveloperFile(name) ? "text/plain" : nil) else {
            throw DotChatError.invalidAttachment("Choose an image, PDF, text, Markdown, CSV, source code, JSON, YAML or log file.")
        }
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        guard let bytes = try handle.read(upToCount: maxBytes + 1), bytes.count == size else {
            throw DotChatError.invalidAttachment("The file changed or exceeds 20 MiB.")
        }
        if mime.hasPrefix("text/"), !validText(bytes) {
            throw DotChatError.invalidAttachment("Choose a UTF-8 text file without binary content.")
        }
        return (bytes, name, mime)
    }

    public static func validText(_ data: Data) -> Bool {
        data.withUnsafeBytes { buffer in
            let bytes = buffer.bindMemory(to: UInt8.self)
            guard String(validating: bytes, as: UTF8.self) != nil else { return false }
            return !bytes.contains { ($0 < 32 && $0 != 9 && $0 != 10 && $0 != 13) || $0 == 127 }
        }
    }
}
