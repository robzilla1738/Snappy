import AppKit
import Observation

/// Owns the app's state and carries out its commands.
@Observable final class AppModel {
    let preferences: Preferences
    let library: Library
    let tray: Tray
    let recorder = ScreenRecorder()

    private(set) var isSaving = false
    /// Shortcuts the system refused because another app already holds them.
    private(set) var unavailableShortcuts: Set<ShortcutAction> = []
    /// Global shortcuts are off while one is being recorded, so the new combination reaches the recorder.
    var isRecordingShortcut = false {
        didSet { registerShortcuts() }
    }

    /// Scene actions handed over by SwiftUI, which only exposes them to views.
    @ObservationIgnored var openLibraryWindow: () -> Void = {}
    @ObservationIgnored var openSettingsWindow: () -> Void = {}

    @ObservationIgnored private let hotKeys = HotKeys()
    @ObservationIgnored private var trayPanel: TrayPanel?
    @ObservationIgnored private var overlay: SelectionOverlay?
    @ObservationIgnored private var recordingOutline: NSWindow?
    @ObservationIgnored private var recordingCaption = ""
    @ObservationIgnored private var libraryWatcher: DirectoryWatcher?

    var isTrayVisible: Bool {
        !tray.captures.isEmpty || tray.savedNote != nil || recorder.isRecording
    }

    init(preferences: Preferences = Preferences(), tray: Tray = Tray()) {
        self.preferences = preferences
        self.tray = tray
        library = Library(root: preferences.libraryRoot)
    }

    func start() {
        attempt { try library.open(preferences.libraryRoot) }
        watchLibrary()
        trayPanel = TrayPanel(model: self)
        registerShortcuts()
        recorder.onInterruption = { [unowned self] error in
            recordingOutline?.orderOut(nil)
            present(error)
        }
    }

    // MARK: Capturing

    func captureArea() {
        select(for: .screenshot) { [unowned self] selection in
            attempt { try addScreenshot(selection.snapshot, cropping: selection.rect, caption: selection.source) }
        }
    }

    func captureScreen() {
        guard overlay == nil, hasScreenAccess() else { return }
        Task {
            do {
                let snapshots = try await ScreenCapturer.snapshots()
                guard let snapshot = snapshots.first(where: { $0.screen == NSScreen.underPointer }) else { return }
                let frontWindow = ScreenCapturer.windows(on: snapshot.screen).first?.title ?? ""
                try addScreenshot(snapshot, cropping: CGRect(origin: .zero, size: snapshot.screen.frame.size), caption: frontWindow)
            } catch {
                present(error)
            }
        }
    }

    func toggleRecording() {
        guard recorder.isRecording else {
            select(for: .recording) { [unowned self] selection in
                Task {
                    do {
                        try await recorder.start(selection, to: tray.newCaptureURL(extension: "mp4"))
                        recordingCaption = selection.source
                        showRecordingOutline(around: selection)
                    } catch {
                        present(error)
                    }
                }
            }
            return
        }
        recordingOutline?.orderOut(nil)
        Task {
            do {
                tray.add(try await recorder.stop(), caption: recordingCaption)
            } catch {
                present(error)
            }
        }
    }

    private func select(for purpose: SelectionOverlay.Purpose, onSelect: @escaping (ScreenSelection) -> Void) {
        guard overlay == nil, hasScreenAccess() else { return }
        Task {
            do {
                overlay = SelectionOverlay(snapshots: try await ScreenCapturer.snapshots(), purpose: purpose, onSelect: onSelect) {
                    self.overlay = nil
                }
            } catch {
                present(error)
            }
        }
    }

    private func addScreenshot(_ snapshot: ScreenSnapshot, cropping rect: CGRect, caption: String) throws {
        guard let image = snapshot.cropped(to: rect) else { return }
        let url = try tray.newCaptureURL(extension: "png")
        try image.writePNG(to: url, scale: snapshot.scale)
        tray.add(url, caption: caption)
    }

    private func showRecordingOutline(around selection: ScreenSelection) {
        let screen = selection.snapshot.screen.frame
        // The selection is measured from the display's top-left corner. AppKit measures from the bottom-left.
        let frame = CGRect(
            x: screen.minX + selection.rect.minX,
            y: screen.maxY - selection.rect.maxY,
            width: selection.rect.width,
            height: selection.rect.height
        ).insetBy(dx: -2, dy: -2)

        let outline = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        outline.level = .floating
        outline.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        outline.backgroundColor = .clear
        outline.isOpaque = false
        outline.hasShadow = false
        outline.ignoresMouseEvents = true
        outline.hidesOnDeactivate = false
        outline.contentView?.wantsLayer = true
        outline.contentView?.layer?.borderWidth = 2
        outline.contentView?.layer?.borderColor = NSColor.systemRed.cgColor
        outline.orderFrontRegardless()
        recordingOutline = outline
    }

    private func hasScreenAccess() -> Bool {
        if CGPreflightScreenCaptureAccess() { return true }

        let alert = NSAlert()
        alert.messageText = "Snappy needs screen recording access"
        alert.informativeText = "Turn on Snappy under Privacy & Security → Screen & System Audio Recording, then quit and reopen Snappy."
        alert.addButton(withTitle: "Open System Settings")
        alert.addButton(withTitle: "Not Now")
        NSApp.activate()
        guard alert.runModal() == .alertFirstButtonReturn else { return false }
        // The request lists Snappy in System Settings, where it can be switched on.
        CGRequestScreenCaptureAccess()
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!)
        return false
    }

    // MARK: Notes

    func addNote() {
        guard !tray.captures.isEmpty else { return NSSound.beep() }
        tray.compose()
    }

    func saveNote() {
        guard !isSaving, !tray.captures.isEmpty else { return }
        isSaving = true
        Task {
            defer { isSaving = false }
            do {
                tray.finish(saving: try await library.save(text: tray.text, captures: tray.captures, inFolderNamed: preferences.folderName))
            } catch {
                present(error)
            }
        }
    }

    func setDone(_ isDone: Bool, for notes: [Note]) {
        attempt {
            for var note in notes {
                note.isDone = isDone
                try library.update(note)
            }
        }
    }

    /// The instruction to paste into an AI agent so it works through a folder.
    func prompt(for folder: Folder) -> String {
        """
        Read `\(folder.indexURL.path)` and make a plan for implementing every open item in it. \
        View each capture it references before planning.
        """
    }

    /// The instruction to paste into an AI agent so it works through the chosen notes only.
    func prompt(for notes: [Note]) -> String {
        """
        Make a plan for implementing the UI feedback in these folders. In each one, read `note.md` and view \
        every capture it references before planning. `\(library.root.path)/README.md` explains the format.

        \(notes.map { "- `\($0.url.path)`" }.joined(separator: "\n"))
        """
    }

    func copy(_ string: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(string, forType: .string)
    }

    func copy(_ capture: Capture) {
        NSPasteboard.general.clearContents()
        if !capture.isVideo, let image = NSImage(contentsOf: capture.url) {
            NSPasteboard.general.writeObjects([image])
        } else {
            NSPasteboard.general.writeObjects([capture.url as NSURL])
        }
    }

    func moveLibrary(to root: URL) {
        attempt {
            try library.open(root)
            preferences.libraryRoot = root
            watchLibrary()
        }
    }

    /// Keeps the library and its indexes current while AI agents and other apps change notes on disk.
    private func watchLibrary() {
        libraryWatcher?.stop()
        libraryWatcher = DirectoryWatcher(url: library.root) { [unowned self] in
            // A failure here is usually a change caught half-written, and the write that completes it is reported too.
            // Opening the library reloads again and shows any error that lasts.
            try? library.reload()
        }
    }

    // MARK: Shortcuts

    func setShortcut(_ shortcut: Shortcut?, for action: ShortcutAction) {
        preferences.assign(shortcut, to: action)
        registerShortcuts()
    }

    private func registerShortcuts() {
        let active = isRecordingShortcut ? [] : preferences.shortcuts.map { (action: $0.key, shortcut: $0.value) }
        let refused = hotKeys.register(active.map { binding in
            (binding.shortcut, { [unowned self] in perform(binding.action) })
        })
        if !isRecordingShortcut { unavailableShortcuts = Set(refused.map { active[$0].action }) }
    }

    private func perform(_ action: ShortcutAction) {
        switch action {
        case .captureArea: captureArea()
        case .captureScreen: captureScreen()
        case .record: toggleRecording()
        case .addNote: addNote()
        }
    }

    // MARK: Windows

    func showLibrary() {
        attempt { try library.reload() }
        showWindow(openLibraryWindow)
    }

    func showSettings() {
        showWindow(openSettingsWindow)
    }

    /// Snappy lives in the menu bar, and joins the Dock and app switcher only while it has a window open.
    private func showWindow(_ open: () -> Void) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
        open()
    }

    func windowDidClose() {
        Task {
            let hasWindow = NSApp.windows.contains { $0.isVisible && $0.styleMask.contains(.titled) }
            if !hasWindow { NSApp.setActivationPolicy(.accessory) }
        }
    }

    // MARK: Errors

    func attempt(_ work: () throws -> Void) {
        do { try work() } catch { present(error) }
    }

    func present(_ error: Error) {
        NSApp.activate()
        NSAlert(error: error).runModal()
    }
}
