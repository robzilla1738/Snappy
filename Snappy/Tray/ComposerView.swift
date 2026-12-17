import SwiftUI

/// Where the note is written. It covers every capture until one is clicked, then only that capture.
struct ComposerView: View {
    let model: AppModel

    @State private var newFolderName: String?
    @State private var parent: Folder?
    @FocusState private var focus: Field?

    private enum Field {
        case note, folderName
    }

    private var tray: Tray { model.tray }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            if let focused = tray.focused {
                CaptureImage(capture: focused, maxPixelSize: 900)
                    .frame(height: 168)
                    .clipShape(.rect(cornerRadius: 8))
            }
            editor
            if let capture = tray.focused, !capture.isVideo {
                CaptureContext(capture: capture, text: Binding {
                    tray.captures.first { $0.id == capture.id }?.context ?? ""
                } set: {
                    tray.setContext($0, for: capture.id)
                })
                .id(capture.id)
            }
            footer
        }
        .padding(12)
        .frame(width: 340)
        .glassEffect(.regular, in: .rect(cornerRadius: 16))
        .onExitCommand { tray.isComposing = false }
        .onAppear { focus = .note }
        .onChange(of: tray.focusedID) { focus = .note }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Text(title)
                .font(.headline)
            Spacer()
            Button {
                tray.isComposing = false
            } label: {
                Image(systemName: "xmark")
                    .font(.caption.weight(.semibold))
                    .frame(width: 20, height: 20)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .help("Close")
        }
    }

    private var title: String {
        if let number = tray.focusedNumber { return "Capture \(number)" }
        return tray.captures.count == 1 ? "Note" : "All \(tray.captures.count) Captures"
    }

    private var placeholder: String {
        if tray.focused != nil { return "What should change here?" }
        return tray.captures.count == 1 ? "What should change?" : "What should change? Click a capture to note just that one."
    }

    private var editor: some View {
        @Bindable var tray = model.tray
        return TextEditor(text: $tray.note)
            .font(.body)
            .scrollContentBackground(.hidden)
            .focused($focus, equals: .note)
            .frame(height: 96)
            .padding(.horizontal, 3)
            .padding(.vertical, 8)
            .overlay(alignment: .topLeading) {
                if tray.note.isEmpty {
                    Text(placeholder)
                        .foregroundStyle(.tertiary)
                        .padding(8)
                        .allowsHitTesting(false)
                }
            }
            .background(.quaternary, in: .rect(cornerRadius: 8))
            .onKeyPress(.return, phases: .down) { press in
                guard !press.modifiers.contains(.shift) else { return .ignored }
                if tray.focused == nil { model.saveNote() } else { tray.focusedID = nil }
                return .handled
            }
    }

    private var footer: some View {
        HStack(spacing: 8) {
            if newFolderName != nil {
                TextField("Folder name", text: Binding { newFolderName ?? "" } set: { newFolderName = $0 })
                    .textFieldStyle(.roundedBorder)
                    .focused($focus, equals: .folderName)
                    .onSubmit(createFolder)
                    .onExitCommand { newFolderName = nil }
            } else {
                folderMenu
                Spacer()
            }
            if tray.focused == nil {
                Button(action: model.saveNote) {
                    Text("Save  ↩")
                }
                .buttonStyle(.glassProminent)
                .disabled(model.isSaving || model.library.folders.isEmpty)
                .help("Save all captures and their notes. Shift-Return adds a line.")
            } else {
                // Finishing one capture's note saves nothing. Only Save, on the note for all captures, does.
                Button {
                    tray.focusedID = nil
                } label: {
                    Text("Done  ↩")
                }
                .buttonStyle(.glass)
                .help("Keep this note and go back to all captures. Shift-Return adds a line.")
            }
        }
    }

    private var folderMenu: some View {
        @Bindable var preferences = model.preferences
        return Menu {
            Picker("Folder", selection: $preferences.folderName) {
                ForEach(model.library.folders) { folder in
                    Text(folder.path).tag(folder.path)
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
            Divider()
            Button("New Folder…") {
                parent = nil
                newFolderName = ""
                focus = .folderName
            }
            Button("New Subfolder…") {
                parent = model.library.folders.first { $0.path == preferences.folderName }
                newFolderName = ""
                focus = .folderName
            }
        } label: {
            Label(preferences.folderName, systemImage: "folder")
                .lineLimit(1)
                .truncationMode(.head)
        }
        .buttonStyle(.glass)
        .help("Save to \(preferences.folderName)")
    }

    private func createFolder() {
        guard let name = newFolderName, !name.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        model.attempt {
            let url = try model.library.createFolder(named: name, in: parent)
            model.preferences.folderName = model.library.folders.first { $0.id == url.path }?.path ?? Library.inboxName
            newFolderName = nil
            focus = .note
        }
    }
}
