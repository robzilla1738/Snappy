import AppKit
import Observation

/// Owns the app's state and carries out its commands.
@Observable final class AppModel {
    let preferences: Preferences
    let library: Library
    let tray: Tray
    let recorder = ScreenRecorder()
    let flow: FlowSession

    private(set) var isSaving = false
    private(set) var libraryError: String?
    /// Shortcuts the system refused because another app already holds them.
    private(set) var unavailableShortcuts: Set<ShortcutAction> = []
    /// Global shortcuts are off while one is being recorded, so the new combination reaches the recorder.
    var isRecordingShortcut = false {
        didSet { registerShortcuts() }
    }

    /// Scene actions handed over by SwiftUI, which only exposes them to views.
    @ObservationIgnored var openLibraryWindow: () -> Void = {}
    @ObservationIgnored var openSettingsWindow: () -> Void = {}
    @ObservationIgnored var openFlowWindow: () -> Void = {}

    @ObservationIgnored private let hotKeys = HotKeys()
    @ObservationIgnored private var trayPanel: TrayPanel?
    @ObservationIgnored private var overlay: SelectionOverlay?
    @ObservationIgnored private var recordingOutline: NSWindow?
    @ObservationIgnored private var recordingCaption = ""
    @ObservationIgnored private var libraryWatcher: DirectoryWatcher?
    @ObservationIgnored private var refreshTask: Task<Void, Never>?
    @ObservationIgnored private var isSelecting = false
    @ObservationIgnored private var screenshotWrite: Task<Void, Never>?

    var isTrayVisible: Bool {
        if flow.isCapturing { return flow.editing == nil }
        return !tray.captures.isEmpty || tray.savedNote != nil || recorder.isRecording
    }

    var canRestartForUpdate: Bool {
        !isSaving && !isSelecting && overlay == nil && !recorder.isRecording
            && flow.phase == .idle && tray.captures.isEmpty
    }

    init(preferences: Preferences = Preferences(), tray: Tray = Tray(), flow: FlowSession = FlowSession()) {
        self.preferences = preferences
        self.tray = tray
        self.flow = flow
        library = Library(root: preferences.libraryRoot)
        library.onError = { [weak self] error in self?.present(error) }
    }

    func start() {
        do {
            try library.prepare(preferences.libraryRoot)
            watchLibrary()
            refreshLibrary(reportErrors: true)
        } catch {
            libraryError = error.localizedDescription
            present(error)
        }
        attempt { try flow.recover() }
        flow.onInterruption = { [weak self] in self?.showFlow() }
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.flow.stop()
                self?.flow.persist()
                self?.flushEdits()
            }
        }
        trayPanel = TrayPanel(model: self)
        registerShortcuts()
        recorder.onInterruption = { [unowned self] error in
            recordingOutline?.orderOut(nil)
            present(error)
        }
    }

    // MARK: Capturing

    func captureArea() {
        guard flow.editing == nil else { return }
        select(for: .screenshot) { [unowned self] selection in
            addScreenshot(selection.snapshot, cropping: selection.rect, caption: selection.source)
        }
    }

    func captureScreen() {
        guard !isSelecting, overlay == nil, flow.editing == nil, hasScreenAccess() else { return }
        isSelecting = true
        Task {
            defer { isSelecting = false }
            do {
                guard let screen = NSScreen.underPointer,
                      let snapshot = try await ScreenCapturer.snapshots(on: screen).first else { return }
                let frontWindow = ScreenCapturer.windows(on: snapshot.screen).first?.title ?? ""
                addScreenshot(snapshot, cropping: CGRect(origin: .zero, size: snapshot.screen.frame.size), caption: frontWindow)
            } catch {
                present(error)
            }
        }
    }

    func toggleRecording() {
        guard !flow.isCapturing else { return }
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
        guard !isSelecting, overlay == nil, hasScreenAccess() else { return }
        isSelecting = true
        Task {
            defer { isSelecting = false }
            do {
                overlay = SelectionOverlay(snapshots: try await ScreenCapturer.snapshots(), purpose: purpose, onSelect: onSelect) {
                    self.overlay = nil
                }
            } catch {
                present(error)
            }
        }
    }

    private func addScreenshot(_ snapshot: ScreenSnapshot, cropping rect: CGRect, caption: String) {
        guard let image = snapshot.cropped(to: rect) else { return }
        let time = flow.isCapturing ? flow.elapsed : nil
        // Shift-captures must reach the tray in selection order, without encoding PNGs on the UI thread.
        screenshotWrite = Task { [previous = screenshotWrite, scale = snapshot.scale] in
            await previous?.value
            do {
                let url = try time == nil ? tray.newCaptureURL(extension: "png") : flow.directory.appending(path: "\(UUID()).png")
                try await Task.detached { try image.writePNG(to: url, scale: scale) }.value
                if let time {
                    flow.add(url: url, time: time, caption: caption)
                    if flow.autoMarkup && flow.isCapturing && overlay == nil { markUpLatest() }
                } else {
                    tray.add(url, caption: caption)
                }
            } catch {
                present(error)
            }
        }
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

    // MARK: Flow

    func showFlow() {
        showWindow(openFlowWindow)
    }

    func startFlow(using source: SpeechSource) async throws {
        guard !recorder.isRecording, overlay == nil, !isSelecting, hasScreenAccess() else { return }
        tray.isComposing = false
        try await flow.start(using: source)
    }

    func markUpLatest() {
        guard flow.isCapturing, let shot = flow.draft.shots.last else { return }
        flow.editing = shot.id
        showFlow()
    }

    func finishFlow() {
        guard flow.isCapturing, flow.editing == nil, overlay == nil, !isSelecting else { return }
        flow.stop()
        showFlow()
        Task {
            await screenshotWrite?.value
            flow.transcribe()
        }
    }

    // MARK: Notes

    func addNote() {
        Task {
            await screenshotWrite?.value
            if flow.isCapturing { return markUpLatest() }
            guard !tray.captures.isEmpty else { return NSSound.beep() }
            tray.compose()
        }
    }

    func saveNote() {
        guard !isSaving, !tray.captures.isEmpty, !library.folders.isEmpty else { return }
        isSaving = true
        Task {
            defer { isSaving = false }
            do {
                await screenshotWrite?.value
                let captures = tray.captures
                let note = try await library.save(text: tray.text, captures: captures, inFolderNamed: preferences.folderName)
                tray.finish(saving: note, captures: captures)
            } catch {
                present(error)
            }
        }
    }

    func setDone(_ isDone: Bool, for notes: [Note]) {
        attempt { try library.setDone(isDone, for: notes) }
    }

    func flushEdits() {
        attempt { try library.flush() }
    }

    @discardableResult func copyPrompt(for folder: Folder) -> Bool {
        copyPrompt(preferences.prompt(for: folder, root: library.root))
    }

    @discardableResult func copyPrompt(for notes: [Note]) -> Bool {
        copyPrompt(preferences.prompt(for: notes, root: library.root))
    }

    private func copyPrompt(_ prompt: String) -> Bool {
        do {
            try library.flush()
            copy(prompt)
            return true
        } catch {
            present(error)
            return false
        }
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

    /// Copies the feedback for captures just dropped into a chat, to paste beside them. Leaves the clipboard alone when there is none.
    func copyFeedback(_ groups: [(text: String, captures: [Capture])]) {
        let text = Note.chatText(groups)
        if !text.isEmpty { copy(text) }
    }

    func moveLibrary(to root: URL) {
        attempt {
            try library.open(root)
            libraryError = nil
            preferences.libraryRoot = root
            validateDestination()
            watchLibrary()
        }
    }

    func validateDestination() {
        if !library.folders.contains(where: { $0.path == preferences.folderName }) {
            preferences.folderName = Library.inboxName
        }
    }

    /// Keeps the library and its indexes current while AI agents and other apps change notes on disk.
    private func watchLibrary() {
        refreshTask?.cancel()
        libraryWatcher?.stop()
        libraryWatcher = DirectoryWatcher(url: library.root, ignoringOwnChanges: true) { [weak self] in
            self?.refreshLibrary()
        }
    }

    private func refreshLibrary(reportErrors: Bool = false) {
        refreshTask?.cancel()
        refreshTask = Task {
            do {
                try await library.refresh()
                guard !Task.isCancelled else { return }
                libraryError = nil
                validateDestination()
            } catch {
                // A watcher can see a half-written file. Report persistent failures on explicit open.
                guard !Task.isCancelled else { return }
                if library.folders.isEmpty { libraryError = error.localizedDescription }
                if reportErrors { present(error) }
            }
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
        case .flow: flow.isCapturing ? finishFlow() : showFlow()
        }
    }

    // MARK: Windows

    func showLibrary() {
        if libraryWatcher != nil { refreshLibrary(reportErrors: true) }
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
