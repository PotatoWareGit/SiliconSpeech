import Foundation

/// Finds pauses in a recording, so long dictations can be transcribed in pieces while the user
/// is still talking.
enum SpeechSegmenter {
    static let sampleRate = 16_000
    private static let frame = sampleRate * 30 / 1000

    /// Below this nothing was said: the microphone is muted or its level is at zero.
    private static let silenceFloor: Float = -65

    /// Every cut costs the model context, so most dictations stay in one piece.
    static let minimumPiece = 25.0
    /// The models take at most 35 s at once, so longer speech has to be cut before that.
    static let maximumPiece = 30.0
    private static let pause = 0.6

    /// The sample at which to cut off a finished piece, or `nil` to keep listening.
    static func cutPoint(in recording: [Float]) -> Int? {
        // After a slow model load there can be more waiting than fits in one piece.
        let samples = Array(recording.prefix(Int(maximumPiece) * sampleRate))
        let seconds = Double(samples.count) / Double(sampleRate)
        guard seconds >= minimumPiece else { return nil }
        let levels = self.levels(of: samples)
        let quiet = quietLevel(levels)
        let needed = Int(pause / 0.03)
        let earliest = Int(8 / 0.03)

        // The longest pause is the most likely end of a sentence.
        var best: (length: Int, middle: Int)?
        var end = levels.count
        while end > earliest {
            guard levels[end - 1] < quiet else { end -= 1; continue }
            var start = end - 1
            while start > earliest, levels[start - 1] < quiet { start -= 1 }
            if end - start >= needed, end - start > best?.length ?? 0 {
                best = (end - start, (start + end) / 2)
            }
            end = start
        }
        if let best { return best.middle * frame }
        guard seconds >= maximumPiece else { return nil }

        // No pause at all: cut at the quietest moment of the last five seconds.
        let window = 4
        let from = max(0, levels.count - Int(5 / 0.03))
        let quietest = (from ..< levels.count - window).min {
            levels[$0 ..< $0 + window].reduce(0, +) < levels[$1 ..< $1 + window].reduce(0, +)
        }
        return quietest.map { ($0 + window / 2) * frame }
    }

    static func containsSound(_ samples: [Float]) -> Bool {
        levels(of: samples).contains { $0 > silenceFloor }
    }

    /// How loud the room itself can be, going by the quietest moment of a recording. Someone
    /// who never pauses has no such moment, so soft speech is kept out with an upper limit.
    static func roomLevel(_ samples: [Float]) -> Float {
        // Exact zeros come from a device starting up, not from a room.
        guard let quietest = levels(of: samples).lazy.filter({ $0 > -100 }).min() else { return silenceFloor }
        return min(-45, max(silenceFloor, quietest + 6))
    }

    /// Whether nothing was said from `index` on. A mumbled last word counts as speech.
    static func isQuiet(_ samples: [Float], from index: Int = 0, roomLevel: Float? = nil) -> Bool {
        guard index < samples.count else { return true }
        let limit = roomLevel ?? self.roomLevel(samples)
        return levels(of: samples)[(index / frame)...].allSatisfy { $0 < limit }
    }

    /// Loudness of each 30 ms in dB below full scale.
    static func levels(of samples: [Float]) -> [Float] {
        stride(from: 0, to: samples.count, by: frame).map { start in
            decibels(samples[start ..< min(start + frame, samples.count)])
        }
    }

    static func decibels(_ samples: ArraySlice<Float>) -> Float {
        guard !samples.isEmpty else { return -120 }
        let power = samples.reduce(Float(0)) { $0 + $1 * $1 } / Float(samples.count)
        return max(-120, 10 * log10(power + 1e-12))
    }

    /// Frames quieter than this are pauses. It sits between the room's noise and the voice,
    /// so it works for a quiet microphone as well as a loud one.
    private static func quietLevel(_ levels: [Float]) -> Float {
        guard !levels.isEmpty else { return silenceFloor }
        let sorted = levels.sorted()
        let noise = sorted[sorted.count / 20]
        let voice = sorted[sorted.count * 9 / 10]
        return max(silenceFloor, min(noise + 10, noise + (voice - noise) * 0.35))
    }
}
