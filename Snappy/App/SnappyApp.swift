import Sparkle
import SwiftUI

@main
struct SnappyApp: App {
    @State private var model: AppModel
    /// Checks the feed in Info.plist once a day and on request, and only installs updates signed with Snappy's key.
    private let updater = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)

    init() {
        let model = AppModel()
        model.start()
        _model = State(initialValue: model)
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

        Settings {
            SettingsView(model: model)
        }
    }
}

private struct MenuBarLabel: View {
    let model: AppModel

    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings
    @AppStorage("hasLaunched") private var hasLaunched = false

    var body: some View {
        Image(systemName: model.recorder.isRecording ? "record.circle.fill" : "camera.viewfinder")
            .onAppear {
                // The menu bar label is the one view alive from launch, so it hands the scene actions to the model.
                model.openLibraryWindow = { openWindow(id: "library") }
                model.openSettingsWindow = { openSettings() }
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
        Divider()
        Button(noteTitle, action: model.addNote)
            .keyboardShortcut(shortcuts[.addNote]?.menuShortcut)
            .disabled(model.tray.captures.isEmpty)
        Divider()
        Button("Open Library", action: model.showLibrary)
        Button("Settings…", action: model.showSettings)
            .keyboardShortcut(",")
        Button("Check for Updates…", action: updater.checkForUpdates)
        Divider()
        Button("Quit Snappy") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }

    private var noteTitle: String {
        switch model.tray.captures.count {
        case 0: "Add Note"
        case 1: "Add Note to 1 Capture"
        case let count: "Add Note to \(count) Captures"
        }
    }
}
