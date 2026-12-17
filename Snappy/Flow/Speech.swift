import AVFoundation
import Foundation

nonisolated struct SpeechSegment: Sendable, Equatable, Decodable {
    let start: Double
    let end: Double
    let text: String
}

nonisolated enum FlowError: LocalizedError {
    case noMicrophone, recordingFailed, missingModel, invalidEndpoint, emptyTranscript
    case server(Int)

    var errorDescription: String? {
        switch self {
        case .noMicrophone: "Allow Snappy to use the microphone in System Settings → Privacy & Security → Microphone."
        case .recordingFailed: "Couldn’t record audio. Check your microphone and available storage."
        case .missingModel: "Choose or download the Parakeet v2 model before starting."
        case .invalidEndpoint: "Enter a full HTTPS transcription URL or a local HTTP URL, and a model name. Keep keys out of the URL."
        case .emptyTranscript: "No speech was recognized. Retry or add your notes manually."
        case .server(let status): "Transcription failed (HTTP \(status)). Check the endpoint, model and response format."
        }
    }
}

nonisolated enum SpeechSource: Sendable {
    case parakeet(URL)
    case endpoint(TranscriptionEndpoint)

    func transcribe(_ audio: URL) async throws -> [SpeechSegment] {
        switch self {
        case .parakeet(let directory):
            try await LocalParakeet.transcribe(audio: audio, modelDirectory: directory)
        case .endpoint(let endpoint):
            try await endpoint.transcribe(audio)
        }
    }
}

/// OpenAI-compatible multipart transcription. Never forward voice recordings to a redirect destination.
private nonisolated final class NoRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

nonisolated struct TranscriptionEndpoint: Sendable {
    let url: URL
    let model: String
    let token: String
    let timestamps: Bool

    init(address: String, model: String, token: String, timestamps: Bool) throws {
        let model = model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: address.trimmingCharacters(in: .whitespacesAndNewlines)),
              let host = url.host?.lowercased(), !host.isEmpty, url.user == nil, url.password == nil,
              url.query == nil, url.fragment == nil, !model.isEmpty, !model.contains(where: \.isNewline),
              url.scheme == "https" || (url.scheme == "http" && ["localhost", "127.0.0.1", "[::1]"].contains(host))
        else { throw FlowError.invalidEndpoint }
        self.url = url
        self.model = model
        self.token = token
        self.timestamps = timestamps
    }

    /// Send at most five minutes (9.6 MB) at a time, including on long walkthroughs.
    @concurrent func transcribe(_ audio: URL, configuration: URLSessionConfiguration = .ephemeral) async throws -> [SpeechSegment] {
        let file = try AVAudioFile(forReading: audio, commonFormat: .pcmFormatInt16, interleaved: true)
        let rate = file.processingFormat.sampleRate
        guard rate == 16_000, file.processingFormat.channelCount == 1 else { throw FlowError.recordingFailed }
        let chunkFrames = AVAudioFramePosition(rate * 300)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 16_000) else {
            throw FlowError.recordingFailed
        }
        configuration.urlCredentialStorage = nil
        configuration.httpCookieStorage = nil
        let session = URLSession(configuration: configuration, delegate: NoRedirects(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        var result: [SpeechSegment] = []
        // AVAudioFile may report the decoder's buffered position. Count only samples actually sent.
        var sent: AVAudioFramePosition = 0
        while sent < file.length {
            try Task.checkCancellation()
            let offset = Double(sent) / rate
            let end = min(sent + chunkFrames, file.length)
            let part = audio.deletingLastPathComponent().appending(path: "\(UUID()).wav")
            defer { try? FileManager.default.removeItem(at: part) }
            do {
                let output = try AVAudioFile(forWriting: part, settings: file.processingFormat.settings,
                                             commonFormat: .pcmFormatInt16, interleaved: true)
                while sent < end {
                    try Task.checkCancellation()
                    try file.read(into: buffer, frameCount: min(buffer.frameCapacity, AVAudioFrameCount(end - sent)))
                    guard buffer.frameLength > 0 else { throw FlowError.recordingFailed }
                    try output.write(from: buffer)
                    sent += AVAudioFramePosition(buffer.frameLength)
                }
                output.close()
            }
            let boundary = UUID().uuidString
            var request = URLRequest(url: url, timeoutInterval: 180)
            request.httpMethod = "POST"
            request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
            if !token.isEmpty { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
            let body = try multipart(audio: Data(contentsOf: part), boundary: boundary)
            let (data, response) = try await session.upload(for: request, from: body)
            guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
            guard (200..<300).contains(http.statusCode) else { throw FlowError.server(http.statusCode) }
            result += try Self.segments(data, offset: offset)
        }
        return result
    }

    func multipart(audio: Data, boundary: String) -> Data {
        var data = Data()
        for (name, value) in [("model", model), ("response_format", timestamps ? "verbose_json" : "json")] {
            data.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n".utf8))
        }
        data.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"audio.wav\"\r\nContent-Type: audio/wav\r\n\r\n".utf8))
        data.append(audio)
        data.append(Data("\r\n--\(boundary)--\r\n".utf8))
        return data
    }

    static func segments(_ data: Data, offset: Double) throws -> [SpeechSegment] {
        struct Response: Decodable {
            let segments: [SpeechSegment]?
            let text: String?
        }
        let response = try JSONDecoder().decode(Response.self, from: data)
        if let segments = response.segments, !segments.isEmpty {
            return try segments.map {
                guard $0.start >= 0, $0.end >= $0.start, $0.end <= 301 else { throw URLError(.cannotParseResponse) }
                return SpeechSegment(start: offset + $0.start, end: offset + $0.end, text: $0.text)
            }
        }
        // Without timestamps, keep the text in the overview instead of guessing a screenshot.
        guard let text = response.text else { throw URLError(.cannotParseResponse) }
        return [SpeechSegment(start: offset, end: offset, text: text)]
    }
}
