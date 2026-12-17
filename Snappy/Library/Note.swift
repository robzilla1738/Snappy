import Foundation
import ImageIO

/// One screenshot or screen recording, with feedback that applies only to it.
nonisolated struct Capture: Identifiable, Hashable {
    var url: URL
    var note = ""
    /// What the capture shows, such as the app and window it came from. Written for whoever reads the note later.
    var caption = ""
    var context = ""

    var id: String { url.path }
    var isVideo: Bool { url.pathExtension == "mp4" }

    fileprivate var contextBlock: String? {
        guard !context.isEmpty else { return nil }
        // A pasted Markdown snippet may contain fences of its own.
        let longest = context.matches(of: /`+/).map { $0.output.count }.max() ?? 0
        let fence = String(repeating: "`", count: max(3, longest + 1))
        return "\(fence)snappy-context\n\(context)\n\(fence)"
    }

    /// Still frames of a recording, for tools that cannot play video.
    var framesDirectory: URL { url.deletingPathExtension().appendingPathExtension("frames") }

    /// The size a screenshot had on screen, in points, and the pixels per point it was taken at. Nil for recordings.
    var screenSize: (points: CGSize, scale: CGFloat)? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? CGFloat,
              let height = properties[kCGImagePropertyPixelHeight] as? CGFloat
        else { return nil }
        // PNG stores density in whole pixels per metre, so 144 dpi reads back as 143.99.
        let scale = max(1, ((properties[kCGImagePropertyDPIWidth] as? CGFloat ?? 72) / 72).rounded())
        return (CGSize(width: width / scale, height: height / scale), scale)
    }
}

/// A saved piece of feedback: a directory holding captures and the `note.md` that describes them.
nonisolated struct Note: Identifiable, Hashable {
    var url: URL
    var created: Date
    var isDone = false
    var text = ""
    var captures: [Capture] = []

    var id: String { url.path }
    var fileURL: URL { url.appending(path: "note.md") }

    var summary: String? {
        ([text] + captures.map(\.note))
            .compactMap { $0.split(whereSeparator: \.isNewline).first.map(String.init) }
            .first
    }
}

nonisolated extension Note {
    private static let dateStyle = Date.ISO8601FormatStyle(timeZone: .current)

    var markdown: String {
        let frontMatter = "---\ncreated: \(created.formatted(Self.dateStyle))\nstatus: \(isDone ? "done" : "open")\n---"
        return ([frontMatter] + blocks()).joined(separator: "\n\n") + "\n"
    }

    /// The feedback as Markdown blocks. `pathPrefix` goes before every file name, for a document outside the note's directory.
    func blocks(heading: String = "##", pathPrefix: String = "") -> [String] {
        var blocks = text.isEmpty ? [] : [text]
        for capture in captures {
            let name = capture.url.lastPathComponent
            let path = pathPrefix + name
            blocks.append("\(heading) \(path)")
            blocks.append(capture.isVideo
                ? "[\(capture.caption.isEmpty ? name : capture.caption)](\(path)) · still frames in `\(pathPrefix)\(capture.framesDirectory.lastPathComponent)/`"
                : "![\(capture.caption)](\(path))")
            if let context = capture.contextBlock { blocks.append(context) }
            if !capture.note.isEmpty { blocks.append(capture.note) }
        }
        return blocks
    }

    /// Feedback to paste into a chat beside captures dropped there in the same order.
    /// Each group is a note's text and the captures of it being dropped.
    static func chatText(_ groups: [(text: String, captures: [Capture])]) -> String {
        let isNumbered = groups.flatMap(\.captures).count > 1
        var number = 0
        return groups
            .map { text, captures in
                ([text] + captures.map { capture in
                    number += 1
                    let feedback = isNumbered && !capture.note.isEmpty ? "Capture \(number): \(capture.note)" : capture.note
                    guard let context = capture.contextBlock else { return feedback }
                    if feedback.isEmpty {
                        return isNumbered ? "Capture \(number) context:\n\n\(context)" : "Context:\n\n\(context)"
                    }
                    return "\(feedback)\n\nContext:\n\n\(context)"
                })
                .filter { !$0.isEmpty }
                .joined(separator: "\n\n")
            }
            .filter { !$0.isEmpty }
            .joined(separator: "\n\n---\n\n")
    }

    /// Reads the contents of a `note.md` leniently, since people and AI agents edit it by hand.
    init(directory: URL, markdown: String) throws {
        // Split only at the document's line ending. Context may itself contain mixed line endings.
        let newline = String(markdown.first(where: \.isNewline) ?? "\n")
        var lines = markdown.components(separatedBy: newline)[...]
        var created = try directory.resourceValues(forKeys: [.creationDateKey]).creationDate ?? .now
        var isDone = false

        if lines.first == "---", let end = lines.dropFirst().firstIndex(of: "---") {
            for line in lines[lines.startIndex + 1 ..< end] {
                let field = line.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
                guard field.count == 2 else { continue }
                switch field[0] {
                case "created": created = (try? Date(field[1], strategy: Self.dateStyle)) ?? created
                case "status": isDone = field[1] == "done"
                default: break
                }
            }
            lines = lines[(end + 1)...]
        }

        var text: [String] = []
        var sections: [(url: URL, lines: [String])] = []
        var fence: Substring?
        for line in lines {
            if let marker = line.firstMatch(of: /^ {0,3}(`{3,}|~{3,})/) {
                if let open = fence {
                    if marker.1.hasPrefix(open), line[marker.range.upperBound...].allSatisfy(\.isWhitespace) {
                        fence = nil
                    }
                } else {
                    fence = marker.1
                }
            }
            // A heading only starts a capture when it names a file in the note, so "## " in feedback stays feedback.
            if fence == nil, line.hasPrefix("## ") {
                let file = directory.appending(path: line.dropFirst(3).trimmingCharacters(in: .whitespaces))
                if FileManager.default.fileExists(atPath: file.path) {
                    sections.append((file, []))
                    continue
                }
            }
            if sections.isEmpty { text.append(line) } else { sections[sections.count - 1].lines.append(line) }
        }

        self.init(
            url: directory,
            created: created,
            isDone: isDone,
            text: text.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines),
            captures: sections.map { url, lines in
                let name = url.lastPathComponent
                var body = lines.drop(while: \.isEmpty)
                var caption = ""
                var context = ""
                if let media = body.first, media.contains("](\(name))") {
                    caption = media.firstMatch(of: /^!?\[(.*?)\]\(/).map { String($0.1) } ?? ""
                    body = body.dropFirst().drop(while: \.isEmpty)
                    if let marker = body.first?.wholeMatch(of: /(`{3,})snappy-context/),
                       let end = body.dropFirst().firstIndex(of: String(marker.1)) {
                        context = body[body.startIndex + 1 ..< end].joined(separator: newline)
                        body = body[(end + 1)...]
                    }
                }
                return Capture(
                    url: url,
                    note: body.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines),
                    // A recording without a caption is linked by its file name.
                    caption: caption == name ? "" : caption,
                    context: context
                )
            }
        )
    }
}
