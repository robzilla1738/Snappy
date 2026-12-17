import Foundation
import Observation

enum TrayEdge: String {
    case left, right
}

/// Settings kept in user defaults.
@Observable final class Preferences {
    var libraryRoot: URL {
        didSet { defaults.set(libraryRoot.path, forKey: "libraryRoot") }
    }

    var trayEdge: TrayEdge {
        didSet { defaults.set(trayEdge.rawValue, forKey: "trayEdge") }
    }

    /// The folder new notes are saved into, remembered between notes.
    var folderName: String {
        didSet { defaults.set(folderName, forKey: "folderName") }
    }

    var folderPrompt: String {
        didSet { defaults.set(folderPrompt == PromptTemplate.folder.defaultText ? nil : folderPrompt, forKey: "folderPrompt") }
    }

    var notesPrompt: String {
        didSet { defaults.set(notesPrompt == PromptTemplate.notes.defaultText ? nil : notesPrompt, forKey: "notesPrompt") }
    }

    /// Actions without an entry have no shortcut.
    var shortcuts: [ShortcutAction: Shortcut] {
        didSet { defaults.set(try? JSONEncoder().encode(shortcuts), forKey: "shortcuts") }
    }

    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        libraryRoot = defaults.string(forKey: "libraryRoot").map { URL(filePath: $0, directoryHint: .isDirectory) }
            ?? URL.homeDirectory.appending(path: "Snappy", directoryHint: .isDirectory)
        trayEdge = defaults.string(forKey: "trayEdge").flatMap(TrayEdge.init) ?? .right
        folderName = defaults.string(forKey: "folderName") ?? Library.inboxName
        folderPrompt = defaults.string(forKey: "folderPrompt") ?? PromptTemplate.folder.defaultText
        notesPrompt = defaults.string(forKey: "notesPrompt") ?? PromptTemplate.notes.defaultText
        shortcuts = defaults.data(forKey: "shortcuts").flatMap { try? JSONDecoder().decode([ShortcutAction: Shortcut].self, from: $0) }
            ?? Dictionary(uniqueKeysWithValues: ShortcutAction.allCases.compactMap { action in
                action.defaultShortcut.map { (action, $0) }
            })
    }

    func prompt(for folder: Folder, root: URL) -> String {
        PromptTemplate.folder.render(folderPrompt, target: folder.indexURL.path, root: root)
    }

    func prompt(for notes: [Note], root: URL) -> String {
        let list = notes.map { "- `\($0.url.path)`" }.joined(separator: "\n")
        return PromptTemplate.notes.render(notesPrompt, target: list, root: root)
    }

    /// A combination drives one action, so assigning it takes it from whichever action had it.
    func assign(_ shortcut: Shortcut?, to action: ShortcutAction) {
        var updated = shortcuts.filter { $0.value != shortcut }
        updated[action] = shortcut
        shortcuts = updated
    }
}
