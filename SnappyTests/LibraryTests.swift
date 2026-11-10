import CoreGraphics
import Foundation
import Testing

struct LibraryTests {
    private let root = FileManager.default.temporaryDirectory.appending(path: "SnappyTests-\(UUID().uuidString)", directoryHint: .isDirectory)
    private let library: Library

    init() throws {
        library = Library(root: root)
        try library.open(root)
    }

    private func pendingCapture(named name: String, note: String = "") throws -> Capture {
        let url = root.appending(path: name)
        try Data("capture".utf8).write(to: url)
        return Capture(url: url, note: note)
    }

    @Test func opensWithAnInboxAndAReadme() {
        #expect(library.folders.map(\.name) == ["Inbox"])
        #expect(FileManager.default.fileExists(atPath: root.appending(path: "README.md").path))
    }

    @Test func savingNumbersCapturesAndWritesTheirNotes() async throws {
        let captures = [try pendingCapture(named: "first.png"), try pendingCapture(named: "second.png", note: "Logo is clipped.")]

        let note = try await library.save(text: "Tighten the header.", captures: captures, inFolderNamed: "Inbox")

        #expect(note.captures.map(\.url.lastPathComponent) == ["1.png", "2.png"])
        #expect(!FileManager.default.fileExists(atPath: captures[0].url.path))
        #expect(try String(contentsOf: note.fileURL, encoding: .utf8).hasSuffix("""
        status: open
        ---

        Tighten the header.

        ## 1.png

        ![](1.png)

        ## 2.png

        ![](2.png)

        Logo is clipped.

        """))
    }

    @Test func savedNotesReadBackTheSame() async throws {
        let saved = try await library.save(
            text: "Two things.\n\n## Not a capture heading",
            captures: [try pendingCapture(named: "a.png", note: "First.\n\nSecond paragraph."), try pendingCapture(named: "b.png")],
            inFolderNamed: "Inbox"
        )

        let read = try #require(library.folders.first?.notes.first)

        #expect(read.text == saved.text)
        #expect(read.captures.map(\.note) == ["First.\n\nSecond paragraph.", ""])
        #expect(read.captures.map(\.id) == saved.captures.map(\.id))
        #expect(abs(read.created.timeIntervalSince(saved.created)) < 1)
    }

    @Test func statusEditedOnDiskIsPickedUp() async throws {
        let note = try await library.save(text: "", captures: [try pendingCapture(named: "a.png")], inFolderNamed: "Inbox")
        let edited = try String(contentsOf: note.fileURL, encoding: .utf8).replacing("status: open", with: "status: done")
        try edited.write(to: note.fileURL, atomically: true, encoding: .utf8)

        try library.reload()

        #expect(library.folders.first?.notes.first?.isDone == true)
        #expect(library.folders.first?.openCount == 0)
    }

    @Test func reloadingKeepsTextStillBeingTyped() async throws {
        var note = try await library.save(text: "", captures: [try pendingCapture(named: "a.png")], inFolderNamed: "Inbox")
        note.text = "Tighten the header. "
        try library.update(note)

        try library.reload()

        #expect(library.folders.first?.notes.first?.text == "Tighten the header. ")
    }

    @Test func captionsSayWhereACaptureCameFromAndHowBigItWas() async throws {
        let url = root.appending(path: "shot.png")
        let context = CGContext(
            data: nil, width: 200, height: 100, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        try context.makeImage()!.writePNG(to: url, scale: 2)

        let saved = try await library.save(text: "", captures: [Capture(url: url, caption: "Safari — Home")], inFolderNamed: "Inbox")

        #expect(saved.captures[0].caption == "Safari — Home · 100 × 50 pt @2x")
        #expect(library.folders.first?.notes.first?.captures[0].caption == saved.captures[0].caption)
    }

    @Test func indexHoldsEveryOpenNoteWithPathsFromTheFolder() async throws {
        let note = try await library.save(
            text: "Tighten the header.",
            captures: [try pendingCapture(named: "a.png", note: "Logo is clipped.")],
            inFolderNamed: "Inbox"
        )
        let index = root.appending(path: "Inbox/index.md")
        let name = note.url.lastPathComponent

        #expect(try String(contentsOf: index, encoding: .utf8).hasSuffix("""
        ## \(name)

        Tighten the header.

        ### \(name)/1.png

        ![](\(name)/1.png)

        Logo is clipped.

        """))

        var done = note
        done.isDone = true
        try library.update(done)

        #expect(try !String(contentsOf: index, encoding: .utf8).contains(name))
    }

    @Test func notesMoveBetweenFolders() async throws {
        let note = try await library.save(text: "Move me", captures: [try pendingCapture(named: "a.png")], inFolderNamed: "Inbox")
        _ = try library.createFolder(named: "Website/Home")
        let website = try #require(library.folders.first { $0.name == "Website-Home" })

        try library.move([note], to: website)

        #expect(library.folders.map(\.name) == ["Inbox", "Website-Home"])
        #expect(library.folders.map(\.notes.count) == [0, 1])
        #expect(library.folders[1].notes[0].captures[0].url.path.hasPrefix(website.url.path))
    }
}

struct TrayTests {
    private let directory = FileManager.default.temporaryDirectory.appending(path: "SnappyTests-\(UUID().uuidString)", directoryHint: .isDirectory)

    @Test func noteAppliesToAllCapturesUntilOneHasFocus() throws {
        let tray = Tray(directory: directory)
        let first = try tray.newCaptureURL(extension: "png")
        tray.add(first)

        tray.compose()
        tray.note = "For everything"
        tray.compose(focusing: first.path)
        tray.note = "Just this one"

        #expect(tray.text == "For everything")
        #expect(tray.captures[0].note == "Just this one")

        tray.compose(focusing: first.path)
        #expect(tray.focused == nil)
        #expect(tray.note == "For everything")
    }

    @Test func pendingCapturesSurviveARelaunch() throws {
        let tray = Tray(directory: directory)
        for _ in 1...2 {
            let url = try tray.newCaptureURL(extension: "png")
            try Data().write(to: url)
            tray.add(url)
            Thread.sleep(forTimeInterval: 0.002)
        }

        #expect(Tray(directory: directory).captures.map(\.url.lastPathComponent) == tray.captures.map(\.url.lastPathComponent))
    }
}
