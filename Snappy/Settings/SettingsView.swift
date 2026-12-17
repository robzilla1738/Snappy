import Carbon.HIToolbox
import ServiceManagement
import SwiftUI

struct SettingsView: View {
    let model: AppModel

    @State private var opensAtLogin = SMAppService.mainApp.status == .enabled
    @State private var isChoosingLibrary = false
    @State private var isEditingPrompts = false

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
                LabeledContent("Copy Prompt") {
                    Button("Edit Templates…") { isEditingPrompts = true }
                        .disabled(model.isRecordingShortcut)
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 460)
        .fixedSize(horizontal: false, vertical: true)
        .fileImporter(isPresented: $isChoosingLibrary, allowedContentTypes: [.folder]) { result in
            model.attempt { model.moveLibrary(to: try result.get()) }
        }
        .sheet(isPresented: $isEditingPrompts) {
            PromptEditor(preferences: preferences)
        }
        .onDisappear(perform: model.windowDidClose)
    }
}

struct PromptEditor: View {
    @Bindable var preferences: Preferences
    @State var template: PromptTemplate = .folder

    @Environment(\.dismiss) private var dismiss
    @FocusState private var isEditing: Bool
    @State private var selection: TextSelection?
    @State private var isRestoring = false

    private var text: Binding<String> {
        template == .folder ? $preferences.folderPrompt : $preferences.notesPrompt
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Copy Prompt")
                .font(.headline)
            Picker("Template", selection: Binding { template } set: { newTemplate in
                selection = nil
                template = newTemplate
            }) {
                Text("Folder").tag(PromptTemplate.folder)
                Text("Selected Notes").tag(PromptTemplate.notes)
            }
            .labelsHidden()
            .pickerStyle(.segmented)

            TextEditor(text: text, selection: $selection)
                .font(.body)
                .scrollContentBackground(.hidden)
                .focused($isEditing)
                .frame(height: 104)
                .padding(.horizontal, 3)
                .padding(.vertical, 8)
                .background(.quaternary, in: .rect(cornerRadius: 8))
                .accessibilityLabel("Prompt template")
                .id(template)

            HStack(spacing: 8) {
                Text("Insert:")
                    .foregroundStyle(.secondary)
                Button(template == .folder ? "Folder Index" : "Note List") { insert(template.placeholder) }
                Button("README Path") { insert(PromptTemplate.readme) }
            }
            .controlSize(.small)

            Text("Preview")
                .font(.headline)
            ScrollView {
                Text(verbatim: preview)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(height: 120)

            HStack {
                Button("Restore Default") { isRestoring = true }
                    .disabled(text.wrappedValue == template.defaultText)
                    .confirmationDialog("Restore the default prompt for this template?", isPresented: $isRestoring, titleVisibility: .visible) {
                        Button("Restore Default", role: .destructive) {
                            selection = nil
                            text.wrappedValue = template.defaultText
                        }
                    }
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 460)
        .onExitCommand { dismiss() }
    }

    private func insert(_ placeholder: String) {
        var value = text.wrappedValue
        var range = value.endIndex..<value.endIndex
        if case .selection(let selected) = selection?.indices { range = selected }
        let offset = value.distance(from: value.startIndex, to: range.lowerBound) + placeholder.count
        value.replaceSubrange(range, with: placeholder)
        text.wrappedValue = value
        selection = TextSelection(insertionPoint: value.index(value.startIndex, offsetBy: offset))
        isEditing = true
    }

    private var preview: String {
        let root = URL(filePath: "/Users/alex/Snappy", directoryHint: .isDirectory)
        let folder = root.appending(path: "Website", directoryHint: .isDirectory)
        switch template {
        case .folder:
            return preferences.prompt(for: Folder(url: folder, notes: [], path: folder.lastPathComponent), root: root)
        case .notes:
            let notes = ["2026-11-10-130211", "2026-11-10-125815"].map {
                Note(url: folder.appending(path: $0), created: .now)
            }
            return preferences.prompt(for: notes, root: root)
        }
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
