// Renders Snappy's main views with sample data to build/snapshots, in light and dark.
// Each view appears on screen for a moment, because only the window server draws Liquid Glass.
// Run from the repository root: build/Build/Products/Debug/SnappySnapshots

import AppKit
import SwiftUI

let output = URL(filePath: "build/snapshots", directoryHint: .isDirectory)
let scratch = FileManager.default.temporaryDirectory.appending(path: "SnappySnapshots-\(UUID().uuidString)", directoryHint: .isDirectory)

func makeModel() throws -> AppModel {
    let preferences = Preferences(defaults: UserDefaults(suiteName: UUID().uuidString)!)
    preferences.libraryRoot = scratch.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    let model = AppModel(
        preferences: preferences,
        tray: Tray(directory: preferences.libraryRoot.appending(path: ".pending", directoryHint: .isDirectory)),
        flow: FlowSession(directory: scratch.appending(path: UUID().uuidString, directoryHint: .isDirectory))
    )
    try model.library.open(preferences.libraryRoot)
    return model
}

/// A stand-in for a screenshot of an app: a toolbar, a sidebar and some content blocks.
func mockScreenshot(size: CGSize, accent: NSColor) -> CGImage {
    let context = CGContext(
        data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!
    context.setFillColor(NSColor.white.cgColor)
    context.fill(CGRect(origin: .zero, size: size))
    context.setFillColor(NSColor(white: 0.94, alpha: 1).cgColor)
    context.fill(CGRect(x: 0, y: size.height - 72, width: size.width, height: 72))
    context.fill(CGRect(x: 0, y: 0, width: size.width * 0.22, height: size.height - 72))
    context.setFillColor(accent.cgColor)
    context.fill(CGRect(x: size.width - 180, y: size.height - 54, width: 140, height: 36))
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
    NSString(string: "Publish").draw(at: CGPoint(x: size.width - 148, y: size.height - 48),
                                    withAttributes: [.font: NSFont.boldSystemFont(ofSize: 20), .foregroundColor: NSColor.white])
    NSGraphicsContext.restoreGraphicsState()
    context.setFillColor(NSColor(white: 0.86, alpha: 1).cgColor)
    for row in 0..<4 {
        context.fill(CGRect(x: size.width * 0.27, y: size.height - 150 - CGFloat(row) * 90, width: size.width * 0.6, height: 44))
    }
    return context.makeImage()!
}

func addCaptures(to tray: Tray) throws {
    let screenshots = [
        (CGSize(width: 1440, height: 900), NSColor.systemBlue, "Safari — Harness · Pricing"),
        (CGSize(width: 1200, height: 260), .systemTeal, "Safari — Harness · Pricing"),
        (CGSize(width: 520, height: 880), .systemOrange, "Xcode — Harness"),
    ]
    for (size, accent, caption) in screenshots {
        let url = try tray.newCaptureURL(extension: "png")
        try mockScreenshot(size: size, accent: accent).writePNG(to: url, scale: 2)
        tray.add(url, caption: caption)
        // Capture files are named by the millisecond.
        Thread.sleep(forTimeInterval: 0.002)
    }
}

final class SnapshotPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

/// `CGWindowListCreateImage` is hidden from Swift but still exported, and needs no permission for the caller's own windows.
func capture(_ window: NSWindow, named name: String) throws {
    typealias CreateImage = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
    let createImage = unsafeBitCast(dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage"), to: CreateImage.self)
    let includingWindow: UInt32 = 1 << 3, ignoringFraming: UInt32 = 1, bestResolution: UInt32 = 1 << 3
    guard let image = createImage(.null, includingWindow, UInt32(window.windowNumber), ignoringFraming | bestResolution)?.takeRetainedValue() else {
        throw CocoaError(.fileWriteUnknown, userInfo: [NSLocalizedDescriptionKey: "The window server returned no image for \(name)."])
    }
    try image.writePNG(to: output.appending(path: "\(name).png"), scale: 2)
}

func render(
    _ view: some View, named name: String, appearance: NSAppearance.Name, isTitled: Bool = false, isKey: Bool = false,
    interact: (NSWindow) async throws -> Void = { _ in }
) async throws {
    let controller = NSHostingController(rootView: view)
    controller.sceneBridgingOptions = .all
    let window = SnapshotPanel(contentViewController: controller)
    window.styleMask = isTitled ? [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView] : [.borderless, .nonactivatingPanel]
    if isTitled { window.title = name.hasPrefix("library") ? "Pricing" : name.hasPrefix("flow") ? "Flow" : "Snappy" }
    window.appearance = NSAppearance(named: appearance)
    window.level = .floating
    window.hidesOnDeactivate = false
    window.setFrameOrigin(CGPoint(x: 40, y: 80))
    window.orderFrontRegardless()
    if isKey { window.makeKey() }
    // Thumbnails load asynchronously.
    try await Task.sleep(for: .milliseconds(900))
    try await interact(window)

    try capture(window, named: "\(name)-\(appearance == .darkAqua ? "dark" : "light")")
    window.orderOut(nil)
}

func renderTray(appearance: NSAppearance.Name) async throws {
    let model = try makeModel()
    try addCaptures(to: model.tray)
    let backdrop = mockScreenshot(size: CGSize(width: 1440, height: 900), accent: .systemIndigo)
    let tray = TrayView(model: model)
        .padding(20)
        .frame(width: 520, height: 560, alignment: .bottomTrailing)
        .background { Image(decorative: backdrop, scale: 2).resizable().aspectRatio(contentMode: .fill) }

    try await render(tray, named: "tray-strip", appearance: appearance)

    model.tray.compose()
    model.tray.note = "Tighten the header spacing and make the call to action primary."
    try await render(tray, named: "tray-composer-all", appearance: appearance, isKey: true)

    model.tray.note = ""
    model.tray.compose(focusing: model.tray.captures[1].id)
    try await render(tray, named: "tray-composer-focused", appearance: appearance)

    model.tray.note = "The avatar is clipped on the right edge."
    model.tray.isComposing = false
    model.tray.isExpanded = false
    try await render(tray, named: "tray-collapsed", appearance: appearance)

    model.tray.finish(saving: Note(url: model.library.root.appending(path: "Harness Website/2026-11-10-130211"), created: .now), captures: model.tray.captures)
    try await render(tray, named: "tray-saved", appearance: appearance)
}

func renderLibrary(appearance: NSAppearance.Name) async throws {
    let model = try makeModel()
    try addCaptures(to: model.tray)
    model.tray.compose(focusing: model.tray.captures[1].id)
    model.tray.note = "The avatar is clipped on the right edge."
    model.tray.setContext("Pricing/Header.swift:42\nHStack(spacing: 16) { … }", for: model.tray.captures[0].id)
    _ = try model.library.createFolder(named: "Harness Website")
    _ = try model.library.createFolder(named: "Pricing", in: model.library.folders.first { $0.name == "Harness Website" })
    _ = try await model.library.save(
        text: "Tighten the header spacing and make the call to action primary.",
        captures: model.tray.captures,
        inFolderNamed: "Harness Website/Pricing"
    )
    try addCaptures(to: model.tray)
    _ = try await model.library.save(
        text: "Sidebar icons are misaligned with their labels.",
        captures: Array(model.tray.captures.suffix(1)),
        inFolderNamed: "Harness Website/Pricing"
    )
    _ = try model.library.createFolder(named: "Aux")

    let folder = model.library.folders.first { $0.name == "Pricing" }
    let notes = folder?.notes.map(\.id) ?? []
    try await render(
        LibraryView(model: model, folderID: folder?.id, selection: Set(notes.suffix(1))).frame(width: 1120, height: 720),
        named: "library", appearance: appearance, isTitled: true, isKey: true
    )
    try await render(
        LibraryView(model: model, folderID: folder?.id, selection: Set(notes)).frame(width: 1120, height: 720),
        named: "library-selection", appearance: appearance, isTitled: true
    )
    // Nothing is selected to begin with, so whatever the window shows afterwards came from the clicks.
    try await render(
        LibraryView(model: model, folderID: folder?.id).frame(width: 1120, height: 720),
        named: "library-shift-click", appearance: appearance, isTitled: true, isKey: true
    ) { window in
        try await click(at: CGPoint(x: 360, y: 110), in: window)
        try await click(at: CGPoint(x: 360, y: 220), in: window, modifiers: .shift)
    }
    print(try String(contentsOf: folder!.indexURL, encoding: .utf8))
    try await render(SettingsView(model: model), named: "settings", appearance: appearance, isTitled: true)
    try await render(PromptEditor(preferences: model.preferences), named: "prompts", appearance: appearance, isKey: true)
}

func renderOverlay() async throws {
    guard let screen = NSScreen.main else { return }
    let snapshot = ScreenSnapshot(screen: screen, image: mockScreenshot(size: screen.frame.size, accent: .systemIndigo))
    let overlay = SelectionOverlay(snapshots: [], purpose: .screenshot, onSelect: { _ in }, onDismiss: {})
    defer { overlay.dismiss() }

    let selecting = SelectionView(
        overlay: overlay, snapshot: snapshot, windowFrames: [], purpose: .screenshot, onSelect: { _, _ in },
        dragged: CGRect(x: 300, y: 140, width: 420, height: 260)
    )
    try await render(selecting.frame(width: 960, height: 600, alignment: .topLeading).clipped(), named: "overlay-selection", appearance: .darkAqua)

    let idle = SelectionView(overlay: overlay, snapshot: snapshot, windowFrames: [], purpose: .screenshot, onSelect: { _, _ in })
    try await render(idle.frame(width: 960, height: 300, alignment: .bottom).clipped(), named: "overlay-hints", appearance: .darkAqua)
}

/// Sends a mouse event straight to one of this process's windows. `point` is measured from the window's top-left corner.
func mouse(_ type: NSEvent.EventType, at point: CGPoint, in window: NSWindow, modifiers: NSEvent.ModifierFlags = []) {
    let location = CGPoint(x: point.x, y: window.frame.height - point.y)
    window.sendEvent(NSEvent.mouseEvent(
        with: type, location: location, modifierFlags: modifiers, timestamp: ProcessInfo.processInfo.systemUptime,
        windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
    )!)
}

func click(at point: CGPoint, in window: NSWindow, modifiers: NSEvent.ModifierFlags = []) async throws {
    mouse(.leftMouseDown, at: point, in: window, modifiers: modifiers)
    mouse(.leftMouseUp, at: point, in: window, modifiers: modifiers)
    try await Task.sleep(for: .milliseconds(700))
}

func press(_ characters: String, keyCode: UInt16) async throws {
    NSApp.sendEvent(NSEvent.keyEvent(
        with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
        windowNumber: NSApp.keyWindow?.windowNumber ?? 0, context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: keyCode
    )!)
    try await Task.sleep(for: .milliseconds(400))
}

func pressSpace() async throws {
    try await press(" ", keyCode: 49)
}

/// Shows the real selection overlay on every display, over a stand-in for the frozen screen, and drags a selection on it.
func renderOverlayPanels() async throws {
    let snapshots = NSScreen.screens.map { ScreenSnapshot(screen: $0, image: mockScreenshot(size: $0.frame.size, accent: .systemIndigo)) }
    var selections: [ScreenSelection] = []
    let overlay = SelectionOverlay(snapshots: snapshots, purpose: .screenshot, onSelect: { selections.append($0) }, onDismiss: { print("overlay dismissed") })
    try await Task.sleep(for: .seconds(1))
    let windows = NSApp.windows.filter { $0.level == .screenSaver && $0.isVisible }
    for (index, window) in windows.enumerated() {
        print("overlay", index, "frame:", window.frame, "screen:", window.screen?.frame ?? .zero, "key:", window.isKeyWindow)
        try capture(window, named: "overlay-panel-\(index)")
    }
    guard let window = windows.first(where: \.isKeyWindow) else { return overlay.dismiss() }

    try await pressSpace()
    try capture(window, named: "overlay-window-mode")
    try await pressSpace()

    mouse(.leftMouseDown, at: CGPoint(x: 300, y: 140), in: window)
    mouse(.leftMouseDragged, at: CGPoint(x: 500, y: 300), in: window)
    mouse(.leftMouseDragged, at: CGPoint(x: 720, y: 400), in: window)
    try await Task.sleep(for: .milliseconds(400))
    try capture(window, named: "overlay-dragging")
    mouse(.leftMouseUp, at: CGPoint(x: 720, y: 400), in: window)
    try await Task.sleep(for: .milliseconds(400))
    for selection in selections {
        let cropped = selection.snapshot.cropped(to: selection.rect)
        print("selected:", selection.rect, "cropped pixels:", cropped?.width ?? 0, "x", cropped?.height ?? 0, "scale:", selection.snapshot.scale)
    }
}

/// Changes a note behind the library's back, the way an AI agent would, and reports whether the library noticed.
func checkWatcher() async throws {
    let model = try makeModel()
    try addCaptures(to: model.tray)
    let note = try await model.library.save(text: "Tighten the header.", captures: model.tray.captures, inFolderNamed: "Harness Website")
    let index = note.url.deletingLastPathComponent().appending(path: "index.md")
    let watcher = DirectoryWatcher(url: model.library.root) { try? model.library.reload() }

    let edited = try String(contentsOf: note.fileURL, encoding: .utf8).replacing("status: open", with: "status: done")
    try edited.write(to: note.fileURL, atomically: true, encoding: .utf8)
    try await Task.sleep(for: .seconds(2))
    print(
        "after an outside edit, open notes:", model.library.folders.map(\.openCount),
        "index still lists the note:", try String(contentsOf: index, encoding: .utf8).contains(note.url.lastPathComponent)
    )
    watcher.stop()
}

/// Drives the real tray window through a session and reports where it puts itself.
func renderTrayPanel() async throws {
    let model = try makeModel()
    let tray = TrayPanel(model: model)
    func report(_ state: String) throws {
        print(state, "frame:", tray.panel.frame, "visible:", tray.panel.isVisible, "key:", tray.panel.isKeyWindow)
        if tray.panel.isVisible { try capture(tray.panel, named: "panel-\(state)") }
    }

    try report("empty")
    try addCaptures(to: model.tray)
    try await Task.sleep(for: .seconds(1))
    try report("strip")
    // The strip is 136 points wide with the Note button at its foot and the newest thumbnail on top.
    try await click(at: CGPoint(x: 68, y: tray.panel.frame.height - 36), in: tray.panel)
    print("clicked Note, composing:", model.tray.isComposing)
    try report("composing")
    try await click(at: CGPoint(x: tray.panel.frame.width - 68, y: tray.panel.frame.height - 230), in: tray.panel)
    print("clicked the newest thumbnail, focused capture:", model.tray.focusedNumber ?? 0)
    try report("focused")
    try await press("x", keyCode: 7)
    // Done sits at the right of the composer's footer, where Save is when no capture has focus.
    try await click(at: CGPoint(x: 316, y: tray.panel.frame.height - 38), in: tray.panel)
    try await Task.sleep(for: .seconds(1))
    print(
        "typed in capture 3 and clicked Done, saved notes:", model.library.folders.flatMap(\.notes).count,
        "composing:", model.tray.isComposing, "focused capture:", model.tray.focusedNumber ?? 0,
        "capture notes:", model.tray.captures.map(\.note)
    )
    try report("after-done")
    try await press("o", keyCode: 31)
    try await press("k", keyCode: 40)
    try await press("\r", keyCode: 36)
    try await Task.sleep(for: .seconds(1))
    let saved = model.library.folders.flatMap(\.notes)
    print(
        "typed and pressed Return, saved notes:", saved.map { "\($0.text) (\($0.captures.count) captures)" },
        "capture notes:", saved.flatMap(\.captures).map(\.note), "confirmation:", model.tray.savedNote != nil
    )
    try report("saved")
    try addCaptures(to: model.tray)
    try model.tray.discardAll()
    try await Task.sleep(for: .seconds(1))
    try report("discarded")
    print("screen:", NSScreen.underPointer?.visibleFrame ?? .zero)
}

func renderFlow(appearance: NSAppearance.Name) async throws {
    let model = try makeModel()
    let flow = model.flow
    let view = FlowView(model: model).frame(width: 850, height: 640)
    try await render(view, named: "flow-setup", appearance: appearance, isTitled: true, isKey: true)
    try FileManager.default.createDirectory(at: flow.directory, withIntermediateDirectories: true)
    let shot = FlowShot(id: UUID(), time: 18, caption: "Safari — Pricing", filename: "capture.png",
                        feedback: "Move the Publish button closer to the page title.")
    let url = flow.directory.appending(path: shot.filename)
    try mockScreenshot(size: CGSize(width: 1440, height: 720), accent: .systemBlue).writePNG(to: url, scale: 2)
    if CommandLine.arguments.contains("--check-ocr") {
        let text = try await CaptureContext.recognizeText(in: url)
        print("On-device screenshot text:", text)
    }
    let draft = FlowDraft(title: "Pricing page", overview: "Keep the page actions together.", shots: [shot], transcribed: true)
    try JSONEncoder().encode(draft).write(to: flow.directory.appending(path: "session.json"))
    try flow.recover()
    flow.message = nil
    try await render(view, named: "flow-review", appearance: appearance, isTitled: true, isKey: true)
    try await render(view, named: "flow-markup", appearance: appearance, isTitled: true, isKey: true) { window in
        flow.editing = shot.id
        try await Task.sleep(for: .milliseconds(700))
        guard flow.editing == shot.id else { throw CocoaError(.userCancelled) }
        try await click(at: CGPoint(x: 310, y: 50), in: window)
        mouse(.leftMouseDown, at: CGPoint(x: 724, y: 192), in: window)
        for step in 1...32 {
            try await Task.sleep(for: .milliseconds(12))
            let angle = CGFloat(step) * .pi / 16
            mouse(.leftMouseDragged, at: CGPoint(x: 774 - 50 * cos(angle), y: 192 + 19 * sin(angle)), in: window)
        }
        mouse(.leftMouseUp, at: CGPoint(x: 724, y: 192), in: window)
        try await Task.sleep(for: .milliseconds(350))
    }
}

/// Measure the library work behind an edit burst separately from its single disk commit.
func checkLargeLibrary() async throws {
    let library = try makeModel().library
    let inbox = library.folders[0]
    for index in 0..<1000 {
        let directory = inbox.url.appending(path: "item-\(index)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        let note = Note(url: directory, created: .now, text: "Feedback \(index)")
        try note.markdown.write(to: note.fileURL, atomically: false, encoding: .utf8)
    }
    try await library.refresh()
    let note = library.folders[0].notes[0]
    let clock = ContinuousClock()
    let typing = clock.measure {
        for index in 1...500 { library.edit(note.id, keyPath: \.text, value: "Edit \(index)") }
    }
    let commit = try clock.measure { try library.flush() }
    let refresh = try await clock.measure { try await library.refresh() }
    guard library.folders[0].notes.count == 1000,
          try String(contentsOf: inbox.indexURL, encoding: .utf8).contains("Edit 500") else {
        throw CocoaError(.fileReadCorruptFile)
    }
    print("1,000 notes: 500 edits \(typing), one commit \(commit), background refresh \(refresh)")
}

NSApplication.shared.setActivationPolicy(.accessory)
Task {
    do {
        if CommandLine.arguments.contains("--check-speech") {
            guard let model = ParakeetInstall.detected else { throw FlowError.missingModel }
            let audio = URL(filePath: "build/flow-sample.wav")
            let segments = try await LocalParakeet.transcribe(audio: audio, modelDirectory: model)
            guard !segments.isEmpty else { throw FlowError.emptyTranscript }
            for segment in segments { print(segment.start, segment.end, segment.text) }
            exit(EXIT_SUCCESS)
        }
        if CommandLine.arguments.contains("--stress") {
            try await checkLargeLibrary()
            exit(EXIT_SUCCESS)
        }
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        for appearance in [NSAppearance.Name.aqua, .darkAqua] {
            try await renderFlow(appearance: appearance)
            if CommandLine.arguments.contains("--flow-only") { continue }
            try await renderTray(appearance: appearance)
            try await renderLibrary(appearance: appearance)
        }
        if CommandLine.arguments.contains("--library-only") || CommandLine.arguments.contains("--flow-only") { exit(EXIT_SUCCESS) }
        try await renderOverlay()
        try await renderTrayPanel()
        try await renderOverlayPanels()
        try await checkWatcher()
        exit(EXIT_SUCCESS)
    } catch {
        print(error)
        exit(EXIT_FAILURE)
    }
}
NSApplication.shared.run()
