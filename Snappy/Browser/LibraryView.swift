import QuickLook
import SwiftUI

/// The library window: folders, the notes in one folder, and whatever is selected among them.
struct LibraryView: View {
    let model: AppModel

    @State var folderID: Folder.ID?
    @State var selection: Set<Note.ID> = []
    @State private var showsDone = false
    @State private var search = ""
    /// The capture open in Quick Look.
    @State private var preview: URL?
    @State private var hasCopiedPrompt = false

    private var library: Library { model.library }
    private var folder: Folder? { library.folders.first { $0.id == folderID } ?? library.folders.first }
    private var selected: [Note] { notes.filter { selection.contains($0.id) } }

    private var notes: [Note] {
        (folder?.notes ?? []).filter { note in
            guard note.isDone == showsDone else { return false }
            let texts = [note.text] + note.captures.flatMap { [$0.note, $0.caption] }
            return search.isEmpty || texts.contains { $0.localizedCaseInsensitiveContains(search) }
        }
    }

    var body: some View {
        NavigationSplitView {
            FolderList(model: model, selection: Binding { folder?.id } set: { folderID = $0 })
                .navigationSplitViewColumnWidth(min: 180, ideal: 200, max: 280)
        } content: {
            noteList
                .navigationSplitViewColumnWidth(min: 280, ideal: 320, max: 420)
        } detail: {
            detail
        }
        .navigationTitle(folder?.name ?? "Snappy")
        .navigationSubtitle(folder.map { "\($0.openCount) open" } ?? "")
        .searchable(text: $search, prompt: "Search notes")
        .quickLookPreview($preview, in: notes.flatMap(\.captures).map(\.url))
        .onDisappear(perform: model.windowDidClose)
    }

    /// Selection works as it does in Finder: click, Command-click, Shift-click, Command-A.
    private var noteList: some View {
        List(notes, selection: $selection) { note in
            NoteRow(note: note) { model.setDone(!note.isDone, for: [note]) }
                .listRowSeparator(.hidden)
                .draggable(note.url)
        }
        .contextMenu(forSelectionType: Note.ID.self) { ids in
            if !ids.isEmpty {
                NoteActions(model: model, notes: notes.filter { ids.contains($0.id) })
            }
        } primaryAction: { ids in
            preview = notes.first { ids.contains($0.id) }?.captures.first?.url
        }
        .onKeyPress(.space) {
            preview = selected.first?.captures.first?.url
            return .handled
        }
        .onDeleteCommand { model.attempt { try library.trash(selected) } }
        .overlay {
            if notes.isEmpty {
                if search.isEmpty {
                    ContentUnavailableView {
                        Label(showsDone ? "Nothing Done Yet" : "No Open Notes", systemImage: showsDone ? "checkmark.circle" : "camera.viewfinder")
                    } description: {
                        if !showsDone, let shortcut = model.preferences.shortcuts[.captureArea] {
                            Text("Press \(shortcut.description) to capture.")
                        }
                    }
                } else {
                    ContentUnavailableView.search(text: search)
                }
            }
        }
        .toolbar {
            ToolbarItem {
                Picker("Show", selection: $showsDone) {
                    Text("Open").tag(false)
                    Text("Done").tag(true)
                }
                .pickerStyle(.segmented)
            }
            ToolbarItem {
                Button {
                    guard let folder else { return }
                    model.copy(model.prompt(for: folder))
                    hasCopiedPrompt = true
                } label: {
                    Label(hasCopiedPrompt ? "Copied" : "Copy Prompt", systemImage: hasCopiedPrompt ? "checkmark" : "text.quote")
                        .labelStyle(.titleAndIcon)
                }
                .buttonStyle(.glassProminent)
                .help("Copy a prompt that tells an AI agent to work through this folder")
                .task(id: hasCopiedPrompt) {
                    guard hasCopiedPrompt, (try? await Task.sleep(for: .seconds(1.5))) != nil else { return }
                    hasCopiedPrompt = false
                }
            }
        }
    }

    private var detail: some View {
        Group {
            switch selected.count {
            case 0: ContentUnavailableView("No Note Selected", systemImage: "text.below.photo")
            case 1: NoteDetail(model: model, note: selected[0], preview: $preview).id(selected[0].id)
            default: selectionSummary
            }
        }
        .toolbar {
            if !selected.isEmpty {
                ToolbarItem {
                    doneButton.labelStyle(.titleAndIcon)
                }
                ToolbarItem {
                    Menu("More", systemImage: "ellipsis") {
                        NoteActions(model: model, notes: selected)
                    }
                    .menuIndicator(.hidden)
                    .help("More actions")
                }
            }
        }
    }

    /// The list only ever shows notes of one status, so everything selected shares it.
    private var doneButton: some View {
        Button(showsDone ? "Mark as Open" : "Mark as Done", systemImage: showsDone ? "circle" : "checkmark.circle") {
            model.setDone(!showsDone, for: selected)
        }
    }

    private var selectionSummary: some View {
        let captureCount = selected.reduce(0) { $0 + $1.captures.count }
        return ContentUnavailableView {
            Label("\(selected.count) Notes Selected", systemImage: "square.stack")
        } description: {
            Text(captureCount == 1 ? "1 capture" : "\(captureCount) captures")
        } actions: {
            // Two short rows fit the detail column at the window's narrowest.
            GlassEffectContainer {
                VStack(spacing: 8) {
                    HStack(spacing: 8) {
                        doneButton.buttonStyle(.glassProminent)
                        MoveToFolderMenu(model: model, notes: selected)
                    }
                    HStack(spacing: 8) {
                        Button("Copy Prompt", systemImage: "text.quote") { model.copy(model.prompt(for: selected)) }
                        Button("Move to Trash", systemImage: "trash", role: .destructive) {
                            model.attempt { try library.trash(selected) }
                        }
                    }
                }
                .buttonStyle(.glass)
                .fixedSize()
            }
        }
    }
}

private struct NoteRow: View {
    let note: Note
    let onToggleDone: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Button(action: onToggleDone) {
                Image(systemName: note.isDone ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(note.isDone ? .secondary : .tertiary)
            }
            .buttonStyle(.plain)
            .help(note.isDone ? "Mark as open" : "Mark as done")
            VStack(alignment: .leading, spacing: 6) {
                Text(note.summary ?? "No note")
                    .foregroundStyle(note.summary == nil ? .secondary : .primary)
                    .lineLimit(2)
                HStack(spacing: 4) {
                    ForEach(note.captures.prefix(3)) { capture in
                        CaptureImage(capture: capture, maxPixelSize: 200)
                            .frame(width: 60, height: 40)
                            .clipShape(.rect(cornerRadius: 5))
                    }
                    if note.captures.count > 3 {
                        Text("+\(note.captures.count - 3)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .padding(.leading, 2)
                    }
                }
                Text(note.created.formatted(date: .abbreviated, time: .shortened))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
    }
}

/// Commands for one note or many, shared by the context menu and the toolbar.
struct NoteActions: View {
    let model: AppModel
    let notes: [Note]

    private var areDone: Bool { notes.allSatisfy(\.isDone) }

    var body: some View {
        Button(areDone ? "Mark as Open" : "Mark as Done", systemImage: areDone ? "circle" : "checkmark.circle") {
            model.setDone(!areDone, for: notes)
        }
        MoveToFolderMenu(model: model, notes: notes)
        Divider()
        Button("Copy Prompt", systemImage: "text.quote") {
            model.copy(model.prompt(for: notes))
        }
        Button(notes.count == 1 ? "Copy Path" : "Copy Paths", systemImage: "doc.on.doc") {
            model.copy(notes.map(\.url.path).joined(separator: "\n"))
        }
        Button("Show in Finder", systemImage: "arrow.up.forward.app") {
            NSWorkspace.shared.activateFileViewerSelecting(notes.map(\.url))
        }
        Divider()
        Button("Move to Trash", systemImage: "trash", role: .destructive) {
            model.attempt { try model.library.trash(notes) }
        }
    }
}

struct MoveToFolderMenu: View {
    let model: AppModel
    let notes: [Note]

    var body: some View {
        Menu("Move to Folder", systemImage: "folder") {
            ForEach(model.library.folders.filter { folder in !folder.notes.contains(where: notes.contains) }) { folder in
                Button(folder.name) { model.attempt { try model.library.move(notes, to: folder) } }
            }
        }
    }
}
