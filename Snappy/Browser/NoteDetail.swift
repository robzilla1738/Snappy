import SwiftUI

/// One note, editable in place. Every edit is written straight back to its `note.md`.
struct NoteDetail: View {
    let model: AppModel
    let note: Note
    /// Set to a capture's file to open it in Quick Look.
    @Binding var preview: URL?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 32) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(note.created.formatted(date: .complete, time: .shortened))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    TextField("Note for all captures", text: binding(\.text), axis: .vertical)
                        .textFieldStyle(.plain)
                        .font(.title3)
                }
                ForEach(note.captures.indices, id: \.self) { index in
                    section(for: note.captures[index], number: index + 1, note: binding(\.captures[index].note))
                }
            }
            .padding(24)
            .frame(maxWidth: 760, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
    }

    private func section(for capture: Capture, number: Int, note: Binding<String>) -> some View {
        // Sized from the file header, so the page does not jump when the image finishes loading.
        let size = capture.screenSize?.points
        return VStack(alignment: .leading, spacing: 10) {
            CaptureImage(capture: capture, maxPixelSize: 1600)
                .aspectRatio(size ?? CGSize(width: 16, height: 10), contentMode: .fit)
                .clipShape(.rect(cornerRadius: 10))
                .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(.separator) }
                .frame(maxWidth: size?.width, maxHeight: min(size?.height ?? 380, 380), alignment: .leading)
                .onTapGesture { preview = capture.url }
                .draggable(capture.url)
                .contextMenu {
                    Button("Quick Look") { preview = capture.url }
                    Button("Open") { NSWorkspace.shared.open(capture.url) }
                    Button("Copy") { model.copy(capture) }
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([capture.url]) }
                }
                .help("Click to look closer")
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("\(number)")
                    .font(.callout.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 4) {
                    TextField("Note for this capture", text: note, axis: .vertical)
                        .textFieldStyle(.plain)
                    if !capture.caption.isEmpty {
                        Text(capture.caption)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private func binding(_ keyPath: WritableKeyPath<Note, String>) -> Binding<String> {
        Binding {
            note[keyPath: keyPath]
        } set: { value in
            var updated = note
            updated[keyPath: keyPath] = value
            model.attempt { try model.library.update(updated) }
        }
    }
}
