import Foundation
import Observation

nonisolated struct Folder: Identifiable, Hashable {
    var url: URL
    var notes: [Note]

    var id: String { url.path }
    var name: String { url.lastPathComponent }
    var openCount: Int { notes.count { !$0.isDone } }

    /// A generated copy of every open note in the folder, so an AI agent can read them all from one file.
    var indexURL: URL { url.appending(path: "index.md") }
}

/// The notes on disk. The folder tree is the only store, so anything that can read files can read the library.
@Observable final class Library {
    static let inboxName = "Inbox"

    private(set) var root: URL
    private(set) var folders: [Folder] = []

    @ObservationIgnored private let files = FileManager.default

    init(root: URL) {
        self.root = root
    }

    /// Creates the root, its README and the Inbox if they are missing, then reads everything.
    func open(_ root: URL) throws {
        self.root = root
        try files.createDirectory(at: root.appending(path: Self.inboxName), withIntermediateDirectories: true)
        try write(Self.readme, to: root.appending(path: "README.md"))
        try reload()
    }

    func reload() throws {
        let known = Dictionary(folders.flatMap(\.notes).map { ($0.id, $0) }) { first, _ in first }
        folders = try subdirectories(of: root)
            .map { url in
                let notes = try subdirectories(of: url)
                    .filter { files.fileExists(atPath: $0.appending(path: "note.md").path) }
                    .map { directory in
                        let markdown = try String(contentsOf: directory.appending(path: "note.md"), encoding: .utf8)
                        // A note Snappy wrote itself stays as it is in memory. Parsing it again would trim
                        // the space or line break the user typed a moment ago.
                        if let note = known[directory.path], note.markdown == markdown { return note }
                        return try Note(directory: directory, markdown: markdown)
                    }
                return Folder(url: url, notes: notes.sorted { $0.created > $1.created })
            }
            .sorted { first, second in
                let firstIsInbox = first.name == Self.inboxName
                if firstIsInbox != (second.name == Self.inboxName) { return firstIsInbox }
                return first.name.localizedStandardCompare(second.name) == .orderedAscending
            }
        try folders.forEach(writeIndex)
    }

    func createFolder(named name: String) throws -> URL {
        let url = folderURL(named: name)
        try files.createDirectory(at: url, withIntermediateDirectories: false)
        try reload()
        return url
    }

    func rename(_ folder: Folder, to name: String) throws -> URL {
        let url = folderURL(named: name)
        try files.moveItem(at: folder.url, to: url)
        try reload()
        return url
    }

    func trash(_ folder: Folder) throws {
        try files.trashItem(at: folder.url, resultingItemURL: nil)
        try reload()
    }

    /// Moves the captures into a new note directory, numbered in the order they were taken.
    func save(text: String, captures: [Capture], inFolderNamed folderName: String) async throws -> Note {
        let created = Date.now
        let directory = folderURL(named: folderName).appending(path: Self.directoryName.string(from: created), directoryHint: .isDirectory)
        try files.createDirectory(at: directory, withIntermediateDirectories: true)

        var note = Note(url: directory, created: created, text: text)
        for (index, capture) in captures.enumerated() {
            var saved = capture
            saved.url = directory.appending(path: "\(index + 1).\(capture.url.pathExtension)")
            try files.moveItem(at: capture.url, to: saved.url)
            if saved.isVideo {
                try await VideoFrames.extract(from: saved.url, into: saved.framesDirectory)
                saved.caption = saved.caption.isEmpty ? "Screen recording" : "Screen recording of \(saved.caption)"
            } else if let (points, scale) = saved.screenSize {
                // A reader of the image only sees pixels. This lets them work back to sizes on screen.
                let size = "\(Int(points.width)) × \(Int(points.height)) pt @\(Int(scale))x"
                saved.caption = saved.caption.isEmpty ? size : "\(saved.caption) · \(size)"
            }
            note.captures.append(saved)
        }
        try note.markdown.write(to: note.fileURL, atomically: true, encoding: .utf8)
        try reload()
        return note
    }

    func update(_ note: Note) throws {
        try note.markdown.write(to: note.fileURL, atomically: true, encoding: .utf8)
        for folder in folders.indices {
            guard let index = folders[folder].notes.firstIndex(where: { $0.id == note.id }) else { continue }
            folders[folder].notes[index] = note
            try writeIndex(of: folders[folder])
        }
    }

    func move(_ notes: [Note], to folder: Folder) throws {
        for note in notes {
            try files.moveItem(at: note.url, to: folder.url.appending(path: note.url.lastPathComponent))
        }
        try reload()
    }

    func trash(_ notes: [Note]) throws {
        for note in notes {
            try files.trashItem(at: note.url, resultingItemURL: nil)
        }
        try reload()
    }

    private func writeIndex(of folder: Folder) throws {
        let open = folder.notes.filter { !$0.isDone }
        var blocks = [
            "# \(folder.name)",
            """
            UI feedback captured with Snappy: \(open.count) open, \(folder.notes.count - open.count) done. \
            Snappy rewrites this file whenever an item changes, so edit the items and not this file.
            """,
            Self.indexGuide,
        ]
        for note in open {
            let name = note.url.lastPathComponent
            blocks.append("## \(name)")
            blocks += note.blocks(heading: "###", pathPrefix: "\(name)/")
        }
        try write(blocks.joined(separator: "\n\n") + "\n", to: folder.indexURL)
    }

    /// Leaves a file that already holds `contents` alone, so a reload that changes nothing touches nothing on disk.
    private func write(_ contents: String, to url: URL) throws {
        guard (try? String(contentsOf: url, encoding: .utf8)) != contents else { return }
        try contents.write(to: url, atomically: true, encoding: .utf8)
    }

    /// Rebuilt from `url` rather than taken as listed, because listings resolve symlinks
    /// and every URL in the library has to agree on one spelling of its path.
    private func subdirectories(of url: URL) throws -> [URL] {
        try files.contentsOfDirectory(at: url, includingPropertiesForKeys: [.isDirectoryKey], options: .skipsHiddenFiles)
            .filter(\.hasDirectoryPath)
            .map { url.appending(path: $0.lastPathComponent, directoryHint: .isDirectory) }
    }

    private func folderURL(named name: String) -> URL {
        let safeName = name.trimmingCharacters(in: .whitespaces).replacing(/[\/:]/, with: "-")
        return root.appending(path: safeName, directoryHint: .isDirectory)
    }

    private static let directoryName: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd-HHmmss"
        return formatter
    }()

    private static let indexGuide = """
    Each `##` section below is one open item, stored in the folder of the same name beside this file. \
    Paths are relative to this file. View every capture before acting on the feedback about it. \
    Text before an item's first capture applies to all of its captures, and text under a capture applies to that capture only. \
    A caption names the app and window a capture came from. `600 × 400 pt @2x` in a caption is a screenshot's \
    size on screen in points and its pixels per point. \
    Recordings are `.mp4`, with still frames in time order in the `.frames` folder beside them. \
    Once an item is implemented, set `status: done` in its `note.md`.
    """

    private static let readme = """
    # Snappy library

    UI feedback captured with Snappy: screenshots and screen recordings, each with notes on what should change.

    ## Layout

    - Each top-level folder is a collection, usually one project. `Inbox` is the default.
    - `index.md` in a collection holds every open item in full, with the path of each capture. Start there.
      Snappy regenerates it whenever an item changes.
    - Each subfolder of a collection is one item, named for the time it was saved. Its `note.md` is the source
      of truth, and its front matter has `created` and `status` (`open` or `done`).
    - In `note.md`, text before the first `##` heading applies to every capture in the item.
      Each `## <file>` section is one capture, followed by feedback about that capture only.
    - Screenshots are `.png` at the display's native resolution. A caption names the app and window a capture
      came from, and `600 × 400 pt @2x` in it means 600 by 400 points on screen at 2 pixels per point.
    - Recordings are `.mp4`, and `<n>.frames/` holds still frames in time order for tools that cannot play video.

    ## Working through feedback

    Read a collection's `index.md`, then view every capture an item references before acting on it.
    Once an item is implemented, set `status: done` in its `note.md` so it leaves the open list.

    """
}
