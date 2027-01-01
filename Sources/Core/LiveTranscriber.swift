import Foundation

/// Transcribes one dictation. While the user talks it finishes pieces that end in a pause and
/// can show a preview of the rest, so at the end only the last piece is left to do.
actor LiveTranscriber {
    /// Turns audio into text. The number is where in the recording the audio begins.
    typealias Transcribe = @Sendable ([Float], Int) async throws -> String
    /// All samples recorded from the given index on.
    typealias Samples = @Sendable (Int) -> [Float]

    private let samples: Samples
    private let transcribe: Transcribe
    private let showsPreview: Bool
    private let onText: @Sendable (String) -> Void

    private var pieces: [String] = []
    /// Everything before this sample is in `pieces`.
    private var committed = 0
    /// Learned from the finished pieces, to recognize a rest without speech.
    private var roomLevel: Float?
    private var preview: (text: String, end: Int)?
    private var previewTask: Task<String, Error>?
    private var isFinishing = false

    /// The least new audio that makes another preview worthwhile.
    private static let previewStep = SpeechSegmenter.sampleRate * 8 / 10
    private static let shortestDictation = SpeechSegmenter.sampleRate * 4 / 10

    init(showsPreview: Bool, samples: @escaping Samples, transcribe: @escaping Transcribe,
         onText: @escaping @Sendable (String) -> Void) {
        self.showsPreview = showsPreview
        self.samples = samples
        self.transcribe = transcribe
        self.onText = onText
    }

    /// Runs until `beginFinishing()` is called or the task is cancelled. Errors aren't fatal
    /// here: the audio is still there, and `finish()` tries again.
    func run() async {
        while !isFinishing, !Task.isCancelled {
            do {
                if try await !step() { try await Task.sleep(for: .milliseconds(150)) }
            } catch {
                // Wait a second before the next try, but not when the user has just stopped.
                for _ in 0 ..< 10 where !isFinishing { try? await Task.sleep(for: .milliseconds(100)) }
            }
        }
    }

    /// Does one piece of work, or returns false if there isn't enough new audio yet.
    func step() async throws -> Bool {
        let pending = samples(committed)
        if let cut = SpeechSegmenter.cutPoint(in: pending) {
            try await commit(Array(pending[..<cut]))
            onText(TextProcessor.join(pieces))
            return true
        }
        let end = committed + pending.count
        // A longer preview takes longer to make, so make fewer of them and keep the Mac cool.
        let newAudio = max(Self.previewStep, pending.count / 10)
        guard showsPreview, !isFinishing, end - (preview?.end ?? committed) >= newAudio,
              isWorthTranscribing(pending) else { return false }
        let transcribe = self.transcribe, start = committed
        let task = Task { try await transcribe(pending, start) }
        previewTask = task
        defer { previewTask = nil }
        do {
            let text = try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
            preview = (text, end)
            onText(TextProcessor.join(pieces + [text]))
        } catch is CancellationError where isFinishing {
            // `finish()` stopped the preview to get to the final text sooner.
        }
        return true
    }

    /// Models can make up words when all they get is the noise of a room.
    private func isWorthTranscribing(_ audio: [Float]) -> Bool {
        guard SpeechSegmenter.containsSound(audio) else { return false }
        return roomLevel.map { !SpeechSegmenter.isQuiet(audio, roomLevel: $0) } ?? true
    }

    private func commit(_ piece: [Float]) async throws {
        pieces.append(isWorthTranscribing(piece) ? try await transcribe(piece, committed) : "")
        committed += piece.count
        roomLevel = SpeechSegmenter.roomLevel(piece)
        preview = nil
    }

    /// Stops the loop and drops an unfinished preview. Call it as soon as the user stops.
    func beginFinishing() {
        isFinishing = true
        previewTask?.cancel()
    }

    /// The final text. Call it after `run()` has returned and the recording is complete.
    func finish() async throws -> String {
        while true {
            let pending = samples(committed)
            guard let cut = SpeechSegmenter.cutPoint(in: pending),
                  Double(pending.count) / Double(SpeechSegmenter.sampleRate) > SpeechSegmenter.maximumPiece
            else { break }
            try await commit(Array(pending[..<cut]))
        }
        let rest = samples(committed)
        // An accidental double tap. The model would make up a word for the noise.
        if committed == 0, rest.count < Self.shortestDictation { return "" }
        if let preview, SpeechSegmenter.isQuiet(rest, from: preview.end - committed) {
            pieces.append(preview.text)
        } else if isWorthTranscribing(rest) {
            pieces.append(try await transcribe(rest, committed))
        }
        return TextProcessor.join(pieces)
    }
}
