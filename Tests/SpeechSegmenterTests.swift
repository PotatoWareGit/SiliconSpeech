import Foundation
import Testing

@Suite struct SpeechSegmenterTests {
    private func cutSeconds(_ samples: [Float]) -> Double? {
        SpeechSegmenter.cutPoint(in: samples).map { Double($0) / Double(SpeechSegmenter.sampleRate) }
    }

    // MARK: Loudness

    @Test func measuresLoudness() {
        #expect(SpeechSegmenter.decibels([]) == -120)
        #expect(SpeechSegmenter.decibels([0, 0, 0]) == -120)
        #expect(abs(SpeechSegmenter.decibels([1, -1, 1, -1])) < 0.01)
        #expect(abs(SpeechSegmenter.decibels([0.1, -0.1]) + 20) < 0.01)
    }

    @Test func includesTheLastPartialFrame() {
        #expect(SpeechSegmenter.levels(of: []).isEmpty)
        #expect(SpeechSegmenter.levels(of: [Float](repeating: 0.1, count: 480)).count == 1)
        #expect(SpeechSegmenter.levels(of: [Float](repeating: 0.1, count: 481)).count == 2)
    }

    @Test func tellsSoundFromSilence() {
        #expect(!SpeechSegmenter.containsSound([]))
        #expect(!SpeechSegmenter.containsSound(TestAudio.silence(1)))
        #expect(!SpeechSegmenter.containsSound(TestAudio.pause(1, level: -75)))
        #expect(SpeechSegmenter.containsSound(TestAudio.silence(1) + TestAudio.speech(0.3, level: -50) + TestAudio.silence(1)))
    }

    // MARK: Cutting at pauses

    @Test func keepsListeningToShortRecordings() {
        #expect(SpeechSegmenter.cutPoint(in: []) == nil)
        #expect(SpeechSegmenter.cutPoint(in: TestAudio.speech(22) + TestAudio.pause(2)) == nil)
    }

    @Test(arguments: [-18, -40] as [Float])
    func cutsInsideThePause(level: Float) throws {
        // A quiet microphone records both the voice and the room at a lower level.
        let samples = TestAudio.speech(10, level: level) + TestAudio.pause(1, level: level - 30)
            + TestAudio.speech(15, level: level)
        let cut = try #require(cutSeconds(samples))
        #expect((10.1 ... 10.9).contains(cut))
    }

    @Test func worksInANoisyRoom() throws {
        let samples = TestAudio.speech(10, level: -15) + TestAudio.pause(1, level: -38) + TestAudio.speech(15, level: -15)
        let cut = try #require(cutSeconds(samples))
        #expect((10.1 ... 10.9).contains(cut))
    }

    @Test func picksTheLongestPause() throws {
        let samples = TestAudio.speech(12) + TestAudio.pause(1.5) + TestAudio.speech(9) + TestAudio.pause(0.8) + TestAudio.speech(3)
        let cut = try #require(cutSeconds(samples))
        #expect((12.1 ... 13.4).contains(cut))
    }

    @Test func cutsInAPauseThatIsStillGoingOn() throws {
        let cut = try #require(cutSeconds(TestAudio.speech(24.5) + TestAudio.pause(1)))
        #expect((24.6 ... 25.4).contains(cut))
    }

    @Test func ignoresBreathsBetweenWords() {
        let samples = TestAudio.speech(10) + TestAudio.pause(0.3) + TestAudio.speech(9) + TestAudio.pause(0.3) + TestAudio.speech(7)
        #expect(SpeechSegmenter.cutPoint(in: samples) == nil)
    }

    @Test func ignoresAPauseNearTheStart() {
        // Cutting there would leave a piece too short to transcribe well.
        #expect(SpeechSegmenter.cutPoint(in: TestAudio.speech(4) + TestAudio.pause(1) + TestAudio.speech(21)) == nil)
    }

    @Test func cutsSilence() throws {
        let samples = TestAudio.silence(26)
        let cut = try #require(SpeechSegmenter.cutPoint(in: samples))
        #expect(cut > 0 && cut < samples.count)
    }

    // MARK: No pauses

    @Test func waitsForAPauseUntilTheMaximum() {
        #expect(SpeechSegmenter.cutPoint(in: TestAudio.speech(29.5)) == nil)
    }

    @Test(arguments: [30, 30.5, 33]) func cutsNonStopSpeechNearTheEnd(duration: Double) throws {
        let cut = try #require(cutSeconds(TestAudio.speech(duration)))
        #expect(cut >= SpeechSegmenter.maximumPiece - 5.1)
        #expect(cut < duration)
    }

    @Test func cutsNonStopSpeechAtItsQuietestMoment() throws {
        let samples = TestAudio.speech(27) + TestAudio.pause(0.2) + TestAudio.speech(3.5)
        let cut = try #require(cutSeconds(samples))
        #expect((27 ... 27.2).contains(cut))
    }

    /// A slow model, or one that is still loading, leaves a backlog. The models take 35 s at most.
    @Test func neverCutsOffMoreThanAModelCanTake() throws {
        let sentence = TestAudio.speech(9) + TestAudio.pause(1)
        let withPauses = try #require(cutSeconds((0 ..< 6).flatMap { _ in sentence }))
        #expect((9 ... 30).contains(withPauses))
        let nonStop = try #require(cutSeconds(TestAudio.speech(60)))
        #expect((24.9 ... 30).contains(nonStop))
    }

    // MARK: Quiet endings

    @Test func learnsTheRoomLevelFromPauses() {
        let level = SpeechSegmenter.roomLevel(TestAudio.speech(4) + TestAudio.pause(0.5, level: -56))
        #expect((-56 ... -48).contains(level))
        // A muted microphone, and someone who never pauses.
        #expect(SpeechSegmenter.roomLevel(TestAudio.silence(1)) == -65)
        #expect(SpeechSegmenter.roomLevel(TestAudio.speech(4, level: -10, rhythm: 0.3)) == -45)
    }

    @Test func judgesSoundByAKnownRoomLevel() {
        let room = TestAudio.pause(0.5, level: -56)
        let isRoomQuiet = SpeechSegmenter.isQuiet(room, roomLevel: -50)
        let isQuietAboveLevel = SpeechSegmenter.isQuiet(room, roomLevel: -60)
        let isWordQuiet = SpeechSegmenter.isQuiet(room + TestAudio.speech(0.2, level: -36), roomLevel: -50)
        #expect(isRoomQuiet)
        #expect(!isQuietAboveLevel)
        #expect(!isWordQuiet)
        #expect(SpeechSegmenter.isQuiet([], roomLevel: -50))
    }

    @Test func recognizesAQuietEnding() {
        // A whole number of 30 ms frames, so none of them is half speech and half pause.
        let spoken = TestAudio.speech(4.2)
        let samples = spoken + TestAudio.pause(1)
        #expect(SpeechSegmenter.isQuiet(samples, from: spoken.count))
        #expect(!SpeechSegmenter.isQuiet(samples, from: spoken.count - TestAudio.seconds(0.5)))
        #expect(SpeechSegmenter.isQuiet(samples, from: samples.count))
        #expect(SpeechSegmenter.isQuiet(samples, from: samples.count + 100))
    }

    @Test func noticesAShortWordInTheEnding() {
        let start = TestAudio.speech(4) + TestAudio.pause(0.5)
        let samples = start + TestAudio.pause(0.3) + TestAudio.speech(0.2, level: -30) + TestAudio.pause(0.3)
        let isQuiet = SpeechSegmenter.isQuiet(samples, from: start.count)
        #expect(!isQuiet)
    }

    /// People trail off. With hardly any pauses in the recording, the soft words are its quietest
    /// part, but they are far above the silence of a room and still have to be transcribed.
    @Test(arguments: [0, 0.3]) func softSpeechAtTheEndIsNotAPause(breath: Double) {
        let start = TestAudio.speech(4.2) + TestAudio.pause(breath) + TestAudio.speech(4.2)
        let samples = start + TestAudio.speech(0.5, level: -36, rhythm: 0.5)
        let isQuiet = SpeechSegmenter.isQuiet(samples, from: start.count)
        #expect(!isQuiet)
    }
}
