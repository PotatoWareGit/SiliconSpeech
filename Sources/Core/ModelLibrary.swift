import Foundation

struct InstalledModel: Hashable, Identifiable, Sendable {
    let repository: String
    let directory: URL
    /// Downloaded by another app into the shared Hugging Face cache. Used, but never deleted.
    let isShared: Bool

    var id: String { repository }
}

/// Finds models on disk: the app's own folder first, then the cache shared by Hugging Face tools.
struct ModelLibrary: Sendable {
    var ownFolder = URL.applicationSupportDirectory.appending(path: "SiliconSpeech/Models")
    var sharedFolder = ModelLibrary.defaultSharedFolder

    static var defaultSharedFolder: URL {
        let environment = ProcessInfo.processInfo.environment
        if let path = environment["HF_HUB_CACHE"] { return URL(filePath: path) }
        if let path = environment["HF_HOME"] { return URL(filePath: path).appending(path: "hub") }
        return URL.homeDirectory.appending(path: ".cache/huggingface/hub")
    }

    func ownDirectory(for repository: String) -> URL { ownFolder.appending(path: repository) }

    func find(_ repository: String) -> InstalledModel? {
        let own = ownDirectory(for: repository)
        if Self.isComplete(own) { return .init(repository: repository, directory: own, isShared: false) }
        let cached = sharedFolder.appending(path: "models--" + repository.replacingOccurrences(of: "/", with: "--"))
        let revision = (try? String(contentsOf: cached.appending(path: "refs/main"), encoding: .utf8))?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard let revision, !revision.isEmpty, !revision.contains("/") else { return nil }
        let snapshot = cached.appending(path: "snapshots/\(revision)")
        return Self.isComplete(snapshot) ? .init(repository: repository, directory: snapshot, isShared: true) : nil
    }

    /// Everything in the app's own folder, including models added by name.
    func ownRepositories() -> [String] {
        let manager = FileManager.default
        let owners = (try? manager.contentsOfDirectory(atPath: ownFolder.path)) ?? []
        return owners.flatMap { owner in
            ((try? manager.contentsOfDirectory(atPath: ownFolder.appending(path: owner).path)) ?? [])
                .map { "\(owner)/\($0)" }
        }
        .filter { !$0.hasSuffix(".partial") && Self.isComplete(ownDirectory(for: $0)) }
        .sorted()
    }

    func delete(_ model: InstalledModel) throws {
        guard !model.isShared else { return }
        try FileManager.default.removeItem(at: model.directory)
    }

    /// Whether the configuration and every weight file are there. Another app may still be
    /// downloading into the shared cache, which leaves links that point nowhere.
    static func isComplete(_ directory: URL) -> Bool {
        let manager = FileManager.default
        func exists(_ name: String) -> Bool { manager.fileExists(atPath: directory.appending(path: name).path) }
        guard exists("config.json"),
              let names = try? manager.contentsOfDirectory(atPath: directory.path) else { return false }
        let weights = names.filter { $0.hasSuffix(".safetensors") }
        guard !weights.isEmpty, weights.allSatisfy(exists) else { return false }
        struct Index: Decodable { let weight_map: [String: String] }
        let indexName = "model.safetensors.index.json"
        guard names.contains(indexName) else { return true }
        guard let data = try? Data(contentsOf: directory.appending(path: indexName)),
              let index = try? JSONDecoder().decode(Index.self, from: data) else { return false }
        return Set(index.weight_map.values).allSatisfy(exists)
    }
}
