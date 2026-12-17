import Foundation
import Testing

struct LocalParakeetTests {
    @Test func phrasesJoinSubwordsAndSplitOnPunctuationAndPauses() {
        var phrases = LocalParakeet.Phrases()
        phrases.append("▁Move", start: 0.16, end: 0.4)
        phrases.append("▁th", start: 0.4, end: 0.48)
        phrases.append("is", start: 0.48, end: 0.56)
        phrases.append(".", start: 0.56, end: 0.64)
        phrases.append("▁Here", start: 0.72, end: 1)
        phrases.append("▁Now", start: 2, end: 2.32)
        #expect(phrases.finish() == [
            SpeechSegment(start: 0.16, end: 0.64, text: "Move this."),
            SpeechSegment(start: 0.72, end: 1, text: "Here"),
            SpeechSegment(start: 2, end: 2.32, text: "Now"),
        ])
    }

    @Test func longPhrasesBreakOnlyBetweenWords() {
        var phrases = LocalParakeet.Phrases()
        phrases.append("▁Move", start: 12, end: 15.7)
        phrases.append("▁but", start: 15.8, end: 16)
        phrases.append("ton", start: 16, end: 16.1)
        phrases.append("▁left", start: 16.2, end: 16.5)
        #expect(phrases.finish() == [
            SpeechSegment(start: 12, end: 16.1, text: "Move button"),
            SpeechSegment(start: 16.2, end: 16.5, text: "left"),
        ])
    }

    @Test func standaloneWordMarkersDoNotExtendSpeechOrCreateEmptySegments() {
        var phrases = LocalParakeet.Phrases()
        phrases.append("▁", start: 0, end: 0.08)
        phrases.append("Move", start: 0.08, end: 0.24)
        phrases.append("▁", start: 0.24, end: 0.32)
        phrases.append("it", start: 0.32, end: 0.4)
        phrases.append("▁", start: 0.8, end: 0.88)
        #expect(phrases.finish() == [SpeechSegment(start: 0.08, end: 0.4, text: "Move it")])
    }

    @Test func cancellationPrecedesFileAndModelAccess() async {
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await LocalParakeet.transcribe(audio: .temporaryDirectory, modelDirectory: .temporaryDirectory)
        }
        await #expect(throws: CancellationError.self) { try await task.value }
    }
}
