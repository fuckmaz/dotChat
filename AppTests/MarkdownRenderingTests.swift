import AppKit
import Markdown
import SwiftUI
import Testing
@testable import dotChat

@Suite("Native Markdown rendering", .serialized)
@MainActor
struct MarkdownRenderingTests {
    @Test func quotedCellKeepsInlineMarkupWithoutQuotePrefix() throws {
        let document = Document(parsing: """
        > | Header |
        > | --- |
        > | **Bold** and `code` and [link](https://example.com) |
        """)
        let quote = try #require(document.child(at: 0) as? BlockQuote)
        let table = try #require(quote.child(at: 0) as? Markdown.Table)
        let row = try #require(Array(table.body.rows).first)
        let cell = try #require(Array(row.cells).first)
        let source = markdownInlineSource(cell)
        #expect(source == "**Bold** and `code` and [link](https://example.com)")
        let attributed = try AttributedString(markdown: source,
            options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))
        #expect(String(attributed.characters) == "Bold and code and link")
    }

    @Test func tablesRenderHeadersBodyAndInlineContent() async throws {
        try await render("""
        | Feature | Status | Notes |
        | :--- | :---: | ---: |
        | **Chat** | Ready | `Return` to send |
        | *Files* | Ready | [Help](https://example.com) |
        | Escaped pipe | a\\|b | ~~Old~~ and new |
        | Empty | | |
        """, name: "markdown-table")
    }

    @Test func tableInsideQuoteAndListRenders() async throws {
        try await render("""
        > | Quoted | Table |
        > | --- | --- |
        > | One | Two |

        - A list with a table:

          | Item | Count |
          | --- | --- |
          | File | 2 |
        """, name: "markdown-nested-table")
    }

    private func render(_ source: String, name: String) async throws {
        let host = NSHostingController(rootView: MarkdownMessageView(source: source)
            .padding(20).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Color(nsColor: .textBackgroundColor)).environment(\.colorScheme, .light))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 720, height: 420),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .aqua)
        defer { window.close() }
        window.contentViewController = host
        host.view.frame = NSRect(x: 0, y: 0, width: 720, height: 420)
        host.view.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(100))
        host.view.layoutSubtreeIfNeeded()
        let bitmap = try #require(host.view.bitmapImageRepForCachingDisplay(in: host.view.bounds))
        window.appearance?.performAsCurrentDrawingAppearance {
            host.view.cacheDisplay(in: host.view.bounds, to: bitmap)
        }
        let png = try #require(bitmap.representation(using: .png, properties: [:]))
        #expect(png.count > 5_000)
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let folder = root.appendingPathComponent("artifacts/screenshots")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try png.write(to: folder.appendingPathComponent("\(name).png"))
    }
}
