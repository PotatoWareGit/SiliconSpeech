import Foundation
import Synchronization

/// Plays clips to the live transcriber as if someone dictated them: audio becomes available
/// as time passes, and time passes while the model works.
func compareLive(_ clips: [(Sample, [Float])], model: URL) async throws {
    let engine = SpeechEngine()
    try await engine.load(directory: model, precision: .float16)
    var single = (live: 0, whole: 0, total: 0), long = (live: 0, total: 0)
    var waits: [Double] = []

    func live(_ audio: [Float], _ language: String) async throws -> String {
        let available = Mutex(0)
        let transcriber = LiveTranscriber(
            showsPreview: true,
            samples: { from in available.withLock { Array(audio[min(from, $0)..<$0]) } },
            transcribe: { samples, _ in try await engine.transcribe(samples: samples, options: .init(language: language)).text },
            onText: { _ in })
        var time = 0.0
        while time * 16_000 < Double(audio.count) {
            available.withLock { $0 = Int(time * 16_000) }
            let start = Date()
            let worked = try await transcriber.step()
            time += worked ? Date().timeIntervalSince(start) : 0.15
        }
        available.withLock { $0 = audio.count }
        let start = Date()
        let text = try await transcriber.finish()
        waits.append(Date().timeIntervalSince(start))
        return text
    }

    var random = SystemRandomNumberGenerator()
    let pause = (0 ..< 12_000).map { _ in Float.random(in: -0.001 ... 0.001, using: &random) }
    for (language, group) in Dictionary(grouping: clips, by: \.0.language).sorted(by: { $0.key < $1.key }) {
        for (sample, audio) in group {
            let reference = words(sample.reference)
            let whole = try await engine.transcribe(samples: audio, options: .init(language: language)).text
            single.whole += editDistance(reference, words(whole))
            single.live += editDistance(reference, words(try await live(audio, language)))
            single.total += reference.count
        }
        let text = try await live((group + group).flatMap { $0.1 + pause }, language)
        let reference = (group + group).flatMap { words($0.0.reference) }
        long.live += editDistance(reference, words(text))
        long.total += reference.count
        if ["pl", "en"].contains(language) { print("[\(language)] \(text)") }
    }
    print("single clips: live \(single.live), in one go \(single.whole) of \(single.total) words wrong")
    print("long dictations: live \(long.live) of \(long.total) words wrong")
    waits.sort()
    print(String(format: "wait after stopping: median %.2f s, longest %.2f s", waits[waits.count / 2], waits.last!))
}
