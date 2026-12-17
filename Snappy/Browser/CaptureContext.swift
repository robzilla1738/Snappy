import SwiftUI
import Vision

struct CaptureContext: View {
    let capture: Capture
    @Binding var text: String

    var body: some View {
        if !capture.isVideo {
            ContextEditor(url: capture.url, text: $text, isExpanded: !text.isEmpty)
                .id(capture.id)
        }
    }

    static func recognizeText(in url: URL) async throws -> String {
        var request = RecognizeTextRequest()
        request.usesLanguageCorrection = false
        let lines = try await request.perform(on: url)
        return lines.compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
    }
}

private struct ContextEditor: View {
    let url: URL
    @Binding var text: String

    @State var isExpanded: Bool
    @State private var isReading = false
    @State private var recognized: String?
    @State private var message: String?

    var body: some View {
        DisclosureGroup(isExpanded: $isExpanded) {
            VStack(alignment: .leading, spacing: 8) {
                TextEditor(text: $text)
                    .accessibilityLabel("Agent context")
                    .font(.system(.callout, design: .monospaced))
                    .autocorrectionDisabled()
                    .scrollContentBackground(.hidden)
                    .frame(height: 88)
                    .padding(.horizontal, 3)
                    .padding(.vertical, 8)
                    .overlay(alignment: .topLeading) {
                        if text.isEmpty {
                            Text("File path, line number, code, or other context")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                                .padding(8)
                                .allowsHitTesting(false)
                        }
                    }
                    .background(.quaternary, in: .rect(cornerRadius: 8))
                HStack(spacing: 8) {
                    Button("Read Text", systemImage: "text.viewfinder") {
                        message = nil
                        isReading = true
                    }
                    .disabled(isReading)
                    .help("Read visible text on this Mac and append it to the context")
                    if isReading { ProgressView().accessibilityLabel("Reading screenshot") }
                    Spacer()
                    Button("Copy", systemImage: "doc.on.doc") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(text, forType: .string)
                    }
                    .disabled(text.isEmpty)
                    .help("Copy all context")
                }
                .controlSize(.small)
                if let message {
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.top, 4)
        } label: {
            HStack(spacing: 8) {
                Text("Agent context")
                    .font(.callout.weight(.medium))
                    .fixedSize()
                if !isExpanded, !text.isEmpty {
                    Text(text)
                        .font(.caption.monospaced())
                        .lineLimit(1)
                }
            }
            .foregroundStyle(.secondary)
        }
        .task(id: isReading) {
            guard isReading else { return }
            defer { isReading = false }
            do {
                let result = try await CaptureContext.recognizeText(in: url)
                try Task.checkCancellation()
                if result.isEmpty {
                    message = "No readable text found in this screenshot."
                } else {
                    recognized = result
                }
            } catch {
                if !Task.isCancelled { message = "Couldn’t read this screenshot. \(error.localizedDescription)" }
            }
        }
        // Use the current binding, not the one captured before Vision suspended.
        .onChange(of: recognized) { _, result in
            guard let result else { return }
            text += text.isEmpty ? result : "\n\n\(result)"
            recognized = nil
        }
    }
}
