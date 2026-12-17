import ImageIO
import SwiftUI

struct MarkupEditor: View {
    let url: URL
    let onSave: (URL) -> Void
    let onCancel: () -> Void

    @State private var screenshot: MarkupImage?
    @State private var loadError: String?

    var body: some View {
        Group {
            if let screenshot, screenshot.url == url {
                MarkupWorkspace(screenshot: screenshot, onSave: onSave, onCancel: onCancel)
                    .id(url)
            } else {
                VStack {
                    if let loadError {
                        ContentUnavailableView("Couldn’t Open Screenshot", systemImage: "photo", description: Text(loadError))
                    } else {
                        ProgressView().accessibilityLabel("Opening screenshot")
                    }
                    Button("Cancel", action: onCancel).keyboardShortcut(.cancelAction)
                }
            }
        }
        .frame(minWidth: 340, idealWidth: 900, maxWidth: .infinity,
               minHeight: 260, idealHeight: 600, maxHeight: .infinity)
        .task(id: url) {
            loadError = nil
            do {
                let image = try await MarkupImage.load(url)
                try Task.checkCancellation()
                screenshot = image
            } catch {
                if !Task.isCancelled { loadError = error.localizedDescription }
            }
        }
    }
}

private struct MarkupWorkspace: View {
    let screenshot: MarkupImage
    let onSave: (URL) -> Void
    let onCancel: () -> Void

    @State private var tool = MarkupStroke.Tool.pen
    @State private var color = Color.red
    @State private var strokes: [MarkupStroke] = []
    @State private var undone: [MarkupStroke] = []
    @State private var isDrawing = false
    @State private var isSaving = false
    @State private var saveError: String?

    var body: some View {
        VStack(spacing: 0) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 16) {
                    tools
                    Spacer(minLength: 0)
                    actions
                }
                VStack(spacing: 8) {
                    tools
                    actions
                }
            }
            .padding(12)

            Image(decorative: screenshot.image, scale: 1)
                .resizable()
                .scaledToFit()
                // Only the fitted image receives drags, never the letterbox around it.
                .overlay {
                    MarkupCanvas(screenshot: screenshot, tool: tool, color: NSColor(color).cgColor,
                                 strokes: strokes, isDrawing: $isDrawing) { stroke in
                        strokes.append(stroke)
                        undone.removeAll()
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(.quaternary)
                .overlay {
                    if isSaving {
                        ProgressView().padding(12).background(.regularMaterial, in: .circle)
                            .accessibilityLabel("Saving markup")
                    }
                }
        }
        .disabled(isSaving)
        .interactiveDismissDisabled(isSaving)
        .task(id: isSaving) {
            guard isSaving else { return }
            defer { isSaving = false }
            do {
                let copy = try await screenshot.save(strokes)
                try Task.checkCancellation()
                onSave(copy)
            } catch {
                if !Task.isCancelled { saveError = error.localizedDescription }
            }
        }
        .alert("Couldn’t Save Markup", isPresented: Binding(
            get: { saveError != nil },
            set: { if !$0 { saveError = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(saveError ?? "")
        }
    }

    private var tools: some View {
        HStack(spacing: 8) {
            Picker("Tool", selection: $tool) {
                ForEach(MarkupStroke.Tool.allCases, id: \.self) { tool in
                    Label(tool.rawValue, systemImage: tool.symbol).tag(tool).help(tool.rawValue)
                }
            }
            .pickerStyle(.segmented)
            .labelStyle(.iconOnly)
            ColorPicker("Ink color", selection: $color, supportsOpacity: false)
                .disabled(tool == .redact)
                .help("Ink color")
        }
        .labelsHidden()
        .fixedSize()
    }

    private var actions: some View {
        HStack(spacing: 8) {
            Button("Undo", systemImage: "arrow.uturn.backward") {
                if let stroke = strokes.popLast() { undone.append(stroke) }
            }
            .keyboardShortcut("z")
            .disabled(strokes.isEmpty || isDrawing)
            .help("Undo")
            Button("Redo", systemImage: "arrow.uturn.forward") {
                if let stroke = undone.popLast() { strokes.append(stroke) }
            }
            .keyboardShortcut("z", modifiers: [.command, .shift])
            .disabled(undone.isEmpty || isDrawing)
            .help("Redo")
            Button("Cancel", action: onCancel)
                .keyboardShortcut(.cancelAction)
            Button("Done") { isSaving = true }
                .keyboardShortcut(.defaultAction)
                .disabled(isDrawing)
        }
        .labelStyle(.iconOnly)
        .fixedSize()
    }

}

/// Keep the active stroke in AppKit so pointer motion doesn't rebuild the SwiftUI workspace.
private struct MarkupCanvas: NSViewRepresentable {
    let screenshot: MarkupImage
    let tool: MarkupStroke.Tool
    let color: CGColor
    let strokes: [MarkupStroke]
    @Binding var isDrawing: Bool
    let commit: (MarkupStroke) -> Void

    func makeNSView(context: Context) -> Surface { Surface(canvas: self) }

    func updateNSView(_ view: Surface, context: Context) {
        view.canvas = self
        view.needsDisplay = true
    }

    final class Surface: NSView {
        var canvas: MarkupCanvas
        private var draft: MarkupStroke?

        init(canvas: MarkupCanvas) {
            self.canvas = canvas
            super.init(frame: .zero)
        }

        required init?(coder: NSCoder) { nil }
        override var isFlipped: Bool { true }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func resetCursorRects() { addCursorRect(bounds, cursor: .crosshair) }

        override func draw(_ dirtyRect: NSRect) {
            guard let graphics = NSGraphicsContext.current?.cgContext else { return }
            let pixels = canvas.screenshot.pixels
            graphics.scaleBy(x: bounds.width / pixels.width, y: bounds.height / pixels.height)
            for stroke in canvas.strokes { stroke.draw(in: graphics) }
            draft?.draw(in: graphics)
        }

        private func point(_ event: NSEvent) -> CGPoint {
            canvas.screenshot.pixelPoint(convert(event.locationInWindow, from: nil), in: bounds.size)
        }

        override func mouseDown(with event: NSEvent) {
            draft = MarkupStroke(tool: canvas.tool, color: canvas.color,
                                 width: 3 * canvas.screenshot.pixels.width / bounds.width, start: point(event))
            canvas.isDrawing = true
            needsDisplay = true
        }

        override func mouseDragged(with event: NSEvent) {
            draft?.extend(to: point(event))
            needsDisplay = true
        }

        override func mouseUp(with event: NSEvent) {
            guard var stroke = draft else { return }
            draft = nil
            canvas.isDrawing = false
            stroke.extend(to: point(event))
            if stroke.isVisible { canvas.commit(stroke) }
            needsDisplay = true
        }
    }
}

/// Both the live overlay and PNG use top-left coordinates in the source image's pixels.
nonisolated struct MarkupStroke: Sendable {
    enum Tool: String, CaseIterable {
        case pen = "Pen", arrow = "Arrow", rectangle = "Rectangle", redact = "Redact"

        var symbol: String {
            switch self {
            case .pen: "pencil.tip"
            case .arrow: "arrow.up.right"
            case .rectangle: "rectangle"
            case .redact: "rectangle.fill"
            }
        }
    }

    let tool: Tool
    let color: CGColor
    let width: CGFloat
    let start: CGPoint
    var points: [CGPoint] = []

    private var end: CGPoint { points.last ?? start }
    private var bounds: CGRect {
        CGRect(x: start.x, y: start.y, width: end.x - start.x, height: end.y - start.y).standardized
    }

    var isVisible: Bool {
        switch tool {
        case .pen: true
        case .arrow: start != end
        case .rectangle, .redact: !bounds.isEmpty
        }
    }

    mutating func extend(to point: CGPoint) {
        guard point != end else { return }
        if tool == .pen { points.append(point) } else { points = [point] }
    }

    func draw(in context: CGContext) {
        guard isVisible else { return }
        context.saveGState()
        defer { context.restoreGState() }
        context.setStrokeColor(color)
        context.setLineWidth(width)
        context.setLineCap(.round)
        context.setLineJoin(.round)
        switch tool {
        case .pen:
            if points.isEmpty {
                context.setFillColor(color)
                context.fillEllipse(in: bounds.insetBy(dx: -width / 2, dy: -width / 2))
            } else {
                context.move(to: start)
                for point in points { context.addLine(to: point) }
                context.strokePath()
            }
        case .arrow:
            let dx = end.x - start.x, dy = end.y - start.y
            let angle = atan2(dy, dx)
            let length = min(width * 5, hypot(dx, dy) / 2)
            context.move(to: start)
            context.addLine(to: end)
            for side in [angle - .pi / 6, angle + .pi / 6] {
                context.move(to: end)
                context.addLine(to: CGPoint(x: end.x - length * cos(side), y: end.y - length * sin(side)))
            }
            context.strokePath()
        case .rectangle:
            context.stroke(bounds)
        case .redact:
            // Cover every touched pixel, including fractional edges, with fully opaque black.
            context.setShouldAntialias(false)
            context.setFillColor(CGColor(gray: 0, alpha: 1))
            context.fill(bounds.integral)
        }
    }
}

nonisolated struct MarkupImage: Sendable {
    let url: URL
    let image: CGImage
    let scale: CGFloat

    var pixels: CGSize { CGSize(width: image.width, height: image.height) }

    @concurrent static func load(_ url: URL) async throws -> MarkupImage {
        let options = [kCGImageSourceShouldCacheImmediately: true] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, options)
        else { throw CocoaError(.fileReadCorruptFile, userInfo: [NSURLErrorKey: url]) }
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let dpi = properties?[kCGImagePropertyDPIWidth] as? CGFloat ?? 72
        return MarkupImage(url: url, image: image, scale: dpi / 72)
    }

    func pixelPoint(_ location: CGPoint, in size: CGSize) -> CGPoint {
        CGPoint(
            x: min(1, max(0, location.x / size.width)) * pixels.width,
            y: min(1, max(0, location.y / size.height)) * pixels.height
        )
    }

    @concurrent func save(_ strokes: [MarkupStroke]) async throws -> URL {
        let copy = url.deletingLastPathComponent().appending(path: "markup-\(UUID().uuidString).png")
        let space = image.colorSpace ?? CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(
            data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
            space: space.model == .rgb ? space : CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { throw CocoaError(.fileWriteUnknown) }
        context.draw(image, in: CGRect(origin: .zero, size: pixels))
        context.translateBy(x: 0, y: pixels.height)
        context.scaleBy(x: 1, y: -1)
        for stroke in strokes { stroke.draw(in: context) }
        guard let rendered = context.makeImage() else { throw CocoaError(.fileWriteUnknown) }
        try Task.checkCancellation()
        try rendered.writePNG(to: copy, scale: scale)
        return copy
    }
}
