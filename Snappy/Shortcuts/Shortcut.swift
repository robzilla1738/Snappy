import AppKit
import Carbon.HIToolbox
import SwiftUI

enum ShortcutAction: String, CaseIterable, Codable, Identifiable {
    case captureArea, captureScreen, record, addNote, flow

    var id: Self { self }

    var title: String {
        switch self {
        case .captureArea: "Capture Area"
        case .captureScreen: "Capture Screen"
        case .record: "Record Screen"
        case .addNote: "Add Note"
        case .flow: "Start or Finish Flow"
        }
    }

    var defaultShortcut: Shortcut? {
        switch self {
        case .captureArea: Shortcut(keyCode: kVK_ANSI_S, modifiers: [.control, .shift], key: "S")
        case .captureScreen: nil
        case .record: Shortcut(keyCode: kVK_ANSI_R, modifiers: [.control, .shift], key: "R")
        case .addNote: Shortcut(keyCode: kVK_ANSI_N, modifiers: [.control, .shift], key: "N")
        case .flow: nil
        }
    }
}

/// A global key combination. `key` is the label of the key as it was typed, kept for display.
nonisolated struct Shortcut: Codable, Hashable, CustomStringConvertible {
    var keyCode: Int
    var modifiers: UInt
    var key: String

    init(keyCode: Int, modifiers: NSEvent.ModifierFlags, key: String) {
        self.keyCode = keyCode
        self.modifiers = modifiers.rawValue
        self.key = key
    }

    /// Nil unless the event holds ⌘, ⌃ or ⌥, so a shortcut can never swallow plain typing.
    init?(event: NSEvent) {
        let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
        let key = Self.namedKeys[Int(event.keyCode)] ?? event.characters(byApplyingModifiers: [])?.uppercased() ?? ""
        guard !flags.isDisjoint(with: [.command, .control, .option]), !key.isEmpty else { return nil }
        self.init(keyCode: Int(event.keyCode), modifiers: flags, key: key)
    }

    private var flags: NSEvent.ModifierFlags { NSEvent.ModifierFlags(rawValue: modifiers) }

    var description: String {
        let symbols: [(NSEvent.ModifierFlags, String)] = [(.control, "⌃"), (.option, "⌥"), (.shift, "⇧"), (.command, "⌘")]
        return symbols.filter { flags.contains($0.0) }.map(\.1).joined() + key
    }

    var carbonModifiers: UInt32 {
        let masks: [(NSEvent.ModifierFlags, Int)] = [(.control, controlKey), (.option, optionKey), (.shift, shiftKey), (.command, cmdKey)]
        return masks.filter { flags.contains($0.0) }.reduce(0) { $0 | UInt32($1.1) }
    }

    /// For showing the shortcut beside a menu item. Nil for keys a menu cannot name with one character.
    var menuShortcut: KeyboardShortcut? {
        guard key.count == 1, let character = key.lowercased().first, character.isASCII else { return nil }
        let masks: [(NSEvent.ModifierFlags, SwiftUI.EventModifiers)] = [(.control, .control), (.option, .option), (.shift, .shift), (.command, .command)]
        let modifiers = masks.filter { flags.contains($0.0) }.reduce(into: SwiftUI.EventModifiers()) { $0.insert($1.1) }
        return KeyboardShortcut(KeyEquivalent(character), modifiers: modifiers)
    }

    private static let namedKeys: [Int: String] = [
        kVK_Space: "Space", kVK_Return: "↩", kVK_Tab: "⇥", kVK_Delete: "⌫", kVK_ForwardDelete: "⌦",
        kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
        kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6",
        kVK_F7: "F7", kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12",
    ]
}
