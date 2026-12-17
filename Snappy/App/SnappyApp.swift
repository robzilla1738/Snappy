import Sparkle
import SwiftUI

@main
struct SnappyApp: App {
    @State private var model: AppModel
    private let updater: SPUStandardUpdaterController
    private let updateGuard: UpdateGuard

    init() {
        let model = AppModel()
        model.start()
        _model = State(initialValue: model)
        updateGuard = UpdateGuard(model: model)
        updater = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: updateGuard, userDriverDelegate: nil)
    }

    var body: some Scene {
        MenuBarExtra {
            MenuContent(model: model, updater: updater.updater)
        } label: {
            MenuBarLabel(model: model)
        }

        Window("Snappy", id: "library") {
            LibraryView(model: model)
                .frame(minWidth: 860, minHeight: 520)
        }
        .defaultSize(width: 1120, height: 720)
        .defaultLaunchBehavior(.suppressed)
        .restorationBehavior(.disabled)

        Window("Flow", id: "flow") {
            FlowView(model: model)
        }
        .defaultSize(width: 850, height: 640)
        .defaultLaunchBehavior(.suppressed)
        .restorationBehavior(.disabled)

        Settings {
            SettingsView(model: model)
        }
    }
}

@MainActor private final class UpdateGuard: NSObject, SPUUpdaterDelegate {
    let model: AppModel

    init(model: AppModel) {
        self.model = model
    }

    func updaterShouldRelaunchApplication(_ updater: SPUUpdater) -> Bool {
        guard model.canRestartForUpdate else { return false }
        do {
            try model.library.flush()
            return true
        } catch {
            model.present(error)
            return false
        }
    }
}

private struct MenuBarLabel: View {
    let model: AppModel

    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings
    @AppStorage("hasLaunched") private var hasLaunched = false

    var body: some View {
        Image(systemName: model.flow.isCapturing ? "mic.fill" : model.recorder.isRecording ? "record.circle.fill" : "camera.viewfinder")
            .onAppear {
                // The menu bar label is the one view alive from launch, so it hands the scene actions to the model.
                model.openLibraryWindow = { openWindow(id: "library") }
                model.openSettingsWindow = { openSettings() }
                model.openFlowWindow = { openWindow(id: "flow") }
                // A menu bar app shows nothing on its first launch unless it opens a window.
                if !hasLaunched {
                    hasLaunched = true
                    model.showLibrary()
                }
            }
    }
}

private struct MenuContent: View {
    let model: AppModel
    let updater: SPUUpdater

    private var shortcuts: [ShortcutAction: Shortcut] { model.preferences.shortcuts }

    var body: some View {
        Button("Capture Area", action: model.captureArea)
            .keyboardShortcut(shortcuts[.captureArea]?.menuShortcut)
        Button("Capture Screen", action: model.captureScreen)
            .keyboardShortcut(shortcuts[.captureScreen]?.menuShortcut)
        Button(model.recorder.isRecording ? "Stop Recording" : "Record Screen", action: model.toggleRecording)
            .keyboardShortcut(shortcuts[.record]?.menuShortcut)
            .disabled(model.flow.isCapturing)
        Divider()
        Button(flowTitle) {
            if model.flow.isCapturing && model.flow.editing == nil { model.finishFlow() } else { model.showFlow() }
        }
        .keyboardShortcut(shortcuts[.flow]?.menuShortcut)
        .disabled(model.recorder.isRecording)
        Button(model.flow.isCapturing ? "Mark Up Latest Capture" : noteTitle, action: model.addNote)
            .keyboardShortcut(shortcuts[.addNote]?.menuShortcut)
            .disabled(model.flow.isCapturing ? model.flow.draft.shots.isEmpty : model.tray.captures.isEmpty)
        Divider()
        Button("Open Library", action: model.showLibrary)
        Button("Settings…", action: model.showSettings)
            .keyboardShortcut(",")
        Button("Check for Updates…", action: updater.checkForUpdates)
            .disabled(!model.canRestartForUpdate)
        Divider()
        Button("Quit Snappy") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }

    private var flowTitle: String {
        if model.flow.editing != nil { return "Show Markup" }
        if model.flow.isCapturing { return "Finish Flow…" }
        return model.flow.phase == .idle ? "Start Flow…" : "Review Flow…"
    }

    private var noteTitle: String {
        switch model.tray.captures.count {
        case 0: "Add Note"
        case 1: "Add Note to 1 Capture"
        case let count: "Add Note to \(count) Captures"
        }
    }
}
