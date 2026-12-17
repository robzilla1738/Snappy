import SwiftUI

/// The strip of pending captures in the corner of the screen, with the composer beside it while a note is written.
struct TrayView: View {
    let model: AppModel

    private var tray: Tray { model.tray }
    private var edge: TrayEdge { model.preferences.trayEdge }

    var body: some View {
        GlassEffectContainer {
            if model.flow.isCapturing {
                FlowBar(model: model)
            } else {
                HStack(alignment: .bottom, spacing: 8) {
                    if edge == .left { strip }
                    if tray.isComposing { ComposerView(model: model).disabled(model.isSaving) }
                    if edge == .right { strip }
                }
            }
        }
        .animation(.snappy(duration: 0.25), value: tray.isComposing)
        .animation(.snappy(duration: 0.25), value: tray.captures.map(\.id))
        .animation(.snappy(duration: 0.25), value: tray.isExpanded)
    }

    private var strip: some View {
        VStack(spacing: 8) {
            if let startedAt = model.recorder.startedAt {
                recording(since: startedAt)
            }
            if let note = tray.savedNote {
                saved(note)
            }
            if !tray.captures.isEmpty {
                header.disabled(model.isSaving)
                if tray.isExpanded { thumbnails.disabled(model.isSaving) }
                Button {
                    tray.compose()
                } label: {
                    Label("Note", systemImage: "plus")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.glassProminent)
                .disabled(model.isSaving)
                .help("Add a note to all captures")
            }
        }
        .padding(8)
        .frame(width: Metrics.thumbnail.width + 16)
        .glassEffect(.regular, in: .rect(cornerRadius: 16))
    }

    private var header: some View {
        HStack(spacing: 4) {
            Text(tray.captures.count == 1 ? "1 capture" : "\(tray.captures.count) captures")
                .font(.caption.weight(.medium))
                .monospacedDigit()
                .foregroundStyle(.secondary)
            Spacer()
            Button {
                tray.isExpanded.toggle()
            } label: {
                Image(systemName: "chevron.down")
                    .font(.caption.weight(.semibold))
                    .rotationEffect(.degrees(tray.isExpanded ? 0 : 180))
                    .frame(width: 20, height: 20)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .help(tray.isExpanded ? "Hide captures" : "Show captures")
        }
        .padding(.leading, 2)
        .contextMenu { discardAllButton }
    }

    private var thumbnails: some View {
        let rows = CGFloat(tray.captures.count)
        return ScrollView {
            LazyVStack(spacing: Metrics.thumbnailSpacing) {
                // Newest on top: the tray grows upward, so captures already there never move.
                ForEach(Array(tray.captures.enumerated().reversed()), id: \.element.id) { index, capture in
                    TrayThumbnail(capture: capture, number: index + 1, isFocused: tray.isComposing && tray.focusedID == capture.id) {
                        tray.compose(focusing: capture.id)
                    } onRemove: {
                        model.attempt { try tray.remove(capture) }
                    } onDrop: {
                        model.copyFeedback([(tray.text, [capture])])
                    }
                    .contextMenu {
                        Button("Copy") { model.copy(capture) }
                        Button("Remove") { model.attempt { try tray.remove(capture) } }
                        Divider()
                        discardAllButton
                    }
                    .transition(.scale(scale: 0.85).combined(with: .opacity))
                }
            }
        }
        .scrollIndicators(.hidden)
        .frame(height: min(rows, 6) * (Metrics.thumbnail.height + Metrics.thumbnailSpacing) - Metrics.thumbnailSpacing)
    }

    private var discardAllButton: some View {
        Button("Discard All Captures", role: .destructive) {
            model.attempt { try tray.discardAll() }
        }
    }

    private func recording(since startedAt: Date) -> some View {
        HStack(spacing: 6) {
            Circle()
                .fill(.red)
                .frame(width: 8, height: 8)
            Text(startedAt, style: .timer)
                .font(.callout)
                .monospacedDigit()
            Spacer()
            Button(action: model.toggleRecording) {
                Image(systemName: "stop.fill")
            }
            .buttonStyle(.glass)
            .help("Stop recording")
        }
        .padding(.leading, 4)
    }

    private func saved(_ note: Note) -> some View {
        VStack(spacing: 6) {
            Image(systemName: "checkmark.circle.fill")
                .font(.title2)
                .foregroundStyle(.secondary)
            Text("Saved to \(note.url.deletingLastPathComponent().lastPathComponent)")
                .font(.caption.weight(.medium))
                .multilineTextAlignment(.center)
                .lineLimit(2)
            Button {
                if model.copyPrompt(for: [note]) { tray.savedNote = nil }
            } label: {
                Text("Copy Prompt").frame(maxWidth: .infinity)
            }
            .buttonStyle(.glassProminent)
            Button {
                model.copy(note.url.path)
            } label: {
                Text("Copy Path").frame(maxWidth: .infinity)
            }
            .buttonStyle(.glass)
        }
        .padding(.top, 4)
        .task(id: note.id) {
            // A cancelled sleep means the confirmation already left the tray.
            guard (try? await Task.sleep(for: .seconds(5))) != nil else { return }
            tray.savedNote = nil
        }
    }
}

enum Metrics {
    static let thumbnail = CGSize(width: 96, height: 64)
    static let thumbnailSpacing: CGFloat = 6
}

private struct TrayThumbnail: View {
    let capture: Capture
    let number: Int
    let isFocused: Bool
    let onSelect: () -> Void
    let onRemove: () -> Void
    let onDrop: () -> Void

    @State private var isHovered = false

    var body: some View {
        CaptureImage(capture: capture, maxPixelSize: 400)
            .frame(width: Metrics.thumbnail.width, height: Metrics.thumbnail.height)
            .clipShape(.rect(cornerRadius: 8))
            .overlay {
                RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(isFocused ? AnyShapeStyle(.tint) : AnyShapeStyle(.separator), lineWidth: isFocused ? 2 : 1)
            }
            .overlay(alignment: .bottomLeading) {
                badge { Text("\(number)").monospacedDigit() }
            }
            .overlay(alignment: .bottomTrailing) {
                if !capture.note.isEmpty || !capture.context.isEmpty {
                    badge { Image(systemName: "text.alignleft") }
                        .help("Has its own note")
                }
            }
            .overlay(alignment: .topLeading) {
                if isHovered {
                    Button(action: onRemove) {
                        badge { Image(systemName: "xmark") }
                    }
                    .buttonStyle(.plain)
                    .help("Remove")
                }
            }
            .contentShape(.rect(cornerRadius: 8))
            .onTapGesture(perform: onSelect)
            .onHover { isHovered = $0 }
            .draggable(capture.url)
            .onDragSessionUpdated { if $0.didDrop { onDrop() } }
            .help("Add a note to this capture")
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Capture \(number)")
            .accessibilityAddTraits(.isButton)
    }

    private func badge(@ViewBuilder _ content: () -> some View) -> some View {
        content()
            .font(.system(size: 9, weight: .bold))
            .foregroundStyle(.white)
            .frame(minWidth: 16, minHeight: 16)
            // Solid rather than glass: these sit on screenshots of any color and have to stay readable.
            .background(.black.opacity(0.6), in: .circle)
            .padding(4)
    }
}
