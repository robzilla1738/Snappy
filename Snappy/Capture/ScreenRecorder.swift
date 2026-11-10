import AppKit
import ScreenCaptureKit

/// Records a region of one display to a movie file.
@Observable final class ScreenRecorder: NSObject, SCStreamDelegate, SCRecordingOutputDelegate {
    private(set) var startedAt: Date?

    /// Called when the system ends a recording on its own, for example when the display goes away.
    @ObservationIgnored var onInterruption: (Error) -> Void = { _ in }

    @ObservationIgnored private var stream: SCStream?
    @ObservationIgnored private var output: URL?
    @ObservationIgnored private var hasFinishedWriting = false

    var isRecording: Bool { startedAt != nil }

    func start(_ selection: ScreenSelection, to url: URL) async throws {
        let content = try await SCShareableContent.current
        let screen = selection.snapshot.screen
        guard let display = content.displays.first(where: { $0.displayID == screen.displayID }) else {
            throw CocoaError(.featureUnsupported, userInfo: [NSLocalizedDescriptionKey: "That display is no longer available."])
        }

        let configuration = SCStreamConfiguration()
        configuration.sourceRect = selection.rect
        // H.264 needs even dimensions.
        configuration.width = Int(selection.rect.width * screen.backingScaleFactor) & ~1
        configuration.height = Int(selection.rect.height * screen.backingScaleFactor) & ~1
        configuration.minimumFrameInterval = CMTime(value: 1, timescale: 60)
        configuration.showsCursor = true

        let recording = SCRecordingOutputConfiguration()
        recording.outputURL = url

        let stream = SCStream(filter: content.filter(for: display), configuration: configuration, delegate: self)
        try stream.addRecordingOutput(SCRecordingOutput(configuration: recording, delegate: self))
        try await stream.startCapture()

        self.stream = stream
        output = url
        hasFinishedWriting = false
        startedAt = .now
    }

    func stop() async throws -> URL {
        guard let stream, let output else {
            throw CocoaError(.featureUnsupported, userInfo: [NSLocalizedDescriptionKey: "Nothing is being recorded."])
        }
        reset()
        try await stream.stopCapture()
        // The movie is readable once the recording output reports it finished writing. Wait up to three seconds for that.
        for _ in 0..<60 where !hasFinishedWriting {
            try await Task.sleep(for: .milliseconds(50))
        }
        return output
    }

    private func reset() {
        stream = nil
        output = nil
        startedAt = nil
    }

    nonisolated func recordingOutputDidFinishRecording(_ recordingOutput: SCRecordingOutput) {
        Task { @MainActor in hasFinishedWriting = true }
    }

    nonisolated func stream(_ stream: SCStream, didStopWithError error: Error) {
        let stopped = ObjectIdentifier(stream)
        Task { @MainActor in
            // A stream Snappy stopped itself is already cleared, so only a live one counts as interrupted.
            guard self.stream.map(ObjectIdentifier.init) == stopped else { return }
            reset()
            onInterruption(error)
        }
    }
}
