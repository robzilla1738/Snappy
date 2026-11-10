import Carbon.HIToolbox
import ServiceManagement
import SwiftUI

struct SettingsView: View {
    let model: AppModel

    @State private var opensAtLogin = SMAppService.mainApp.status == .enabled
    @State private var isChoosingLibrary = false

    var body: some View {
        @Bindable var preferences = model.preferences
        Form {
            Section("Shortcuts") {
                ForEach(ShortcutAction.allCases) { action in
                    LabeledContent(action.title) {
                        ShortcutRecorder(model: model, action: action)
                    }
                }
            }
            Section("Library") {
                LabeledContent("Location") {
                    HStack(spacing: 8) {
                        Text((preferences.libraryRoot.path as NSString).abbreviatingWithTildeInPath)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.head)
                            .help(preferences.libraryRoot.path)
                        Button("Choose…") { isChoosingLibrary = true }
                    }
                }
            }
            Section("General") {
                Picker("Tray side", selection: $preferences.trayEdge) {
                    Text("Left").tag(TrayEdge.left)
                    Text("Right").tag(TrayEdge.right)
                }
                .pickerStyle(.segmented)
                Toggle("Open at login", isOn: Binding { opensAtLogin } set: { opens in
                    model.attempt {
                        try opens ? SMAppService.mainApp.register() : SMAppService.mainApp.unregister()
                    }
                    opensAtLogin = SMAppService.mainApp.status == .enabled
                })
            }
        }
        .formStyle(.grouped)
        .frame(width: 460)
        .fixedSize(horizontal: false, vertical: true)
        .fileImporter(isPresented: $isChoosingLibrary, allowedContentTypes: [.folder]) { result in
            model.attempt { model.moveLibrary(to: try result.get()) }
        }
        .onDisappear(perform: model.windowDidClose)
    }
}

/// A button that shows a shortcut and records a new one when clicked.
private struct ShortcutRecorder: View {
    let model: AppModel
    let action: ShortcutAction

    @State private var monitor: Any?

    private var shortcut: Shortcut? { model.preferences.shortcuts[action] }

    var body: some View {
        HStack(spacing: 6) {
            if model.unavailableShortcuts.contains(action) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.yellow)
                    .help("Another app already uses this shortcut")
            }
            Button(monitor != nil ? "Type Shortcut" : shortcut?.description ?? "Record Shortcut") {
                monitor == nil ? record() : stop()
            }
            .frame(minWidth: 120, alignment: .trailing)
            Button("Clear", systemImage: "xmark.circle.fill") {
                model.setShortcut(nil, for: action)
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .opacity(shortcut == nil ? 0 : 1)
            .disabled(shortcut == nil)
        }
        .onDisappear(perform: stop)
    }

    private func record() {
        model.isRecordingShortcut = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == kVK_Escape {
                stop()
            } else if let shortcut = Shortcut(event: event) {
                model.setShortcut(shortcut, for: action)
                stop()
            } else {
                NSSound.beep()
            }
            return nil
        }
    }

    private func stop() {
        guard let monitor else { return }
        NSEvent.removeMonitor(monitor)
        self.monitor = nil
        model.isRecordingShortcut = false
    }
}
