import Foundation
import Observation

/// Captures waiting for a note, and the note being written for them.
@Observable final class Tray {
    private(set) var captures: [Capture]
    var text = ""
    var isComposing = false
    var isExpanded = true
    /// The capture the composer is writing about. Nil means the note applies to all of them.
    var focusedID: Capture.ID?
    /// Set briefly after saving, to confirm where the note went.
    var savedNote: Note?

    @ObservationIgnored private let directory: URL
    @ObservationIgnored private let files = FileManager.default

    /// Captures already in `directory` are picked up again, so quitting Snappy never loses them.
    init(directory: URL = .applicationSupportDirectory.appending(path: "Snappy/Pending", directoryHint: .isDirectory)) {
        self.directory = directory
        let pending = (try? files.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []
        captures = pending
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
            .map { Capture(url: $0) }
    }

    /// The note in the composer: the focused capture's, or the one for all captures.
    var note: String {
        get { focusedIndex.map { captures[$0].note } ?? text }
        set {
            if let focusedIndex { captures[focusedIndex].note = newValue } else { text = newValue }
        }
    }

    var focused: Capture? { focusedIndex.map { captures[$0] } }

    func setContext(_ text: String, for id: Capture.ID) {
        guard let index = captures.firstIndex(where: { $0.id == id }) else { return }
        captures[index].context = text
    }

    /// Captures are numbered in the order they were taken, the order they are saved in.
    var focusedNumber: Int? { focusedIndex.map { $0 + 1 } }

    private var focusedIndex: Int? { captures.firstIndex { $0.id == focusedID } }

    /// A fresh file URL for the next capture. Names sort in the order captures were taken.
    func newCaptureURL(extension pathExtension: String) throws -> URL {
        try files.createDirectory(at: directory, withIntermediateDirectories: true)
        let name = String(Int(Date.now.timeIntervalSince1970 * 1000))
        return directory.appending(path: name).appendingPathExtension(pathExtension)
    }

    func add(_ url: URL, caption: String = "") {
        savedNote = nil
        captures.append(Capture(url: url, caption: caption))
    }

    func remove(_ capture: Capture) throws {
        try files.removeItem(at: capture.url)
        captures.removeAll { $0.id == capture.id }
        if captures.isEmpty { reset() }
    }

    func discardAll() throws {
        try captures.forEach { try files.removeItem(at: $0.url) }
        captures = []
        reset()
    }

    /// Opens the composer. Choosing the capture that already has focus returns to the note for all captures.
    func compose(focusing id: Capture.ID? = nil) {
        focusedID = isComposing && focusedID == id ? nil : id
        isComposing = true
    }

    /// Clears the tray after its captures moved into `note`.
    func finish(saving note: Note, captures saved: [Capture]) {
        let ids = Set(saved.map(\.id))
        captures.removeAll { ids.contains($0.id) }
        reset()
        savedNote = note
    }

    private func reset() {
        text = ""
        isComposing = false
        isExpanded = true
        focusedID = nil
    }
}
