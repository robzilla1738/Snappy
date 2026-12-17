import Foundation

enum PromptTemplate {
    case folder, notes

    static let readme = "{readme}"

    var placeholder: String {
        switch self {
        case .folder: "{index}"
        case .notes: "{notes}"
        }
    }

    var defaultText: String {
        switch self {
        case .folder:
            """
            Read `\(placeholder)` and follow all linked subfolder indexes recursively. \
            Make a plan for implementing every open item. View each capture the indexes reference before planning.
            """
        case .notes:
            """
            Make a plan for implementing the UI feedback in these folders. In each one, read `note.md` and view \
            every capture it references before planning. `\(Self.readme)` explains the format.

            \(placeholder)
            """
        }
    }

    func render(_ text: String, target: String, root: URL) -> String {
        let readmePath = root.appending(path: "README.md").path
        var includedTarget = false
        // Match only the original text: a path can itself contain a placeholder.
        let result = text.replacing(/\{[a-z]+\}/) { match in
            switch String(match.output) {
            case placeholder:
                includedTarget = true
                return target
            case Self.readme:
                return readmePath
            default:
                return String(match.output)
            }
        }
        guard !includedTarget, !target.isEmpty else { return result }
        return result.isEmpty ? target : result + "\n\n" + target
    }
}
