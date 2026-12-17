import SwiftUI

/// One note, editable in place.
struct NoteDetail: View {
    let model: AppModel
    let note: Note
    /// Set to a capture's file to open it in Quick Look.
    @Binding var preview: URL?

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 32) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(note.created.formatted(date: .complete, time: .shortened))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    TextField("Note for all captures", text: binding(\.text), axis: .vertical)
                        .textFieldStyle(.plain)
                        .font(.title3)
                }
                ForEach(model.library.current(note).captures.enumerated(), id: \.element.id) { index, capture in
                    section(for: capture, at: index)
                }
            }
            .padding(24)
            .frame(maxWidth: 760, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
    }

    private func section(for capture: Capture, at index: Int) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            CapturePreview(url: capture.url)
                .equatable()
                .onTapGesture { preview = capture.url }
                .draggable(capture.url)
                .onDragSessionUpdated { session in
                    if session.didDrop { model.copyFeedback([(model.library.current(note).text, [capture])]) }
                }
                .contextMenu {
                    Button("Quick Look") { preview = capture.url }
                    Button("Open") { NSWorkspace.shared.open(capture.url) }
                    Button("Copy") { model.copy(capture) }
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([capture.url]) }
                }
                .help("Click to look closer")
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("\(index + 1)")
                    .font(.callout.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 4) {
                    TextField("Note for this capture", text: binding(\.captures[index].note), axis: .vertical)
                        .textFieldStyle(.plain)
                    if !capture.caption.isEmpty {
                        Text(capture.caption)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                    CaptureContext(capture: capture, text: binding(\.captures[index].context))
                }
            }
        }
    }

    private func binding(_ keyPath: WritableKeyPath<Note, String>) -> Binding<String> {
        Binding {
            model.library.current(note)[keyPath: keyPath]
        } set: { value in
            model.library.edit(note.id, keyPath: keyPath, value: value)
        }
    }
}

/// Only the file determines the preview, so editing feedback never rereads the image header.
private struct CapturePreview: View, Equatable {
    let url: URL

    var body: some View {
        let capture = Capture(url: url)
        let size = capture.isVideo ? nil : capture.screenSize?.points
        CaptureImage(capture: capture, maxPixelSize: 1600)
            .aspectRatio(size ?? CGSize(width: 16, height: 10), contentMode: .fit)
            .clipShape(.rect(cornerRadius: 10))
            .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(.separator) }
            .frame(maxWidth: size?.width, maxHeight: min(size?.height ?? 380, 380), alignment: .leading)
    }
}
