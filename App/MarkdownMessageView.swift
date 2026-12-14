import AppKit
import Markdown
import SwiftUI

extension EnvironmentValues {
    @Entry var codeFileModel: ChatViewModel?
}

struct MarkdownMessageView: View {
    let source: String
    var body: some View {
        MarkdownBlocks(blocks: Array(Document(parsing: source).children))
            .textSelection(.enabled)
            .environment(\.openURL, OpenURLAction { url in
                guard let scheme = url.scheme?.lowercased(), ["https", "http", "mailto"].contains(scheme) else { return .discarded }
                return .systemAction
            })
    }
}

private struct MarkdownBlocks: View {
    let blocks: [any Markup]
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                MarkdownBlockView(block: block)
            }
        }
    }
}

private struct MarkdownBlockView: View {
    @Environment(\.findPhrase) private var query
    @Environment(\.chatBodyFontSize) private var fontSize
    let block: any Markup
    var body: some View {
        if let code = block as? CodeBlock {
            CodeBlockView(code: code.code, language: code.language)
        } else if let heading = block as? Heading {
            inline(markdownInlineSource(heading)).font(.system(size: fontSize + (heading.level == 1 ? 7 : 3), weight: .semibold))
        } else if let list = block as? UnorderedList {
            listContent(Array(list.children), start: nil)
        } else if let list = block as? OrderedList {
            listContent(Array(list.children), start: Int(list.startIndex))
        } else if let quote = block as? BlockQuote {
            HStack(alignment: .top, spacing: 12) {
                RoundedRectangle(cornerRadius: 2).fill(.secondary.opacity(0.35)).frame(width: 3)
                MarkdownBlocks(blocks: Array(quote.children)).foregroundStyle(.secondary)
            }.fixedSize(horizontal: false, vertical: true)
        } else if let table = block as? Markdown.Table {
            MarkdownTableView(table: table)
        } else if block is ThematicBreak {
            Divider().padding(.vertical, 4)
        } else if block is HTMLBlock {
            // Treat remote HTML as plain text; never execute or embed it.
            FindText(block.detachedFromParent.format()).font(.system(size: fontSize, design: .monospaced)).foregroundStyle(.secondary)
        } else {
            inline(block.detachedFromParent.format())
        }
    }

    private func inline(_ value: String) -> SwiftUI.Text {
        let source = value.trimmingCharacters(in: .newlines)
        let parsed = try? AttributedString(markdown: source,
            options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))
        return SwiftUI.Text(FindHighlight.apply(parsed ?? AttributedString(source), query: query))
    }

    private func listContent(_ items: [any Markup], start: Int?) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                HStack(alignment: .firstTextBaseline, spacing: 9) {
                    SwiftUI.Text(start.map { "\($0 + index)." } ?? "•")
                        .foregroundStyle(.secondary).frame(minWidth: 13, alignment: .trailing)
                    MarkdownBlocks(blocks: Array(item.children))
                }
            }
        }
    }
}

private struct CodeBlockView: View {
    @Environment(\.chatBodyFontSize) private var fontSize
    let code: String
    let language: String?
    @State private var copyRequest: UUID?
    @Environment(\.codeFileModel) private var model
    @State private var wraps = true
    @State private var saveError: String?
    @Environment(\.colorScheme) private var scheme
    @Environment(\.findPhrase) private var query

    private var content: some View {
        let visible = code.hasSuffix("\n") ? String(code.dropLast()) : code
        let rich = CodeSyntax.highlight(visible, dark: scheme == .dark)
        return SwiftUI.Text(FindHighlight.apply(rich, query: query))
            .font(.system(size: max(12, fontSize - 1), design: .monospaced))
            .textSelection(.enabled).padding(12)
    }

    private func save() {
        guard let model, let origin = model.fileAccess else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = CodeSyntax.filename(language)
        panel.begin { [weak model] response in
            guard response == .OK, let url = panel.url, model?.fileAccess == origin else { return }
            do { try CodeSyntax.write(code, to: url) }
            catch { saveError = error.localizedDescription }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                SwiftUI.Text(language?.isEmpty == false ? language! : "Code")
                    .font(.caption.weight(.medium)).foregroundStyle(.secondary).lineLimit(1)
                Spacer(minLength: 3)
                Toggle(isOn: $wraps) {
                    Label("Wrap Lines", systemImage: "return")
                }.toggleStyle(.button).labelStyle(.iconOnly).controlSize(.small)
                 .help("Wrap lines").accessibilityLabel("Wrap lines")
                Button("Save as File…", systemImage: "square.and.arrow.down", action: save)
                    .labelStyle(.iconOnly).buttonStyle(.plain).help("Save as File…")
                Button {
                    NSPasteboard.general.clearContents()
                    copyRequest = NSPasteboard.general.setString(code, forType: .string) ? UUID() : nil
                } label: {
                    Label(copyRequest != nil ? "Copied" : "Copy", systemImage: copyRequest != nil ? "checkmark" : "doc.on.doc")
                        .font(.caption)
                }.buttonStyle(.plain).help("Copy code")
                    .task(id: copyRequest) {
                        guard copyRequest != nil else { return }
                        do { try await Task.sleep(for: .seconds(2)) } catch { return }
                        copyRequest = nil
                    }
                    .onChange(of: code) { copyRequest = nil }
            }.padding(.horizontal, 12).padding(.vertical, 8)
            Divider()
            if wraps {
                content.frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
            } else {
                ScrollView(.horizontal) { content.fixedSize() }
                    .background(ReplySwipeSurface())
            }
        }
        .alert("Couldn’t save code", isPresented: Binding(get: { saveError != nil }, set: { if !$0 { saveError = nil } })) {
            Button("OK") { saveError = nil }
        } message: { SwiftUI.Text(saveError ?? "") }
        .background(.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(.primary.opacity(0.07)))
    }
}

private struct MarkdownTableView: View {
    @Environment(\.findPhrase) private var query
    let table: Markdown.Table
    var body: some View {
        ScrollView(.horizontal) {
            Grid(alignment: .leading, horizontalSpacing: 0, verticalSpacing: 0) {
                GridRow {
                    ForEach(Array(table.head.cells.enumerated()), id: \.offset) { _, cell in
                        cellText(cell).fontWeight(.semibold).padding(10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(.primary.opacity(0.055))
                    }
                }
                ForEach(Array(table.body.rows.enumerated()), id: \.offset) { _, row in
                    GridRow {
                        ForEach(Array(row.cells.enumerated()), id: \.offset) { _, cell in
                            cellText(cell).padding(10)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .overlay(alignment: .top) { Divider() }
                        }
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(.primary.opacity(0.1)))
        }
        .background(ReplySwipeSurface())
    }
    private func cellText(_ cell: Markdown.Table.Cell) -> SwiftUI.Text {
        // Swift Markdown's formatter traps on individual table cells. Only
        // format their inline children; table structure belongs to this Grid.
        let text = markdownInlineSource(cell)
        let parsed = try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))
        return SwiftUI.Text(FindHighlight.apply(parsed ?? AttributedString(text), query: query))
    }
}

/// Container structure is rendered by SwiftUI. Detached inline nodes preserve
/// their styling without inheriting quote markers or list indentation.
func markdownInlineSource(_ markup: any Markup) -> String {
    markup.children.map { $0.detachedFromParent.format() }.joined()
}
