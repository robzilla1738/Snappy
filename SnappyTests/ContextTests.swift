import Foundation
import Testing

struct ContextTests {
    private let directory = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)

    init() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for name in ["1.png", "2.png"] {
            try Data().write(to: directory.appending(path: name))
        }
    }

    @Test func contextRoundTripsVerbatimWithoutCreatingCaptures() throws {
        let code = "\n  View.swift:42\r\n```swift\n## 1.png\n````\n## 2.png\n~~~\n\tlet title = \"✏️\"  \n\n"
        let captures = [
            Capture(url: directory.appending(path: "1.png"), note: "Align it.", caption: "Editor", context: code),
            Capture(url: directory.appending(path: "2.png"), context: "  \t\r"),
        ]
        let note = Note(url: directory, created: .now, text: "Header", captures: captures)
        let read = try Note(directory: directory, markdown: note.markdown)

        #expect(read.text == note.text)
        #expect(read.captures == captures)
        #expect(read.markdown == note.markdown)
    }

    @Test func legacyFencedFeedbackIsNotContextOrACapture() throws {
        let text = "~~~md\n## 2.png\n~~~"
        let feedback = "````md\n```\n## 1.png\n````"
        let markdown = "\(text)\n\n## 1.png\n\n![](1.png)\n\n\(feedback)\n\n## 2.png\n\nSecond."
        let note = try Note(directory: directory, markdown: markdown.replacing("\n", with: "\r\n"))

        #expect(note.text == text)
        #expect(note.captures.map(\.note) == [feedback, "Second."])
        #expect(note.captures.allSatisfy { $0.context.isEmpty })
    }

    @Test func indexAndChatKeepContextWithItsScreenshot() {
        let first = Capture(url: directory.appending(path: "1.png"))
        let second = Capture(url: directory.appending(path: "2.png"), note: "Align it.", context: "Header.swift:12")
        let note = Note(url: directory, created: .now, captures: [first, second])
        let block = "```snappy-context\nHeader.swift:12\n```"

        #expect(note.blocks(heading: "###", pathPrefix: "item/") == [
            "### item/1.png", "![](item/1.png)",
            "### item/2.png", "![](item/2.png)", block, "Align it.",
        ])
        #expect(Note.chatText([("Header", note.captures)]) == "Header\n\nCapture 2: Align it.\n\nContext:\n\n\(block)")
        var contextOnly = second
        contextOnly.note = ""
        #expect(Note.chatText([("", [contextOnly])]) == "Context:\n\n\(block)")
        #expect(Note.chatText([("", [first, contextOnly])]) == "Capture 2 context:\n\n\(block)")
    }
}
