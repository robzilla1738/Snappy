import SwiftUI

/// The sidebar. Folders are plain directories in the library, so an AI agent can be pointed at one by path.
struct FolderList: View {
    let model: AppModel
    @Binding var selection: Folder.ID?

    /// The folder being renamed, or `Self.newFolder` while a new one is being named.
    @State private var editing: Folder.ID?
    @State private var name = ""
    @State private var deleting: Folder?
    @FocusState private var isNaming: Bool

    private static let newFolder = "new"
    private var library: Library { model.library }

    var body: some View {
        List(selection: $selection) {
            ForEach(library.folders) { folder in
                row(for: folder)
                    .dropDestination(for: URL.self) { urls, _ in
                        move(urls, to: folder)
                    }
            }
            if editing == Self.newFolder {
                nameField(icon: "folder")
            }
        }
        .safeAreaInset(edge: .bottom, alignment: .leading) {
            Button("New Folder", systemImage: "plus") { edit(Self.newFolder, name: "") }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .padding(12)
        }
        .confirmationDialog(
            "Move “\(deleting?.name ?? "")” to the Trash?",
            isPresented: Binding { deleting != nil } set: { if !$0 { deleting = nil } },
            presenting: deleting
        ) { folder in
            Button("Move to Trash", role: .destructive) {
                model.attempt { try library.trash(folder) }
            }
        } message: { folder in
            Text(folder.notes.count == 1 ? "Its note goes with it." : "Its \(folder.notes.count) notes go with it.")
        }
    }

    @ViewBuilder private func row(for folder: Folder) -> some View {
        let isInbox = folder.name == Library.inboxName
        if editing == folder.id {
            nameField(icon: "folder")
        } else {
            Label(folder.name, systemImage: isInbox ? "tray" : "folder")
                .badge(folder.openCount)
                .contextMenu {
                    Button("Copy Prompt") { model.copy(model.prompt(for: folder)) }
                    Button("Copy Path") { model.copy(folder.url.path) }
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([folder.url]) }
                    if !isInbox {
                        Divider()
                        Button("Rename…") { edit(folder.id, name: folder.name) }
                        Button("Move to Trash…", role: .destructive) { deleting = folder }
                    }
                }
        }
    }

    private func nameField(icon: String) -> some View {
        Label {
            TextField("Folder name", text: $name)
                .focused($isNaming)
                .onSubmit(commit)
                .onExitCommand { editing = nil }
                .onChange(of: isNaming) { if !isNaming { editing = nil } }
        } icon: {
            Image(systemName: icon)
        }
    }

    private func edit(_ id: Folder.ID, name: String) {
        self.name = name
        editing = id
        isNaming = true
    }

    private func commit() {
        defer { editing = nil }
        guard !name.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        model.attempt {
            guard let folder = library.folders.first(where: { $0.id == editing }) else {
                selection = try library.createFolder(named: name).path
                return
            }
            guard name != folder.name else { return }
            let renamed = try library.rename(folder, to: name)
            if model.preferences.folderName == folder.name { model.preferences.folderName = renamed.lastPathComponent }
            selection = renamed.path
        }
    }

    /// Notes are dragged between folders as the URLs of their directories.
    private func move(_ urls: [URL], to folder: Folder) {
        let notes = library.folders.flatMap(\.notes).filter { note in
            urls.contains { $0.path == note.id } && !folder.notes.contains(note)
        }
        model.attempt { try library.move(notes, to: folder) }
    }
}
