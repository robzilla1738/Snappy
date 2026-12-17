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

    var body: some View {
        let branch = folder.map { library.folders.filter($0.contains) } ?? []
        let notes = branch.notes(done: showsDone, matching: search)
        let selected = selection.isEmpty ? [] : notes.filter { selection.contains($0.id) }
        return NavigationSplitView {
            FolderList(model: model, selection: Binding { folder?.id } set: { folderID = $0 })
                .navigationSplitViewColumnWidth(min: 180, ideal: 224, max: 320)
        } content: {
            noteList(notes, selected: selected)
                .navigationSplitViewColumnWidth(min: 280, ideal: 320, max: 420)
        } detail: {
            detail(selected)
        }
        .navigationTitle(folder?.name ?? "Snappy")
        .navigationSubtitle("\(branch.reduce(0) { $0 + $1.openCount }) open")
        .searchable(text: $search, prompt: "Search notes and code")
        .quickLookPreview($preview, in: notes.flatMap(\.captures).map(\.url))
        .onDisappear(perform: model.flushEdits)
        .onDisappear(perform: model.windowDidClose)
    }

    /// Selection works as it does in Finder: click, Command-click, Shift-click, Command-A.
    /// Dragging notes carries all their captures, and once they drop puts their feedback on the clipboard.
    private func noteList(_ notes: [Note], selected: [Note]) -> some View {
        List(notes, selection: $selection) { note in
            NoteRow(note: note, parent: folder) { model.setDone(!note.isDone, for: [note]) }
                .listRowSeparator(.hidden)
                .draggable(containerItemID: note.id)
        }
        .dragContainer(for: URL.self, itemID: \.path) { (ids: [Note.ID]) in
            let dragged = Set(ids)
            return notes.filter { dragged.contains($0.id) }.flatMap(\.captures).map(\.url)
        }
        .dragContainerSelection(Array(selection))
        .onDragSessionUpdated { session in
            guard session.didDrop else { return }
            let ids = Set(session.draggedItemIDs(for: Note.ID.self))
            let dropped = notes.filter { ids.contains($0.id) }.map(library.current)
            model.copyFeedback(dropped.map { ($0.text, $0.captures) })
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
            if let error = model.libraryError {
                ContentUnavailableView {
                    Label("Library Unavailable", systemImage: "folder.badge.questionmark")
                } description: {
                    Text(error)
                } actions: {
                    Button("Choose Library…", action: model.showSettings)
                }
            } else if library.folders.isEmpty {
                ProgressView("Opening library…")
            } else if notes.isEmpty {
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
                    if !selected.isEmpty {
                        hasCopiedPrompt = model.copyPrompt(for: selected)
                    } else if !search.isEmpty || showsDone {
                        hasCopiedPrompt = model.copyPrompt(for: notes)
                    } else {
                        hasCopiedPrompt = model.copyPrompt(for: folder)
                    }
                } label: {
                    Label(hasCopiedPrompt ? "Copied" : "Copy Prompt", systemImage: hasCopiedPrompt ? "checkmark" : "text.quote")
                        .labelStyle(.titleAndIcon)
                }
                .buttonStyle(.glassProminent)
                .disabled(notes.isEmpty)
                .help(selected.isEmpty ? "Copy a prompt for all listed notes" : "Copy a prompt for the selected notes")
                .task(id: hasCopiedPrompt) {
                    guard hasCopiedPrompt, (try? await Task.sleep(for: .seconds(1.5))) != nil else { return }
                    hasCopiedPrompt = false
                }
            }
        }
    }

    private func detail(_ selected: [Note]) -> some View {
        Group {
            switch selected.count {
            case 0: ContentUnavailableView("No Note Selected", systemImage: "text.below.photo")
            case 1: NoteDetail(model: model, note: selected[0], preview: $preview).id(selected[0].id)
            default: selectionSummary(selected)
            }
        }
        .toolbar {
            if !selected.isEmpty {
                ToolbarItem {
                    doneButton(selected).labelStyle(.titleAndIcon)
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
    private func doneButton(_ selected: [Note]) -> some View {
        Button(showsDone ? "Mark as Open" : "Mark as Done", systemImage: showsDone ? "circle" : "checkmark.circle") {
            model.setDone(!showsDone, for: selected)
        }
    }

    private func selectionSummary(_ selected: [Note]) -> some View {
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
                        doneButton(selected).buttonStyle(.glassProminent)
                        MoveToFolderMenu(model: model, notes: selected)
                    }
                    HStack(spacing: 8) {
                        Button("Copy Prompt", systemImage: "text.quote") { model.copyPrompt(for: selected) }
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

extension Array where Element == Folder {
    func notes(done: Bool, matching query: String) -> [Note] {
        func matches(_ text: String) -> Bool { text.localizedCaseInsensitiveContains(query) }
        var results = flatMap { folder in
            folder.notes.filter { note in
                guard note.isDone == done else { return false }
                return query.isEmpty || matches(note.text) || note.captures.contains {
                    matches($0.note) || matches($0.caption) || matches($0.context)
                }
            }
        }
        if count > 1 { results.sort { $0.created > $1.created } }
        return results
    }
}

private struct NoteRow: View {
    let note: Note
    let parent: Folder?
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
                let summary = note.summary
                Text(summary ?? "No note")
                    .foregroundStyle(summary == nil ? .secondary : .primary)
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
                HStack(spacing: 6) {
                    Text(note.created.formatted(date: .abbreviated, time: .shortened))
                    if let parent, note.url.deletingLastPathComponent().path != parent.id {
                        Label(String(note.url.deletingLastPathComponent().path.dropFirst(parent.id.count + 1)), systemImage: "folder")
                            .lineLimit(1)
                    }
                    if note.captures.contains(where: { !$0.context.isEmpty }) {
                        Image(systemName: "chevron.left.forwardslash.chevron.right")
                            .help("Includes code or context")
                    }
                }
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
            model.copyPrompt(for: notes)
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

extension DragSession {
    /// Whether the dragged items landed somewhere, rather than the drag being cancelled or refused.
    var didDrop: Bool {
        guard case .ended(let operation) = phase else { return false }
        return operation != .cancel && operation != .forbidden
    }
}

struct MoveToFolderMenu: View {
    let model: AppModel
    let notes: [Note]

    var body: some View {
        Menu("Move to Folder", systemImage: "folder") {
            ForEach(model.library.folders.filter { folder in notes.contains { $0.url.deletingLastPathComponent().path != folder.id } }) { folder in
                Button(folder.path) { model.attempt { try model.library.move(notes, to: folder) } }
            }
        }
    }
}
