import Foundation
import Synchronization
import Testing

/// A microphone whose recording grows when the test says so.
private final class FakeMicrophone: Sendable {
    private let recorded: Mutex<[Float]>

    init(_ samples: [Float] = []) { recorded = Mutex(samples) }

    func record(_ samples: [Float]) { recorded.withLock { $0 += samples } }

    func samples(from index: Int) -> [Float] {
        recorded.withLock { index < $0.count ? Array($0[index...]) : [] }
    }
}

/// Answers every call with its number ("#0", "#1", …) and remembers the audio, so a final text
/// can be traced back to the exact samples it came from.
private final class FakeModel: Sendable {
    private let audio = Mutex<[[Float]]>([])

    var calls: [[Float]] { audio.withLock { $0 } }

    func transcribe(_ samples: [Float]) -> String {
        audio.withLock {
            $0.append(samples)
            return "#\($0.count - 1)"
        }
    }

    var callCount: Int { calls.count }
    var lengths: [Int] { calls.map(\.count) }

    /// Comparing here keeps a failing test from printing every sample.
    func heard(_ audio: [[Float]]) -> Bool { calls == audio }

    func audio(behind text: String) -> [[Float]] {
        text.split(separator: " ").map { calls[Int($0.dropFirst())!] }
    }
}

private final class Log: Sendable {
    private let entries = Mutex<[String]>([])
    var texts: [String] { entries.withLock { $0 } }
    func add(_ text: String) { entries.withLock { $0.append(text) } }
}

private extension [[Float]] {
    /// Put together again, these are exactly the given samples.
    func add(upTo audio: [Float]) -> Bool { flatMap(\.self) == audio }
    var seconds: [Double] { map { Double($0.count) / Double(SpeechSegmenter.sampleRate) } }
}

private struct ModelFailure: Error, Equatable {}

@Suite(.timeLimit(.minutes(1))) struct LiveTranscriberTests {
    private let microphone = FakeMicrophone()
    private let model = FakeModel()
    private let log = Log()

    private func transcriber(showsPreview: Bool, transcribe: LiveTranscriber.Transcribe? = nil) -> LiveTranscriber {
        LiveTranscriber(
            showsPreview: showsPreview,
            samples: { [microphone] in microphone.samples(from: $0) },
            transcribe: transcribe ?? { [model] samples, _ in model.transcribe(samples) },
            onText: { [log] in log.add($0) })
    }

    /// Plays audio in real order, giving the transcriber all the turns it wants after each bit.
    private func play(_ audio: [Float], to live: LiveTranscriber, every seconds: Double = 1) async throws {
        let size = TestAudio.seconds(seconds)
        for start in stride(from: 0, to: audio.count, by: size) {
            microphone.record(Array(audio[start ..< min(start + size, audio.count)]))
            while try await live.step() {}
        }
    }

    private func finish(_ live: LiveTranscriber) async throws -> String {
        await live.beginFinishing()
        return try await live.finish()
    }

    // MARK: Pieces

    @Test(arguments: [false, true]) func everySampleIsTranscribedExactlyOnce(showsPreview: Bool) async throws {
        let audio = TestAudio.speech(24, seed: 1) + TestAudio.pause(1, seed: 2) + TestAudio.speech(25, seed: 3)
            + TestAudio.pause(1, seed: 4) + TestAudio.speech(5.3, seed: 5)
        let live = transcriber(showsPreview: showsPreview)
        try await play(audio, to: live)
        let pieces = model.audio(behind: try await finish(live))

        let count = pieces.count
        try #require(count == 3)
        let isComplete = pieces.add(upTo: audio)
        #expect(isComplete)
        // The cuts are inside the pauses.
        let seconds = pieces.seconds
        #expect((24 ... 25).contains(seconds[0]))
        #expect((50 ... 51).contains(seconds[0] + seconds[1]))
    }

    @Test func nonStopSpeechIsCutWithoutLosingAnything() async throws {
        let audio = TestAudio.speech(65)
        let live = transcriber(showsPreview: false)
        try await play(audio, to: live)
        let pieces = model.audio(behind: try await finish(live))
        let count = pieces.count
        try #require(count == 3)
        let isComplete = pieces.add(upTo: audio)
        #expect(isComplete)
        let seconds = pieces.seconds
        #expect(seconds.allSatisfy { $0 <= SpeechSegmenter.maximumPiece })
    }

    @Test func withoutPreviewsShortRecordingsAreTranscribedOnlyAtTheEnd() async throws {
        let audio = TestAudio.speech(5)
        let live = transcriber(showsPreview: false)
        try await play(audio, to: live)
        #expect(model.callCount == 0)
        #expect(try await finish(live) == "#0")
        let heardAll = model.heard([audio])
        #expect(heardAll)
        #expect(log.texts.isEmpty)
    }

    /// The model was still loading, or the Mac was busy, while the user went on talking.
    @Test func aBacklogIsSplitIntoPiecesAModelCanTake() async throws {
        let audio = (0 ..< 7).flatMap { TestAudio.speech(9, seed: $0) + TestAudio.pause(1, seed: $0 + 50) }
        microphone.record(audio)
        let live = transcriber(showsPreview: false)
        let pieces = model.audio(behind: try await finish(live))
        let isComplete = pieces.add(upTo: audio)
        #expect(isComplete)
        let seconds = pieces.seconds
        #expect(seconds.allSatisfy { $0 <= 35 })
    }

    @Test func emptyTextsLeaveNoGaps() async throws {
        microphone.record(TestAudio.speech(25) + TestAudio.pause(1))
        let answers = Mutex(["  ", "\nhello "])
        let live = LiveTranscriber(
            showsPreview: false, samples: { [microphone] in microphone.samples(from: $0) },
            transcribe: { _, _ in answers.withLock { $0.removeFirst() } }, onText: { _ in })
        #expect(try await live.step())
        microphone.record(TestAudio.speech(2))
        #expect(try await finish(live) == "hello")
    }

    // MARK: Preview

    @Test func previewsGrowWithTheRecording() async throws {
        let live = transcriber(showsPreview: true)
        microphone.record(TestAudio.speech(0.7))
        #expect(try await !live.step())
        microphone.record(TestAudio.speech(0.1))
        #expect(try await live.step())
        // Nothing new, or too little of it.
        #expect(try await !live.step())
        microphone.record(TestAudio.speech(0.5))
        #expect(try await !live.step())
        microphone.record(TestAudio.speech(0.3))
        #expect(try await live.step())
        #expect(model.lengths == [0.8, 1.6].map(TestAudio.seconds))
        #expect(log.texts == ["#0", "#1"])
    }

    @Test func previewsFollowTheFinishedPieces() async throws {
        let live = transcriber(showsPreview: true)
        microphone.record(TestAudio.speech(25) + TestAudio.pause(1))
        #expect(try await live.step())
        microphone.record(TestAudio.speech(2))
        #expect(try await live.step())
        #expect(log.texts == ["#0", "#0 #1"])
        // Only what comes after the first piece.
        #expect(model.lengths.reduce(0, +) == TestAudio.seconds(28))
    }

    @Test func aPreviewIsReusedWhenNothingWasSaidAfterIt() async throws {
        let live = transcriber(showsPreview: true)
        microphone.record(TestAudio.speech(4) + TestAudio.pause(0.5))
        #expect(try await live.step())
        microphone.record(TestAudio.pause(0.6, seed: 9))
        #expect(try await finish(live) == "#0")
        #expect(model.callCount == 1)
    }

    @Test func aPreviewIsNotReusedWhenMoreWasSaid() async throws {
        let live = transcriber(showsPreview: true)
        let start = TestAudio.speech(4) + TestAudio.pause(0.5), end = TestAudio.speech(0.4)
        microphone.record(start)
        #expect(try await live.step())
        microphone.record(end)
        #expect(try await finish(live) == "#1")
        #expect(model.callCount == 2)
        let isComplete = model.audio(behind: "#1").add(upTo: start + end)
        #expect(isComplete)
    }

    @Test func aSoftLastWordAfterThePreviewIsNotLost() async throws {
        let live = transcriber(showsPreview: true)
        microphone.record(TestAudio.speech(4.2))
        #expect(try await live.step())
        microphone.record(TestAudio.speech(0.5, level: -36, rhythm: 0.5))
        #expect(try await finish(live) == "#1")
    }

    @Test func aPreviewFromBeforeACutIsNotReused() async throws {
        let live = transcriber(showsPreview: true)
        microphone.record(TestAudio.speech(24.4) + TestAudio.pause(0.4))
        #expect(try await live.step())
        microphone.record(TestAudio.pause(0.6, seed: 9))
        #expect(try await live.step())
        #expect(log.texts == ["#0", "#1"])
        let words = try await finish(live).split(separator: " ")
        #expect(words.first == "#1" && !words.contains("#0"))
    }

    // MARK: Silence

    @Test(arguments: [false, true]) func silenceIsNeverTranscribed(showsPreview: Bool) async throws {
        let live = transcriber(showsPreview: showsPreview)
        try await play(TestAudio.silence(20) + TestAudio.pause(20, level: -80), to: live)
        #expect(try await finish(live) == "")
        #expect(model.callCount == 0)
    }

    /// Models invent sentences when they get silence.
    @Test func aLongSilentBacklogIsNeverTranscribed() async throws {
        microphone.record(TestAudio.silence(40))
        #expect(try await finish(transcriber(showsPreview: false)) == "")
        #expect(model.callCount == 0)
    }

    /// The usual way to end a long dictation: stop talking, then press the shortcut. The piece was
    /// cut in the middle of that pause, and what's left is only the noise of the room.
    @Test func roomNoiseAfterTheLastPieceIsNotTranscribed() async throws {
        microphone.record(TestAudio.speech(25) + TestAudio.pause(1))
        let live = transcriber(showsPreview: false)
        #expect(try await live.step())
        #expect(try await finish(live) == "#0")
    }

    /// Long enough for a preview of nothing but the room, and then for a whole piece of it.
    @Test(arguments: [2.0, 33], [false, true])
    func roomNoiseInALongPauseIsNotTranscribed(pause: Double, showsPreview: Bool) async throws {
        let live = transcriber(showsPreview: showsPreview)
        microphone.record(TestAudio.speech(25) + TestAudio.pause(1))
        #expect(try await live.step())
        try await play(TestAudio.pause(pause, seed: 9), to: live)
        #expect(try await finish(live) == "#0")
        #expect(model.callCount == 1)
    }

    @Test func aSoftLastWordAfterTheLastPieceIsNotLost() async throws {
        microphone.record(TestAudio.speech(25) + TestAudio.pause(1))
        let live = transcriber(showsPreview: false)
        #expect(try await live.step())
        microphone.record(TestAudio.speech(0.5, level: -36, rhythm: 0.5))
        #expect(try await finish(live) == "#0 #1")
    }

    @Test func anAccidentalDoubleTapGivesNoText() async throws {
        microphone.record(TestAudio.pause(0.3, level: -50))
        #expect(try await finish(transcriber(showsPreview: false)) == "")
        #expect(model.callCount == 0)
    }

    @Test func tellsTheModelWhereAPieceBegins() async throws {
        let starts = Mutex<[Int]>([])
        microphone.record(TestAudio.speech(25) + TestAudio.pause(1) + TestAudio.speech(2))
        let live = transcriber(showsPreview: false) { _, start in
            starts.withLock { $0.append(start) }
            return "text"
        }
        #expect(try await live.step())
        _ = try await finish(live)
        let found = starts.withLock { $0 }
        #expect(found.count == 2 && found[0] == 0 && found[1] > TestAudio.seconds(25))
    }

    @Test func anEmptyRecordingGivesNoText() async throws {
        #expect(try await finish(transcriber(showsPreview: true)) == "")
        #expect(model.callCount == 0)
    }

    // MARK: Finishing and errors

    @Test func finishingDropsARunningPreview() async throws {
        let (started, signal) = AsyncStream.makeStream(of: Void.self)
        let isFirst = Atomic(true)
        let audio = TestAudio.speech(3)
        microphone.record(audio)
        let live = transcriber(showsPreview: true) { [model] samples, _ in
            if isFirst.exchange(false, ordering: .relaxed) {
                signal.yield()
                try await Task.sleep(for: .seconds(600))
            }
            return model.transcribe(samples)
        }
        let running = Task { await live.run() }
        for await _ in started { break }
        await live.beginFinishing()
        await running.value
        #expect(try await live.finish() == "#0")
        let heardAll = model.heard([audio])
        #expect(heardAll)
        #expect(log.texts.isEmpty)
    }

    /// The real model can't stop in the middle of its work, so the preview may still arrive.
    @Test func aPreviewThatCompletesWhileFinishingIsUsed() async throws {
        let (started, signal) = AsyncStream.makeStream(of: Void.self)
        let (released, release) = AsyncStream.makeStream(of: Void.self)
        microphone.record(TestAudio.speech(3) + TestAudio.pause(0.5))
        let live = transcriber(showsPreview: true) { [model] samples, _ in
            signal.yield()
            // A new task, because a cancelled one wouldn't wait.
            await Task.detached { for await _ in released { break } }.value
            return model.transcribe(samples)
        }
        let running = Task { await live.run() }
        for await _ in started { break }
        await live.beginFinishing()
        release.yield()
        await running.value
        #expect(try await live.finish() == "#0")
        #expect(model.callCount == 1)
    }

    @Test func finishingKeepsAPieceInProgress() async throws {
        let (started, signal) = AsyncStream.makeStream(of: Void.self)
        let (released, release) = AsyncStream.makeStream(of: Void.self)
        let audio = TestAudio.speech(25) + TestAudio.pause(1) + TestAudio.speech(2)
        microphone.record(audio)
        let live = transcriber(showsPreview: true) { [model] samples, _ in
            signal.yield()
            for await _ in released { break }
            return model.transcribe(samples)
        }
        let running = Task { await live.run() }
        for await _ in started { break }
        await live.beginFinishing()
        release.finish()
        await running.value
        let pieces = model.audio(behind: try await live.finish())
        let isComplete = pieces.add(upTo: audio)
        #expect(isComplete)
    }

    @Test func runReturnsWhenThereIsNothingToDo() async {
        let live = transcriber(showsPreview: true)
        let running = Task { await live.run() }
        await live.beginFinishing()
        await running.value
    }

    /// Short for an error in a preview, long for one in a piece.
    @Test(arguments: [3.0, 26]) func aFailedStepIsTriedAgain(duration: Double) async throws {
        let (succeeded, signal) = AsyncStream.makeStream(of: Void.self)
        let fails = Atomic(true)
        let audio = TestAudio.speech(duration - 1) + TestAudio.pause(1)
        microphone.record(audio)
        let live = transcriber(showsPreview: true) { [model] samples, _ in
            if fails.exchange(false, ordering: .relaxed) { throw ModelFailure() }
            signal.yield()
            return model.transcribe(samples)
        }
        let running = Task { await live.run() }
        for await _ in succeeded { break }
        await live.beginFinishing()
        await running.value
        #expect(try await live.finish() == "#0")
        let heard = model.audio(behind: "#0")[0]
        // All of the speech. The rest of the pause may be left out.
        let isStart = heard.count >= TestAudio.seconds(duration - 1) && audio.starts(with: heard)
        #expect(isStart)
    }

    @Test func errorsInTheLastPieceReachTheCaller() async throws {
        microphone.record(TestAudio.speech(3))
        let live = transcriber(showsPreview: false) { _, _ in throw ModelFailure() }
        await #expect(throws: ModelFailure()) { try await finish(live) }
    }

    @Test func aFailedPieceIsNotLost() async throws {
        let audio = TestAudio.speech(25) + TestAudio.pause(1)
        microphone.record(audio)
        let fails = Atomic(true)
        let live = transcriber(showsPreview: false) { [model] samples, _ in
            if fails.exchange(false, ordering: .relaxed) { throw ModelFailure() }
            return model.transcribe(samples)
        }
        await #expect(throws: ModelFailure()) { try await live.step() }
        let pieces = model.audio(behind: try await finish(live))
        let isComplete = pieces.add(upTo: audio)
        #expect(isComplete)
    }

    @Test func cancellingStopsTheLoop() async {
        let live = transcriber(showsPreview: true)
        let running = Task { await live.run() }
        running.cancel()
        await running.value
    }

    @Test func cancellingStopsARunningPreview() async {
        let (started, signal) = AsyncStream.makeStream(of: Void.self)
        microphone.record(TestAudio.speech(3))
        let live = transcriber(showsPreview: true) { _, _ in
            signal.yield()
            try await Task.sleep(for: .seconds(600))
            return "too late"
        }
        let running = Task { await live.run() }
        for await _ in started { break }
        running.cancel()
        await running.value
        #expect(log.texts.isEmpty)
    }

    @Test func cancellingTheFinalTextThrows() async {
        let (started, signal) = AsyncStream.makeStream(of: Void.self)
        microphone.record(TestAudio.speech(3))
        let live = transcriber(showsPreview: false) { _, _ in
            signal.yield()
            try await Task.sleep(for: .seconds(600))
            return "too late"
        }
        let finishing = Task { try await live.finish() }
        for await _ in started { break }
        finishing.cancel()
        await #expect(throws: CancellationError.self) { try await finishing.value }
    }
}
