import Foundation
import Metal
import MLX
import MLXAudioCore
import MLXAudioSTT
import MLXNN

/// How half-precision weights are run on the GPU.
enum ComputePrecision: String, Codable, CaseIterable, Sendable {
    /// Picks the faster format for this Mac.
    case automatic
    /// Runs the checkpoint exactly as it was published.
    case original
    /// Converts bfloat16 weights to float16 while loading.
    case float16
}

struct TranscriptionResult: Sendable, Equatable {
    var text: String
    var audioDuration: TimeInterval
    var processingTime: TimeInterval

    /// Seconds of audio transcribed per second of work.
    var speed: Double { processingTime > 0 ? audioDuration / processingTime : 0 }
}

enum SpeechEngineError: LocalizedError {
    case noModel

    var errorDescription: String? {
        switch self {
        case .noModel: "No speech model is loaded."
        }
    }
}

/// Owns the MLX model. Inference is synchronous and can take seconds, so the actor runs on
/// its own queue instead of occupying a thread of the shared Swift concurrency pool.
actor SpeechEngine {
    static let sampleRate = 16_000

    private nonisolated let queue = DispatchSerialQueue(label: "SiliconSpeech.engine", qos: .userInitiated)
    nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }

    private struct LoadedModel: @unchecked Sendable {
        let model: any STTGenerationModel
    }

    private var loaded: LoadedModel?

    var isLoaded: Bool { loaded != nil }

    /// Loads a checkpoint directory and runs it once, so the first dictation doesn't pay for
    /// reading the weights or compiling the Metal kernels.
    func load(directory: URL, precision: ComputePrecision = .automatic) async throws {
        unload()
        let fresh = try await Self.read(directory: directory)
        try Task.checkCancellation()
        if precision == .float16 || (precision == .automatic && Self.prefersFloat16 && fresh.model is CohereTranscribe2Model) {
            Self.convertToFloat16(fresh.model)
        }
        loaded = fresh
        _ = try transcribe(samples: [Float](repeating: 0, count: Self.sampleRate), options: .init())
    }

    func unload() {
        loaded = nil
        Memory.clearCache()
    }

    func transcribe(samples: [Float], options: TranscriptionOptions) throws -> TranscriptionResult {
        guard let model = loaded?.model else { throw SpeechEngineError.noModel }
        try Task.checkCancellation()
        let clock = ContinuousClock()
        let start = clock.now
        let audio = MLXArray(samples)
        let text: String
        if let cohere = model as? CohereTranscribe2Model {
            // The protocol method has no transcript mode and traps on errors, so call the
            // model's own throwing method.
            let parameters = STTGenerateParameters(
                maxTokens: 1024, temperature: 0, topP: 1,
                language: CohereTranscribe2Model.languages.contains(options.language ?? "") ? options.language : "auto")
            text = try cohere.generate(
                audio: audio, generationParameters: parameters,
                options: .init(transcriptMode: options.removesFillers ? .clean : .verbatim)).text
        } else {
            let defaults = model.defaultGenerationParameters
            let parameters = STTGenerateParameters(
                maxTokens: defaults.maxTokens, temperature: 0, topP: defaults.topP, topK: defaults.topK,
                language: Self.language(for: model, options: options),
                chunkDuration: defaults.chunkDuration, minChunkDuration: defaults.minChunkDuration,
                repetitionPenalty: defaults.repetitionPenalty, repetitionContextSize: defaults.repetitionContextSize)
            text = model.generate(audio: audio, generationParameters: parameters).text
        }
        try Task.checkCancellation()
        let elapsed = clock.now - start
        return TranscriptionResult(
            text: text.trimmingCharacters(in: .whitespacesAndNewlines),
            audioDuration: Double(samples.count) / Double(Self.sampleRate),
            processingTime: elapsed / .seconds(1))
    }

    /// Bytes held by MLX, for the benchmark.
    var activeMemory: Int { Memory.activeMemory }
    var peakMemory: Int { Memory.peakMemory }

    // MARK: Loading

    private static func read(directory: URL) async throws -> LoadedModel {
        // Parakeet's configuration doesn't name its type, and the library would guess it from
        // the whole path, including the user's folder names.
        let isParakeet = directory.pathComponents.suffix(4).contains { $0.lowercased().contains("parakeet") }
        return LoadedModel(model: try await STT.loadModel(
            modelRepo: directory.path, modelType: isParakeet ? "parakeet" : nil))
    }

    /// The language in the form each model family expects.
    private static func language(for model: any STTGenerationModel, options: TranscriptionOptions) -> String? {
        switch model {
        case let model as Qwen3ASRModel:
            // Wants English names, and would put an unknown code into its prompt as it is.
            options.language.map(Languages.name).flatMap { name in
                model.config.supportLanguages.contains { $0.caseInsensitiveCompare(name) == .orderedSame } ? name : nil
            }
        case is WhisperModel:
            // The library has no language detection for Whisper.
            options.language ?? options.mainLanguage ?? "en"
        case is SenseVoiceModel, is NemotronASRModel:
            options.language ?? "auto"
        default:
            options.language
        }
    }

    private static func convertToFloat16(_ model: any STTGenerationModel) {
        guard let module = model as? Module else { return }
        module.update(parameters: module.mapParameters { $0.dtype == .bfloat16 ? $0.asType(.float16) : $0 })
        eval(module)
        Memory.clearCache()
    }

    /// M1 and M2 GPUs are a little faster in float16. On an M1 Pro, Cohere Transcribe 2 gained
    /// 2 to 6 % with the same number of word errors in 28 clips (see Sources/Bench), so only
    /// that model is converted without asking.
    private static let prefersFloat16: Bool = {
        guard let device = MTLCreateSystemDefaultDevice() else { return false }
        return !device.supportsFamily(.apple9)
    }()
}
