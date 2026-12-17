import AVFoundation
import CoreML

nonisolated enum LocalParakeet {
    private static let sampleRate = 16_000
    private static let window = 15 * sampleRate
    private static let samplesPerFrame = 1_280 // 10 ms mel hop, 8× encoder subsampling
    private static let secondsPerFrame = Double(samplesPerFrame) / Double(sampleRate)
    private static let shift = 12 * sampleRate / samplesPerFrame
    private static let overlapMidpoint = (window / samplesPerFrame + shift) / 2
    // The v2 joint head predicts 1,024 pieces, blank, then five durations. The JSON has extra entries.
    private static let blank = 1_024

    @concurrent static func transcribe(audio: URL, modelDirectory: URL) async throws -> [SpeechSegment] {
        try Task.checkCancellation()
        guard audio.isFileURL, modelDirectory.isFileURL else { throw CocoaError(.fileReadUnsupportedScheme) }
        let file = try AVAudioFile(forReading: audio)
        let format = file.processingFormat
        guard format.sampleRate == Double(sampleRate), format.channelCount == 1,
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(window))
        else { throw Failure.audio }
        guard file.length > 0 else { return [] }

        let totalSamples = Int(file.length)
        let seconds = Double(totalSamples) / Double(sampleRate)
        var recognizer = try Recognizer(directory: modelDirectory)

        // Overlap by 3 s to give the encoder context on both sides of each join.
        // The predictor and its frame cursor continue uninterrupted across the recording.
        for start in stride(from: 0, to: totalSamples, by: shift * samplesPerFrame) {
            try Task.checkCancellation()
            let count = min(window, totalSamples - start)
            let isFinal = start + count == totalSamples
            try autoreleasepool {
                file.framePosition = AVAudioFramePosition(start)
                try file.read(into: buffer)
                guard buffer.frameLength == count else { throw Failure.audio }
                let (encoded, length) = try recognizer.encode(buffer)
                let offset = start / samplesPerFrame
                let limit = offset + (isFinal ? length : overlapMidpoint)
                try recognizer.decode(encoded, offset: offset, limit: limit, seconds: seconds)
            }
            if isFinal { break }
        }
        try Task.checkCancellation()
        return recognizer.phrases.finish()
    }

    private struct Prediction {
        let output: MLMultiArray
        let hidden: MLMultiArray
        let cell: MLMultiArray

        init(_ decoder: MLModel, token: Int, previous: Prediction? = nil) throws {
            let result = try decoder.run([
                "targets": MLMultiArray(MLShapedArray(scalars: [Int32(token)], shape: [1, 1])),
                "target_length": MLMultiArray(MLShapedArray(scalars: [Int32(1)], shape: [1])),
                "h_in": previous?.hidden ?? MLMultiArray(MLShapedArray<Float>(repeating: 0, shape: [2, 1, 640])),
                "c_in": previous?.cell ?? MLMultiArray(MLShapedArray<Float>(repeating: 0, shape: [2, 1, 640])),
            ])
            output = try result.array("decoder")
            hidden = try result.array("h_out")
            cell = try result.array("c_out")
        }
    }

    private struct Recognizer {
        let vocabulary: [Int: String]
        let preprocessor: MLModel
        let encoder: MLModel
        let decoder: MLModel
        let joint: MLModel
        var prediction: Prediction
        var frame = 0
        var phrases = Phrases()

        init(directory: URL) throws {
            func load(_ name: String) throws -> MLModel {
                try Task.checkCancellation()
                let configuration = MLModelConfiguration()
                // A one-shot session shouldn't wait for Neural Engine compilation before decoding.
                configuration.computeUnits = .cpuOnly
                return try MLModel(contentsOf: directory.appending(path: "\(name).mlmodelc"), configuration: configuration)
            }
            let data = try Data(contentsOf: directory.appending(path: "parakeet_vocab.json"))
            vocabulary = try JSONDecoder().decode([Int: String].self, from: data)
            preprocessor = try load("Preprocessor")
            encoder = try load("Encoder")
            decoder = try load("Decoder")
            joint = try load("JointDecision")
            prediction = try Prediction(decoder, token: blank)
        }

        func encode(_ buffer: AVAudioPCMBuffer) throws -> (MLShapedArray<Float>, Int) {
            guard let samples = buffer.floatChannelData?[0] else { throw Failure.audio }
            let count = Int(buffer.frameLength)
            // Only the length varies: the encoder always takes 1,501 mel frames.
            var signal = MLShapedArray<Float>(repeating: 0, shape: [1, window])
            signal.withUnsafeMutableShapedBufferPointer { destination, _, _ in
                destination.baseAddress?.update(from: samples, count: count)
            }
            let mel = try preprocessor.run([
                "audio_signal": MLMultiArray(signal),
                "audio_length": MLMultiArray(MLShapedArray(scalars: [Int32(count)], shape: [1])),
            ])
            try Task.checkCancellation()
            let result = try encoder.run(["mel": mel.array("mel"), "mel_length": mel.array("mel_length")])
            let encoded = try result.array("encoder")
            let length = try result.array("encoder_length")[0].intValue
            guard encoded.shape == [1, 1024, 188], encoded.dataType == .float32,
                  (0...188).contains(length) else { throw Failure.model }
            return (MLShapedArray<Float>(encoded), min(length, (count + samplesPerFrame - 1) / samplesPerFrame))
        }

        mutating func decode(_ encoded: MLShapedArray<Float>, offset: Int, limit: Int, seconds: Double) throws {
            while frame < limit {
                let index = frame - offset
                let step = MLMultiArray(encoded[0..<1, 0..<1024, index..<(index + 1)])
                // TDT may emit several pieces per frame. Bound zero-duration runs and
                // always advance on blank, which leaves the predictor state unchanged.
                for symbol in 1...10 {
                    try Task.checkCancellation()
                    let decision = try joint.run(["encoder_step": step, "decoder_step": prediction.output])
                    let token = try decision.array("token_id")[0].intValue
                    let duration = try decision.array("duration")[0].intValue
                    guard (0...blank).contains(token), (0...4).contains(duration) else { throw Failure.model }
                    if token != blank {
                        guard let piece = vocabulary[token] else { throw Failure.model }
                        if token != 0 {
                            let start = Double(frame) * secondsPerFrame
                            let end = Double(frame + max(1, duration)) * secondsPerFrame
                            phrases.append(piece, start: start, end: min(seconds, end))
                        }
                        prediction = try Prediction(decoder, token: token, previous: prediction)
                    }
                    if duration > 0 || token == blank || symbol == 10 {
                        frame += max(1, duration)
                        break
                    }
                }
            }
        }
    }

    struct Phrases {
        private var segments: [SpeechSegment] = []
        private var text = ""
        private var start = 0.0
        private var end = 0.0
        private var pendingSpace = false

        mutating func append(_ piece: String, start: Double, end: Double) {
            if piece == "▁" {
                pendingSpace = true
                return
            }
            if pendingSpace || piece.hasPrefix("▁") {
                pendingSpace = false
                if start - self.end > 0.55 || start - self.start >= 4 || text.last.map(".!?".contains) == true {
                    flush()
                }
                if !text.isEmpty { text += " " }
            }
            if text.isEmpty { self.start = start }
            text += piece.drop(while: { $0 == "▁" })
            self.end = end
        }

        mutating func finish() -> [SpeechSegment] {
            flush()
            return segments
        }

        private mutating func flush() {
            guard !text.isEmpty else { return }
            segments.append(SpeechSegment(start: start, end: end, text: text))
            text = ""
        }
    }

    fileprivate enum Failure: LocalizedError {
        case audio, model

        var errorDescription: String? {
            switch self {
            case .audio: "Couldn’t read the recording as 16 kHz mono audio."
            case .model: "The local model isn’t compatible with Parakeet v2."
            }
        }
    }
}

private extension MLModel {
    nonisolated func run(_ inputs: [String: MLMultiArray]) throws -> any MLFeatureProvider {
        try prediction(from: MLDictionaryFeatureProvider(dictionary: inputs))
    }
}

private extension MLFeatureProvider {
    nonisolated func array(_ name: String) throws -> MLMultiArray {
        guard let value = featureValue(for: name)?.multiArrayValue, value.count > 0 else {
            throw LocalParakeet.Failure.model
        }
        return value
    }
}
