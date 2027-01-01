import Foundation

struct ModelVariant: Hashable, Identifiable, Sendable {
    /// Hugging Face repository.
    let repository: String
    let label: String
    let megabytes: Int

    var id: String { repository }
}

struct CatalogModel: Hashable, Identifiable, Sendable {
    let name: String
    let summary: String
    let languages: String
    /// Best quality first.
    let variants: [ModelVariant]

    var id: String { name }
}

enum ModelCatalog {
    static let defaultRepository = "mlx-community/cohere-transcribe-2.0-bf16"

    static let models: [CatalogModel] = [
        CatalogModel(
            name: "Cohere Transcribe 2",
            summary: "The most accurate choice for dictation. Writes clean text without fillers.",
            languages: "14 languages",
            variants: [
                .init(repository: defaultRepository, label: "16-bit", megabytes: 4340),
                .init(repository: "mlx-community/cohere-transcribe-2.0-8bit", label: "8-bit", megabytes: 2571),
                .init(repository: "mlx-community/cohere-transcribe-2.0-6bit", label: "6-bit", megabytes: 2099),
            ]),
        CatalogModel(
            name: "Cohere Transcribe 2 Nano",
            summary: "Small and very fast, with the same features. Good for Macs with 8 GB of memory.",
            languages: "14 languages",
            variants: [
                .init(repository: "mlx-community/cohere-transcribe-2.0-nano-bf16", label: "16-bit", megabytes: 942),
                .init(repository: "mlx-community/cohere-transcribe-2.0-nano-8bit", label: "8-bit", megabytes: 568),
            ]),
        CatalogModel(
            name: "Whisper Large v3 Turbo",
            summary: "OpenAI's fast Whisper. Choose it for a language the other models don't know.",
            languages: "99 languages",
            variants: [
                .init(repository: "mlx-community/whisper-large-v3-turbo-asr-fp16", label: "16-bit", megabytes: 1613),
                .init(repository: "mlx-community/whisper-large-v3-turbo-asr-8bit", label: "8-bit", megabytes: 864),
                .init(repository: "mlx-community/whisper-large-v3-turbo-asr-4bit", label: "4-bit", megabytes: 464),
            ]),
        CatalogModel(
            name: "Whisper Large v3",
            summary: "The full-size Whisper. Slower than Turbo and a little more accurate.",
            languages: "99 languages",
            variants: [
                .init(repository: "mlx-community/whisper-large-v3-asr-fp16", label: "16-bit", megabytes: 3083),
                // Named 8-bit, but its weights are 6-bit.
                .init(repository: "mlx-community/whisper-large-v3-asr-8bit", label: "6-bit", megabytes: 1265),
            ]),
        CatalogModel(
            name: "Whisper Small",
            summary: "A light Whisper for older or busy Macs.",
            languages: "99 languages",
            variants: [
                .init(repository: "mlx-community/whisper-small-asr-fp16", label: "16-bit", megabytes: 481),
                .init(repository: "mlx-community/whisper-small-asr-8bit", label: "8-bit", megabytes: 270),
            ]),
        CatalogModel(
            name: "Qwen3-ASR 1.7B",
            summary: "Strong in English and Asian languages.",
            languages: "30 languages",
            variants: [
                .init(repository: "mlx-community/Qwen3-ASR-1.7B-bf16", label: "16-bit", megabytes: 4080),
                .init(repository: "mlx-community/Qwen3-ASR-1.7B-8bit", label: "8-bit", megabytes: 2467),
                .init(repository: "mlx-community/Qwen3-ASR-1.7B-4bit", label: "4-bit", megabytes: 1607),
            ]),
        CatalogModel(
            name: "Qwen3-ASR 0.6B",
            summary: "The small Qwen. Quick, but less accurate outside its main languages.",
            languages: "30 languages",
            variants: [
                .init(repository: "mlx-community/Qwen3-ASR-0.6B-bf16", label: "16-bit", megabytes: 1569),
                .init(repository: "mlx-community/Qwen3-ASR-0.6B-8bit", label: "8-bit", megabytes: 1010),
            ]),
        CatalogModel(
            name: "Parakeet TDT 0.6B v3",
            summary: "NVIDIA's very fast model for European languages.",
            languages: "25 languages",
            variants: [
                .init(repository: "mlx-community/parakeet-tdt-0.6b-v3", label: "32-bit", megabytes: 2509),
            ]),
        CatalogModel(
            name: "Voxtral Mini 4B Realtime",
            summary: "Mistral's larger model, made for live captions.",
            languages: "13 languages",
            variants: [
                .init(repository: "mlx-community/Voxtral-Mini-4B-Realtime-2602-4bit", label: "4-bit", megabytes: 3148),
            ]),
    ]

    static func find(_ repository: String) -> (model: CatalogModel, variant: ModelVariant)? {
        for model in models {
            if let variant = model.variants.first(where: { $0.repository == repository }) { return (model, variant) }
        }
        return nil
    }

    static func displayName(_ repository: String) -> String {
        guard let (model, variant) = find(repository) else {
            return repository.split(separator: "/").last.map(String.init) ?? repository
        }
        return model.variants.count > 1 ? "\(model.name) (\(variant.label))" : model.name
    }

    /// Accepts `owner/name` or a Hugging Face link, and returns `owner/name`.
    static func repository(from input: String) -> String? {
        var text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        text = String(text.prefix { $0 != "?" && $0 != "#" })
        for scheme in ["https://", "http://"] where text.hasPrefix(scheme) { text.removeFirst(scheme.count) }
        if let host = ["huggingface.co/", "www.huggingface.co/", "hf.co/"].first(where: text.hasPrefix) {
            text.removeFirst(host.count)
        } else if input.contains("://") {
            return nil
        }
        let parts = text.split(separator: "/", omittingEmptySubsequences: false).prefix(2)
        // These are other kinds of repositories, not owners.
        guard let owner = parts.first, !["datasets", "spaces"].contains(owner) else { return nil }
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_.")
        guard parts.count == 2, parts.allSatisfy({ part in
            !part.isEmpty && !part.hasPrefix(".") && part.unicodeScalars.allSatisfy(allowed.contains)
        }) else { return nil }
        return parts.joined(separator: "/")
    }
}
