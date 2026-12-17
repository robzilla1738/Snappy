import Foundation
import Testing

struct PromptTests {
    private let root = URL(filePath: "/Design Notes", directoryHint: .isDirectory)
    private let folder = Folder(url: URL(filePath: "/Design Notes/Site/Home"), notes: [], path: "Site/Home")
    private let notes = [
        Note(url: URL(filePath: "/Design Notes/Site/Home/2"), created: .now),
        Note(url: URL(filePath: "/Design Notes/Inbox/1"), created: .now),
    ]

    @Test func defaultsCoverSubfoldersAndPreserveSelectionOrder() {
        let preferences = Preferences(defaults: UserDefaults(suiteName: UUID().uuidString)!)

        let prompt = preferences.prompt(for: folder, root: root)
        #expect(prompt.contains("`/Design Notes/Site/Home/index.md`"))
        #expect(prompt.contains("follow all linked subfolder indexes recursively"))
        #expect(preferences.prompt(for: notes, root: root) == """
        Make a plan for implementing the UI feedback in these folders. In each one, read `note.md` and view \
        every capture it references before planning. `/Design Notes/README.md` explains the format.

        - `/Design Notes/Site/Home/2`
        - `/Design Notes/Inbox/1`
        """)
    }

    @Test func replacementsDoNotReinterpretPathsOrLiteralText() {
        let target = "/{readme}/$1/index.md"
        let root = URL(filePath: "/{index}")
        let prompt = PromptTemplate.folder.render("  {index}\n{other} {readme} {index} \\$1  ", target: target, root: root)

        #expect(prompt == "  /{readme}/$1/index.md\n{other} /{index}/README.md /{readme}/$1/index.md \\$1  ")
    }

    @Test func missingPlaceholdersKeepTheTargets() {
        #expect(PromptTemplate.folder.render("Review {readme}", target: folder.indexURL.path, root: root)
            == "Review /Design Notes/README.md\n\n/Design Notes/Site/Home/index.md")
        #expect(PromptTemplate.notes.render("", target: "- `/Inbox/1`", root: root) == "- `/Inbox/1`")
    }

    @Test func templatesPersistAndResetIndependently() {
        let suite = UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = Preferences(defaults: defaults)
        preferences.folderPrompt = "Review {index}"
        preferences.notesPrompt = "Check:\n{notes}"

        let reopened = Preferences(defaults: defaults)
        #expect(reopened.prompt(for: folder, root: root) == "Review /Design Notes/Site/Home/index.md")
        #expect(reopened.prompt(for: notes, root: root) == "Check:\n- `/Design Notes/Site/Home/2`\n- `/Design Notes/Inbox/1`")

        reopened.folderPrompt = PromptTemplate.folder.defaultText
        let restored = Preferences(defaults: defaults)
        #expect(restored.folderPrompt == PromptTemplate.folder.defaultText)
        #expect(restored.notesPrompt == "Check:\n{notes}")
    }
}
