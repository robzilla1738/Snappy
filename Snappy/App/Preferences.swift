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
        shortcuts = defaults.data(forKey: "shortcuts").flatMap { try? JSONDecoder().decode([ShortcutAction: Shortcut].self, from: $0) }
            ?? Dictionary(uniqueKeysWithValues: ShortcutAction.allCases.compactMap { action in
                action.defaultShortcut.map { (action, $0) }
            })
    }

    /// A combination drives one action, so assigning it takes it from whichever action had it.
    func assign(_ shortcut: Shortcut?, to action: ShortcutAction) {
        var updated = shortcuts.filter { $0.value != shortcut }
        updated[action] = shortcut
        shortcuts = updated
    }
}
