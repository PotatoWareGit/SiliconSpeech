import AVFoundation
import Foundation

// Compares model precisions on real clips:
//   ssbench <model directory> <clip directory with samples.json> [languages]
// With "live" as the last argument it compares dictating the clips, with text shown while
// talking, to transcribing them in one go.

struct Sample: Decodable { let language: String; let audio: String; let reference: String }
struct SampleFile: Decodable { let samples: [Sample] }

func readAudio(_ url: URL) throws -> [Float] {
    let file = try AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: false)
    let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))!
    try file.read(into: buffer)
    precondition(file.processingFormat.sampleRate == 16_000, "Clips must be 16 kHz")
    return Array(UnsafeBufferPointer(start: buffer.floatChannelData![0], count: Int(buffer.frameLength)))
}

func words(_ text: String) -> [String] {
    text.lowercased().unicodeScalars.split { !CharacterSet.alphanumerics.contains($0) }.map { String($0) }
}

func editDistance(_ a: [String], _ b: [String]) -> Int {
    var row = Array(0 ... b.count)
    for i in 0 ..< a.count {
        var previous = row[0]
        row[0] = i + 1
        for j in 0 ..< b.count {
            let cost = a[i] == b[j] ? previous : min(previous, row[j], row[j + 1]) + 1
            previous = row[j + 1]
            row[j + 1] = cost
        }
    }
    return row[b.count]
}

let arguments = CommandLine.arguments
guard arguments.count >= 3 else {
    print("usage: ssbench <model directory> <clip directory> [pl,en]")
    exit(2)
}
let modelDirectory = URL(filePath: arguments[1])
let clipDirectory = URL(filePath: arguments[2])
let languages = Set((arguments.count > 3 ? arguments[3] : "pl,en").split(separator: ",").map(String.init))
let samples = try JSONDecoder().decode(
    SampleFile.self, from: Data(contentsOf: clipDirectory.appending(path: "samples.json"))
).samples.filter { languages.contains($0.language) }
let clips = try samples.map { ($0, try readAudio(clipDirectory.appending(path: $0.audio))) }

if arguments.last == "live" {
    try await compareLive(clips, model: modelDirectory)
    exit(0)
}

var transcripts: [ComputePrecision: [String]] = [:]
for precision in [ComputePrecision.original, .float16, .original, .float16] {
    let engine = SpeechEngine()
    let loadStart = Date()
    try await engine.load(directory: modelDirectory, precision: precision)
    let loadTime = Date().timeIntervalSince(loadStart)
    for (_, audio) in clips { _ = try await engine.transcribe(samples: audio, options: .init()) }
    var audioSeconds = 0.0, work = 0.0, errors = 0, total = 0
    var texts: [String] = []
    for round in 0 ..< 3 {
        for (sample, audio) in clips {
            let result = try await engine.transcribe(samples: audio, options: .init(language: sample.language))
            audioSeconds += result.audioDuration
            work += result.processingTime
            if round == 0 {
                texts.append(result.text)
                errors += editDistance(words(sample.reference), words(result.text))
                total += words(sample.reference).count
            }
        }
    }
    transcripts[precision] = texts
    let memory = Double(await engine.activeMemory) / 1e9
    print(String(format: "%@: %.1fx real time, load %.1f s, %.2f GB, %d/%d word errors",
                 precision.rawValue, audioSeconds / work, loadTime, memory, errors, total))
    await engine.unload()
}
for (index, sample) in samples.enumerated() {
    let a = transcripts[.original]![index], b = transcripts[.float16]![index]
    print("[\(sample.language)] \(a == b ? "same" : "DIFFERENT")\n  original: \(a)" + (a == b ? "" : "\n  float16:  \(b)"))
}
