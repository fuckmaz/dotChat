import SwiftUI
import ImageIO
import UniformTypeIdentifiers

struct ScreenshotEdit {
    enum Tool: String, CaseIterable {
        case crop = "Crop", highlight = "Highlight", redact = "Redact"
    }

    let tool: Tool
    // Coordinates are pixels from the top left of the current crop.
    let rect: CGRect

    static func render(_ original: CGImage, edits: [Self]) -> CGImage? {
        var image = original
        for edit in edits {
            let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
            let area = edit.rect.standardized.integral.intersection(bounds)
            guard !area.isEmpty else { return nil }
            if edit.tool == .crop {
                guard let cropped = image.cropping(to: area) else { return nil }
                image = cropped
                continue
            }
            guard let context = CGContext(data: nil, width: image.width, height: image.height,
                                          bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
            context.draw(image, in: bounds)
            if edit.tool == .redact {
                context.setBlendMode(.copy)
                context.setShouldAntialias(false)
                context.setFillColor(red: 0, green: 0, blue: 0, alpha: 1)
            } else {
                context.setFillColor(red: 1, green: 0.84, blue: 0, alpha: 0.45)
            }
            context.fill(CGRect(x: area.minX, y: bounds.height - area.maxY, width: area.width, height: area.height))
            guard let rendered = context.makeImage() else { return nil }
            image = rendered
        }
        return image
    }

    // Create a new, single-image PNG. Never copy source metadata, thumbnails or edit history.
    static func export(_ image: CGImage, edits: [Self] = []) -> Data? {
        let png = NSMutableData()
        guard let rendered = render(image, edits: edits),
              let destination = CGImageDestinationCreateWithData(png, UTType.png.identifier as CFString, 1, nil)
        else { return nil }
        CGImageDestinationAddImage(destination, rendered, nil)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return png as Data
    }
}

struct ScreenshotEditor: View {
    private let original: CGImage
    private let attach: (Data) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var tool = ScreenshotEdit.Tool.redact
    @State private var image: CGImage
    @State private var edits: [ScreenshotEdit] = []
    @State private var selection: CGRect?
    @State private var failure: String?

    init(image: CGImage, attach: @escaping (Data) -> Void) {
        original = image
        _image = State(initialValue: image)
        self.attach = attach
    }

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Text("Edit Screenshot").font(.headline)
                Spacer()
                Button("Undo", systemImage: "arrow.uturn.backward") {
                    let previous = Array(edits.dropLast())
                    guard let restored = ScreenshotEdit.render(original, edits: previous) else { return }
                    edits = previous
                    image = restored
                    failure = nil
                }.disabled(edits.isEmpty).keyboardShortcut("z")
            }
            Picker("Tool", selection: $tool) {
                ForEach(ScreenshotEdit.Tool.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented).labelsHidden()
            GeometryReader { proxy in
                let scale = min(proxy.size.width / CGFloat(image.width), proxy.size.height / CGFloat(image.height))
                let width = CGFloat(image.width) * scale
                let height = CGFloat(image.height) * scale
                Image(decorative: image, scale: 1)
                    .resizable().frame(width: width, height: height)
                    .overlay(alignment: .topLeading) {
                        if let selection {
                            Rectangle()
                                .fill(tool == .redact ? Color.black : tool == .highlight ? .yellow.opacity(0.45) : .clear)
                                .border(Color.accentColor)
                                .frame(width: selection.width, height: selection.height)
                                .offset(x: selection.minX, y: selection.minY)
                        }
                    }
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 1)
                        .onChanged { drag in
                            let area = CGRect(x: drag.startLocation.x, y: drag.startLocation.y,
                                              width: drag.translation.width, height: drag.translation.height)
                            selection = area.standardized.intersection(CGRect(x: 0, y: 0, width: width, height: height))
                        }
                        .onEnded { _ in
                            defer { selection = nil }
                            guard let selection, !selection.isEmpty, scale > 0 else { return }
                            let pixels = selection.applying(CGAffineTransform(scaleX: 1 / scale, y: 1 / scale))
                            let edit = ScreenshotEdit(tool: tool, rect: pixels)
                            guard let result = ScreenshotEdit.render(image, edits: [edit]) else {
                                failure = "Couldn’t apply this edit. Try again."
                                return
                            }
                            image = result
                            edits.append(edit)
                            failure = nil
                        })
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Screenshot, \(image.width) by \(image.height) pixels, \(edits.count) edits")
                    .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
            }
            .background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
            Text(failure ?? "Drag over the image to \(tool.rawValue.lowercased()) an area.")
                .font(.callout).foregroundStyle(.secondary)
            HStack {
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button("Add to Draft") {
                    guard let png = ScreenshotEdit.export(image), png.count <= 20 * 1024 * 1024 else {
                        failure = "Couldn’t export within 20 MiB. Crop the screenshot and retry."
                        return
                    }
                    attach(png)
                    dismiss()
                }.keyboardShortcut(.defaultAction).disabled(selection != nil || failure != nil)
            }
        }
        .padding(18)
        .frame(minWidth: 360, idealWidth: 640, minHeight: 350, idealHeight: 480)
    }
}
