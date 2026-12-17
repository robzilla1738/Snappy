import SwiftUI

/// The sidebar. Folders are plain directories in the library, so an AI agent can be pointed at one by path.
struct FolderList: View {
    let model: AppModel
    @Binding var selection: Folder.ID?

    @State private var collapsed: Set<Folder.ID> = []
    @State private var renaming: Folder?
    @State private var parent: Folder?
    @State private var isNaming = false
    @State private var name = ""
    @State private var deleting: Folder?

    private var library: Library { model.library }

    private var visibleFolders: [Folder] {
        var hiddenBy: Folder?
        return library.folders.filter { folder in
            if hiddenBy?.contains(folder) == true { return false }
            hiddenBy = collapsed.contains(folder.id) ? folder : nil
            return true
        }
    }

    var body: some View {
        let counts = library.folders.reversed().reduce(into: [String: Int]()) { counts, folder in
            counts[folder.id, default: 0] += folder.openCount
            counts[folder.url.deletingLastPathComponent().path, default: 0] += counts[folder.id, default: 0]
        }
        return List(selection: $selection) {
            ForEach(visibleFolders) { folder in
                row(for: folder)
                    .badge(counts[folder.id] ?? 0)
                    .tag(folder.id)
                    .dropDestination(for: URL.self) { urls, _ in
                        move(urls, to: folder)
                    }
            }
        }
        .safeAreaInset(edge: .bottom, alignment: .leading) {
            Button("New Folder", systemImage: "plus") { edit() }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .padding(12)
        }
        .alert(renaming != nil ? "Rename Folder" : parent == nil ? "New Folder" : "New Subfolder", isPresented: $isNaming) {
            TextField("Folder name", text: $name)
            Button("Cancel", role: .cancel) {}
            Button(renaming == nil ? "Create" : "Rename", action: commit)
                .keyboardShortcut(.defaultAction)
                .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        } message: {
            if let parent { Text("In \(parent.path)") }
        }
        .confirmationDialog(
            "Move “\(deleting?.name ?? "")” to the Trash?",
            isPresented: Binding { deleting != nil } set: { if !$0 { deleting = nil } },
            presenting: deleting
        ) { folder in
            Button("Move to Trash", role: .destructive) {
                model.attempt {
                    try library.trash(folder)
                    model.validateDestination()
                    if let selection, selection == folder.id || selection.hasPrefix(folder.id + "/") {
                        self.selection = library.folders.first?.id
                    }
                }
            }
        } message: { folder in
            let branch = library.folders.filter(folder.contains)
            let count = branch.reduce(0) { $0 + $1.notes.count }
            Text("This includes \(branch.count - 1) subfolders and \(count) notes.")
        }
    }

    private func row(for folder: Folder) -> some View {
        let depth = folder.path.split(separator: "/").count - 1
        let isCollapsed = collapsed.contains(folder.id)
        return HStack(spacing: 4) {
            Button {
                if isCollapsed {
                    collapsed.remove(folder.id)
                } else {
                    collapsed.insert(folder.id)
                    if selection?.hasPrefix(folder.id + "/") == true { selection = folder.id }
                }
            } label: {
                Image(systemName: isCollapsed ? "chevron.right" : "chevron.down")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 14, height: 18)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isCollapsed ? "Expand \(folder.name)" : "Collapse \(folder.name)")
            .opacity(folder.children.isEmpty ? 0 : 1)
            .disabled(folder.children.isEmpty)
            .accessibilityHidden(folder.children.isEmpty)
            Label(folder.name, systemImage: folder.isInbox ? "tray" : "folder")
                .lineLimit(1)
        }
        .padding(.leading, CGFloat(min(depth, 5)) * 12)
        .help(folder.path)
        .contextMenu {
            Button("New Subfolder…", systemImage: "folder.badge.plus") { edit(in: folder) }
            Divider()
            Button("Copy Prompt") { model.copyPrompt(for: folder) }
            Button("Copy Path") { model.copy(folder.url.path) }
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([folder.url]) }
            if !folder.isInbox {
                Divider()
                Button("Rename…") { edit(folder) }
                Menu("Move Folder to") {
                    if depth > 0 {
                        Button("Library") { relocate(folder) { try library.move(folder, into: nil) } }
                        Divider()
                    }
                    ForEach(library.folders.filter { !folder.contains($0) && $0.id != folder.url.deletingLastPathComponent().path }) { destination in
                        Button(destination.path) {
                            relocate(folder) { try library.move(folder, into: destination) }
                        }
                    }
                }
                Button("Move to Trash…", role: .destructive) { deleting = folder }
            }
        }
    }

    private func edit(_ folder: Folder? = nil, in parent: Folder? = nil) {
        renaming = folder
        self.parent = parent
        name = folder?.name ?? ""
        isNaming = true
    }

    private func commit() {
        if let folder = renaming {
            if name != folder.name { relocate(folder) { try library.rename(folder, to: name) } }
        } else {
            model.attempt {
                let url = try library.createFolder(named: name, in: parent)
                if let parent { collapsed.remove(parent.id) }
                selection = url.path
            }
        }
    }

    private func relocate(_ folder: Folder, _ action: () throws -> URL) {
        model.attempt {
            let url = try action()
            guard let moved = library.folders.first(where: { $0.id == url.path }) else { return }
            let destination = model.preferences.folderName
            if destination == folder.path || destination.hasPrefix(folder.path + "/") {
                model.preferences.folderName = moved.path + destination.dropFirst(folder.path.count)
            }
            collapsed = collapsed.filter { !moved.id.hasPrefix($0 + "/") }
            selection = moved.id
        }
    }

    /// Notes are dragged as the URLs of their captures, so they also drop into chats.
    private func move(_ urls: [URL], to folder: Folder) {
        let paths = Set(urls.map(\.path))
        let notes = library.folders.flatMap(\.notes).filter { note in
            note.captures.contains { paths.contains($0.url.path) } && !folder.notes.contains(note)
        }
        model.attempt { try library.move(notes, to: folder) }
    }
}
