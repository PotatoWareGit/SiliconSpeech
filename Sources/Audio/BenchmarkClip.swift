import AVFoundation
import os

/// A few seconds of speech made by the system voice, so every Mac measures the same work
/// and no recording has to ship with the app.
enum BenchmarkClip {
    private static let text = """
        The old lighthouse keeper climbed the stairs every evening to light the lamp. From the top he \
        could see the whole harbor, the fishing boats coming home, and the first stars over the water.
        """

    private final class Recorder: NSObject, AVSpeechSynthesizerDelegate, Sendable {
        struct State {
            var samples: [Float] = []
            var sampleRate = 22_050.0
            var continuation: CheckedContinuation<Void, Never>?
        }

        let state = OSAllocatedUnfairLock(initialState: State())

        func add(_ buffer: AVAudioBuffer) {
            guard let buffer = buffer as? AVAudioPCMBuffer, buffer.frameLength > 0 else { return }
            let count = Int(buffer.frameLength), rate = buffer.format.sampleRate
            let new: [Float] = if let data = buffer.floatChannelData {
                Array(UnsafeBufferPointer(start: data[0], count: count))
            } else if let data = buffer.int16ChannelData {
                UnsafeBufferPointer(start: data[0], count: count).map { Float($0) / 32768 }
            } else {
                []
            }
            state.withLock {
                $0.samples += new
                $0.sampleRate = rate
            }
        }

        func finish() {
            state.withLock { state in
                defer { state.continuation = nil }
                return state.continuation
            }?.resume()
        }

        // The last buffer isn't marked in any way, so these are the only sign of the end.
        func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) { finish() }
        func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) { finish() }
    }

    @MainActor static func samples() async -> [Float] {
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(language: "en-US")
        let synthesizer = AVSpeechSynthesizer()
        let recorder = Recorder()
        synthesizer.delegate = recorder
        // In case the system voice never answers.
        let timeout = Task {
            try await Task.sleep(for: .seconds(20))
            recorder.finish()
        }
        await withCheckedContinuation { continuation in
            recorder.state.withLock { $0.continuation = continuation }
            synthesizer.write(utterance) { recorder.add($0) }
        }
        timeout.cancel()
        return recorder.state.withLock { resample($0.samples, from: $0.sampleRate) }
    }

    /// Linear interpolation is enough for a speed test.
    private static func resample(_ input: [Float], from rate: Double) -> [Float] {
        let step = rate / Double(SpeechSegmenter.sampleRate)
        return (0 ..< Int(Double(input.count) / step)).map { index in
            let position = Double(index) * step
            let left = Int(position), right = min(left + 1, input.count - 1)
            return input[left] + (input[right] - input[left]) * Float(position - Double(left))
        }
    }
}
