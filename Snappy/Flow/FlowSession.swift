import AVFoundation
import Observation

nonisolated struct FlowShot: Identifiable, Codable, Equatable {
    let id: UUID
    let time: TimeInterval
    let caption: String
    var filename: String
    var feedback = ""
    var context = ""

    func capture(in directory: URL) -> Capture {
        let label = [FlowDraft.timestamp(time), caption].filter { !$0.isEmpty }.joined(separator: " · ")
        return Capture(url: directory.appending(path: filename), note: feedback, caption: label, context: context)
    }
}

nonisolated struct FlowDraft: Codable {
    var title = ""
    var overview = ""
    var shots: [FlowShot] = []
    var transcribed = false

    var text: String {
        [title.trimmingCharacters(in: .whitespacesAndNewlines), overview.trimmingCharacters(in: .whitespacesAndNewlines)]
            .filter { !$0.isEmpty }.joined(separator: "\n\n")
    }

    static func timestamp(_ seconds: TimeInterval) -> String {
        let value = Int(seconds)
        return String(format: "%d:%02d", value / 60, value % 60)
    }

    /// A phrase belongs to the screenshot current at its midpoint. Keep introductions and untimed text separate.
    mutating func append(_ segments: [SpeechSegment]) throws {
        let phrases = segments.filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        guard !phrases.isEmpty else { throw FlowError.emptyTranscript }
        var index: Int?
        for phrase in phrases.sorted(by: { $0.start < $1.start }) {
            let text = phrase.text.trimmingCharacters(in: .whitespacesAndNewlines)
            let midpoint = (phrase.start + phrase.end) / 2
            var next = (index ?? -1) + 1
            while next < shots.count, shots[next].time <= midpoint {
                index = next
                next += 1
            }
            if let index, phrase.end > phrase.start {
                if !shots[index].feedback.isEmpty { shots[index].feedback += " " }
                shots[index].feedback += text
            } else {
                if !overview.isEmpty { overview += " " }
                overview += text
            }
        }
        transcribed = true
    }
}

@MainActor @Observable final class FlowSession: NSObject, AVAudioRecorderDelegate {
    enum Phase { case idle, requesting, recording, paused, finishing, transcribing, review, saving }

    private(set) var phase = Phase.idle
    var draft = FlowDraft() {
        didSet {
            guard phase == .review else { return }
            checkpoint?.cancel()
            checkpoint = Task { [weak self] in
                guard (try? await Task.sleep(for: .milliseconds(350))) != nil else { return }
                self?.persist()
            }
        }
    }
    var editing: UUID?
    var message: String?
    var autoMarkup = false
    let directory: URL
    @ObservationIgnored private var recorder: AVAudioRecorder?
    @ObservationIgnored private var source: SpeechSource?
    @ObservationIgnored private var checkpoint: Task<Void, Never>?
    @ObservationIgnored private var transcription: Task<Void, Never>?
    @ObservationIgnored var onInterruption: () -> Void = {}

    init(directory: URL = .applicationSupportDirectory.appending(path: "Snappy/Flow", directoryHint: .isDirectory)) {
        self.directory = directory
    }

    var isCapturing: Bool { phase == .recording || phase == .paused }
    var elapsed: TimeInterval { recorder?.currentTime ?? 0 }
    var hasAudio: Bool { FileManager.default.fileExists(atPath: audio.path) }
    private var audio: URL { directory.appending(path: "narration.wav") }
    private var manifest: URL { directory.appending(path: "session.json") }

    func recover() throws {
        guard FileManager.default.fileExists(atPath: manifest.path) else {
            if hasAudio {
                phase = .review
                message = "Found an interrupted recording. Retry transcription to recover the narration."
            }
            return
        }
        let saved = try JSONDecoder().decode(FlowDraft.self, from: Data(contentsOf: manifest))
        guard Set(saved.shots.map(\.id)).count == saved.shots.count, saved.shots.allSatisfy({ shot in
            shot.filename == (shot.filename as NSString).lastPathComponent && shot.filename.hasSuffix(".png")
                && shot.time >= 0 && shot.time < Double(Int.max)
        }) else { throw CocoaError(.fileReadCorruptFile) }
        draft = saved
        phase = .review
        message = "Recovered your unfinished session. Review it before saving."
    }

    func start(using source: SpeechSource) async throws {
        guard phase == .idle else { return }
        phase = .requesting
        defer { if phase == .requesting { phase = .idle } }
        guard await AVCaptureDevice.requestAccess(for: .audio) else { throw FlowError.noMicrophone }
        try Task.checkCancellation()
        let files = FileManager.default
        guard !files.fileExists(atPath: manifest.path), !hasAudio else { throw CocoaError(.fileWriteFileExists) }
        try files.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let recording = try AVAudioRecorder(url: audio, settings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 16_000, AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false,
        ])
        recording.delegate = self
        guard recording.record() else {
            recording.deleteRecording()
            throw FlowError.recordingFailed
        }
        do {
            try JSONEncoder().encode(draft).write(to: manifest, options: .atomic)
        } catch {
            recording.stop()
            recording.deleteRecording()
            throw error
        }
        self.source = source
        recorder = recording
        message = nil
        phase = .recording
    }

    func togglePause() {
        guard let recorder else { return }
        if phase == .recording {
            recorder.pause()
            phase = .paused
        } else if phase == .paused {
            if recorder.record() { phase = .recording } else { interrupted() }
        }
    }

    func add(url: URL, time: TimeInterval, caption: String) {
        let shot = FlowShot(id: UUID(), time: time, caption: caption, filename: url.lastPathComponent)
        draft.shots.append(shot)
        persist()
    }

    func replaceMarkup(for id: UUID, with url: URL) {
        guard let index = draft.shots.firstIndex(where: { $0.id == id }) else { return }
        draft.shots[index].filename = url.lastPathComponent
        persist()
    }

    func stop() {
        guard isCapturing else { return }
        phase = .finishing
        recorder?.delegate = nil
        recorder?.stop()
        recorder = nil
        persist()
    }

    func transcribe(using retry: SpeechSource? = nil) {
        guard phase == .finishing || phase == .review, !draft.transcribed, let provider = retry ?? source else { return }
        source = nil
        phase = .transcribing
        message = nil
        transcription = Task {
            defer {
                phase = .review
                persist()
            }
            do {
                let segments = try await provider.transcribe(audio)
                try Task.checkCancellation()
                try draft.append(segments)
            } catch {
                message = Task.isCancelled ? "Transcription stopped. Your recording is available to retry." : error.localizedDescription
            }
        }
    }

    func cancelTranscription() {
        transcription?.cancel()
    }

    func save(in library: Library, folder: String) async throws -> Note {
        guard phase == .review else { throw CocoaError(.fileWriteUnknown) }
        persist()
        phase = .saving
        do {
            let note = try await library.save(text: draft.text, captures: draft.shots.map { $0.capture(in: directory) }, inFolderNamed: folder)
            do { try discard() } catch {
                phase = .review
                message = "Session saved. The local draft couldn’t be removed. Use Discard to retry cleanup."
                library.onError(error)
            }
            return note
        } catch {
            phase = .review
            throw error
        }
    }

    func discard() throws {
        checkpoint?.cancel()
        try FileManager.default.removeItem(at: directory)
        phase = .idle
        draft = FlowDraft()
        message = nil
        editing = nil
        source = nil
    }

    func persist() {
        guard phase != .idle, phase != .requesting else { return }
        do {
            try JSONEncoder().encode(draft).write(to: manifest, options: .atomic)
        } catch {
            message = "Couldn’t back up this session. \(error.localizedDescription)"
        }
    }

    private func interrupted() {
        guard isCapturing else { return }
        stop()
        source = nil
        phase = .review
        message = "Recording stopped unexpectedly. Review your captures or retry transcription."
        onInterruption()
    }

    nonisolated func audioRecorderDidFinishRecording(_ recorder: AVAudioRecorder, successfully flag: Bool) {
        let id = ObjectIdentifier(recorder)
        Task { @MainActor in
            if self.recorder.map(ObjectIdentifier.init) == id { interrupted() }
        }
    }

    nonisolated func audioRecorderEncodeErrorDidOccur(_ recorder: AVAudioRecorder, error: Error?) {
        audioRecorderDidFinishRecording(recorder, successfully: false)
    }
}
