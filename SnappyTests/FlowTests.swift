import AVFoundation
import Foundation
import Testing

struct FlowTests {
    private let root = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)

    @Test func speechFollowsTheCaptureTimeline() throws {
        var draft = FlowDraft(shots: [
            FlowShot(id: UUID(), time: 2, caption: "Header", filename: "a.png"),
            FlowShot(id: UUID(), time: 6, caption: "Footer", filename: "b.png"),
        ])
        try draft.append([
            SpeechSegment(start: 5, end: 8, text: " Footer."),
            SpeechSegment(start: 0, end: 1, text: "Overview"),
            SpeechSegment(start: 2, end: 3, text: " First."),
            SpeechSegment(start: 4, end: 5, text: "Second. "),
            SpeechSegment(start: 9, end: 9, text: "Untimed"),
        ])
        #expect(draft.overview == "Overview Untimed")
        #expect(draft.shots.map(\.feedback) == ["First. Second.", "Footer."])
        #expect(draft.transcribed)
    }

    @Test func endpointFormatsAndValidation() throws {
        for address in ["http://example.com/transcribe", "https://example.com/?token=x", "file:///tmp/stt", ""] {
            #expect(throws: FlowError.self) {
                try TranscriptionEndpoint(address: address, model: "test", token: "", timestamps: true)
            }
        }
        let provider = try TranscriptionEndpoint(address: "http://localhost:8000/v1/audio/transcriptions", model: "test", token: "", timestamps: true)
        let body = String(decoding: provider.multipart(audio: Data("wave".utf8), boundary: "sample"), as: UTF8.self)
        #expect(body.contains("verbose_json"))
        #expect(body.contains("audio/wav\r\n\r\nwave\r\n--sample--"))
        let timed = Data(#"{"segments":[{"start":1,"end":2.5,"text":"Hi"}]}"#.utf8)
        #expect(try TranscriptionEndpoint.segments(timed, offset: 300) == [.init(start: 301, end: 302.5, text: "Hi")])
        let simple = Data(#"{"text":"Summary"}"#.utf8)
        #expect(try TranscriptionEndpoint.segments(simple, offset: 0) == [.init(start: 0, end: 0, text: "Summary")])
    }

    @Test func longRecordingUploadsInBoundedChunksWithAbsoluteTimestamps() async throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let audio = root.appending(path: "sample.wav")
        let format = try #require(AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16_000, channels: 1, interleaved: true))
        let output = try AVAudioFile(forWriting: audio, settings: format.settings, commonFormat: .pcmFormatInt16, interleaved: true)
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 16_000))
        buffer.frameLength = buffer.frameCapacity
        buffer.int16ChannelData?[0].update(repeating: 0, count: Int(buffer.frameLength))
        for _ in 0..<302 { try output.write(from: buffer) }
        output.close()

        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [SpeechFixture.self]
        let endpoint = try TranscriptionEndpoint(address: "https://example.invalid/transcribe", model: "test", token: "", timestamps: true)
        let segments = try await endpoint.transcribe(audio, configuration: config)
        #expect(segments.map(\.start) == [1, 301])
        #expect(try FileManager.default.contentsOfDirectory(atPath: root.path) == ["sample.wav"])
    }

    @Test func recoveryAndSaveOnlyPublishReviewedAssets() async throws {
        let files = FileManager.default
        let directory = root.appending(path: "draft", directoryHint: .isDirectory)
        let target = root.appending(path: "library", directoryHint: .isDirectory)
        let library = Library(root: target)
        try library.open(target)
        try files.createDirectory(at: directory, withIntermediateDirectories: true)
        let shot = FlowShot(id: UUID(), time: 72, caption: "Browser", filename: "original.png")
        let draft = FlowDraft(title: "Checkout", shots: [shot])
        try JSONEncoder().encode(draft).write(to: directory.appending(path: "session.json"))
        for name in ["original.png", "marked.png", "narration.wav"] {
            try Data(name.utf8).write(to: directory.appending(path: name))
        }
        let flow = FlowSession(directory: directory)
        try flow.recover()
        #expect(flow.phase == .review)
        flow.replaceMarkup(for: shot.id, with: directory.appending(path: "marked.png"))
        try flow.draft.append([.init(start: 73, end: 75, text: "Move this button.")])
        flow.draft.shots[0].context = "Checkout.swift"
        let note = try await flow.save(in: library, folder: "Inbox")
        #expect(note.markdown.contains("1:12 · Browser"))
        #expect(note.markdown.contains("Move this button."))
        #expect(note.markdown.contains("Checkout.swift"))
        #expect(try files.contentsOfDirectory(atPath: note.url.path).sorted() == ["1.png", "note.md"])
        #expect(try Data(contentsOf: note.captures[0].url) == Data("marked.png".utf8))
        #expect(!files.fileExists(atPath: directory.path))
        #expect(flow.phase == .idle)
    }

    @Test func failedPackageKeepsDraftAndRecordingForRetry() async throws {
        let files = FileManager.default
        let directory = root.appending(path: "draft", directoryHint: .isDirectory)
        let target = root.appending(path: "library", directoryHint: .isDirectory)
        let library = Library(root: target)
        try library.open(target)
        try files.createDirectory(at: directory, withIntermediateDirectories: true)
        let audio = directory.appending(path: "narration.wav")
        try Data().write(to: audio)
        let flow = FlowSession(directory: directory)
        try flow.recover()
        #expect(flow.phase == .review)
        let first = directory.appending(path: "first.png")
        try Data().write(to: first)
        flow.add(url: first, time: 1, caption: "First")
        flow.add(url: directory.appending(path: "missing.png"), time: 2, caption: "Second")
        await #expect(throws: CocoaError.self) { try await flow.save(in: library, folder: "Inbox") }
        #expect(flow.phase == .review)
        #expect(files.fileExists(atPath: first.path))
        #expect(files.fileExists(atPath: audio.path))
        #expect(library.folders[0].notes.isEmpty)
        let recovered = FlowSession(directory: directory)
        try recovered.recover()
        #expect(recovered.draft.shots.count == 2)
        try recovered.discard()
        #expect(!files.fileExists(atPath: directory.path))
    }
}

private nonisolated final class SpeechFixture: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(#"{"segments":[{"start":1,"end":2,"text":"Header"}]}"#.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}
