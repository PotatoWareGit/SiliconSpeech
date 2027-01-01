import Foundation

/// Repeatable synthetic recordings. Speech is a tone with noise and a syllable rhythm on top;
/// a pause is faint noise, like a quiet room.
enum TestAudio {
    static func seconds(_ seconds: Double) -> Int { Int((seconds * Double(SpeechSegmenter.sampleRate)).rounded()) }

    /// `rhythm` is how far the voice drops between syllables, from 0 (a steady hum) to 1 (silence).
    static func speech(_ duration: Double, level: Float = -18, rhythm: Float = 0.9, seed: UInt64 = 1) -> [Float] {
        var random = SeededGenerator(state: seed)
        let amplitude = pow(10, level / 20) * 2
        return (0 ..< seconds(duration)).map { index in
            let time = Double(index) / Double(SpeechSegmenter.sampleRate)
            let syllables = 1 - rhythm / 2 + rhythm / 2 * Float(sin(2 * .pi * 4 * time))
            let tone = Float(sin(2 * .pi * 180 * time))
            return amplitude * syllables * tone * Float.random(in: 0.5 ... 1, using: &random)
        }
    }

    static func pause(_ duration: Double, level: Float = -62, seed: UInt64 = 2) -> [Float] {
        var random = SeededGenerator(state: seed)
        // Uniform noise is 4.8 dB quieter than its peak.
        let peak = pow(10, (level + 4.8) / 20)
        return (0 ..< seconds(duration)).map { _ in Float.random(in: -peak ... peak, using: &random) }
    }

    static func silence(_ duration: Double) -> [Float] { [Float](repeating: 0, count: seconds(duration)) }
}

struct SeededGenerator: RandomNumberGenerator {
    var state: UInt64

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var value = state
        value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
        value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
        return value ^ (value >> 31)
    }
}
