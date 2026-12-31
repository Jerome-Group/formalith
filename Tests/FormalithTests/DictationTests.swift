import AVFoundation
import Speech
import XCTest
@testable import Formalith

final class DictationTests: XCTestCase {
    func testCleanupKeepsMathematicalSymbolsCorrectionsAndNegation() {
        let spoken = "Um,  x is NOT X ,  and 3.14 is not 3.15. Uh, no, keep $x - y$."
        XCTAssertEqual(Transcript.clean(spoken), spoken)
        XCTAssertEqual(Transcript.clean("Um,  x is NOT X ,  and 3.14 is not 3.15. Uh, no, keep x - y."),
                       "x is NOT X, and 3.14 is not 3.15. no, keep x - y.")
        XCTAssertEqual(Transcript.clean("um is a unit, U and M are variables. A, B, B, C."),
                       "um is a unit, U and M are variables. A, B, B, C.")
        XCTAssertEqual(Transcript.clean("like  a  group,  I mean a ring ?"), "like a group, I mean a ring?")
        XCTAssertEqual(Transcript.clean(#"Let \alpha = -1.  For x  apply \mu."#), #"Let \alpha = -1.  For x  apply \mu."#)
        let example = String(repeating: "The sign does not change here. ", count: 15)
        let cleaned = Transcript.clean(example)
        XCTAssertTrue(cleaned.contains(".\n\n"))
        XCTAssertEqual(cleaned.split(whereSeparator: \.isWhitespace), example.split(whereSeparator: \.isWhitespace))
        XCTAssertEqual(Transcript.clean(cleaned), cleaned)
    }

    func testLocalPunctuationCanOnlySuggestSentenceBreaks() {
        let words = "let x be a vector in X I only want a hint can you explain this step"
        let proposed = "Let X be a vector in x? I only want a hint. Can you explain this step?"
        XCTAssertTrue(Transcript.needsSentenceBreaks(words))
        XCTAssertEqual(Transcript.applyingBreaks(proposed, to: words), "Let x be a vector in X. I only want a hint. Can you explain this step?")
        for change in ["only ", "a hint.", "X ", "this "] {
            XCTAssertTrue(proposed.contains(change))
            XCTAssertNil(Transcript.applyingBreaks(proposed.replacingOccurrences(of: change, with: ""), to: words))
        }
        XCTAssertNil(Transcript.applyingBreaks("orange", to: words))
        XCTAssertNil(Transcript.applyingBreaks(proposed + " A solution follows.", to: words))
        XCTAssertNil(Transcript.applyingBreaks(proposed.replacingOccurrences(of: "only", with: "never"), to: words))
        let negation = "we do not know the eigenvalues yet can you give me the first hint"
        XCTAssertNil(Transcript.applyingBreaks("We do not. Know the eigenvalues yet. Can you give me the first hint?", to: negation))
        let question = "what does the author do here I do not want the whole answer"
        XCTAssertEqual(Transcript.applyingBreaks("What does the author do here? I do not want the whole answer?", to: question),
                       "What does the author do here? I do not want the whole answer.")
        for text in ["x plus one", words + " $x$", "V2 " + words, "3.14 " + words, "X = x " + words,
                     words + "\n" + question, words + ". " + question, words + " <tag>"] {
            XCTAssertFalse(Transcript.needsSentenceBreaks(text))
            XCTAssertNil(Transcript.applyingBreaks(text, to: text))
        }
    }

    func testOnlyLatestPartialIsShownAndInsertionPreservesExistingDraft() {
        var value = Transcript()
        value.receive("I want the", final: false)
        value.receive("I want two", final: false)
        value.receive("I want two examples.", final: true)
        value.receive(" Not for", final: false)
        value.receive(" Not four.", final: true)
        XCTAssertEqual(value.raw, "I want two examples. Not four.")
        XCTAssertEqual(Transcript.inserting(value.raw, into: "Already written."), "Already written.\n" + value.raw)
        XCTAssertEqual(Transcript.inserting("  text ", into: "Keep "), "Keep text")
        XCTAssertEqual(Transcript.inserting(" ", into: "Keep"), "Keep")
    }

    @MainActor func testInstalledRecognizerOnSyntheticFileAndStreamingBuffers() async throws {
        guard let name = ProcessInfo.processInfo.environment["FORMALITH_SPEECH_FIXTURE"],
              #available(macOS 26, *), SpeechTranscriber.isAvailable,
              let locale = await SpeechTranscriber.supportedLocale(equivalentTo: .current),
              await SpeechTranscriber.installedLocales.contains(where: { $0.identifier == locale.identifier }) else {
            throw XCTSkip("Run the opt-in English speech fixture on a Mac with a local model.")
        }
        let file = URL(fileURLWithPath: name)
        let session = DictationSession()
        session.start(file: file)
        defer { session.cancel() }
        let deadline = ContinuousClock.now + .seconds(35)
        while session.busy && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(35)) }
        XCTAssertEqual(session.phase, .ready, session.message)
        checkResult(session.raw)
        session.start(file: file)
        session.cancel()
        try await Task.sleep(for: .milliseconds(150))
        XCTAssertEqual(session.raw, "")
        let transcriber = SpeechTranscriber(locale: locale, preset: .progressiveTranscription)
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        let compatible = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber])
        let format = try XCTUnwrap(compatible)
        let (audio, stream) = AsyncThrowingStream<AnalyzerInput, Error>.makeStream()
        let converter = VoiceConverter(format: format, continuation: stream)
        let recording = try AVAudioFile(forReading: file)
        let capture = Task {
            var words = Transcript()
            for try await fragment in transcriber.results {
                words.receive(String(fragment.text.characters), final: fragment.isFinal)
            }
            return words.raw
        }
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: recording.processingFormat, frameCapacity: 2048))
        while recording.framePosition < recording.length {
            try recording.read(into: buffer)
            converter.receive(buffer)
        }
        stream.finish()
        let end = try await analyzer.analyzeSequence(audio)
        try await analyzer.finalizeAndFinish(through: XCTUnwrap(end))
        let text = try await capture.value
        checkResult(text)
    }

    private func checkResult(_ value: String) {
        let lower = value.lowercased()
        XCTAssertTrue(lower.contains("orbit map"), value)
        XCTAssertTrue(lower.contains("proof short"), value)
        XCTAssertEqual(lower.components(separatedBy: "orbit map").count, 2, value)
    }
}
