import Foundation
import Observation

/// Downloads, loads and unloads models, and keeps the chosen one ready.
@MainActor @Observable
final class ModelManager {
    enum LoadState: Equatable {
        case unloaded
        case loading
        case ready
        case failed(String)
    }

    private(set) var loadState = LoadState.unloaded
    /// Progress from 0 to 1 for each repository being downloaded.
    private(set) var downloads: [String: Double] = [:]
    private(set) var downloadErrors: [String: String] = [:]
    private(set) var installed: [String: InstalledModel] = [:]
    /// Measured speed, as a multiple of real time.
    private(set) var speeds: [String: Double] = [:]
    private(set) var benchmarking: String?

    let engine = SpeechEngine()
    private let library = ModelLibrary()
    private let settings: AppSettings
    private var loadTask: Task<Void, Error>?
    /// A cancelled load. It still reads to the end, so the next one waits for it instead of
    /// holding two models in memory.
    private var previousLoad: Task<Void, Error>?
    /// Goes up whenever the current load or model stops being the wanted one.
    private var loadID = 0
    private var downloadTasks: [String: Task<Void, Never>] = [:]
    private var idleTask: Task<Void, Never>?

    init(settings: AppSettings) {
        self.settings = settings
        refresh()
    }

    var selected: InstalledModel? { installed[settings.modelRepository] }

    /// Models in the app's folder that aren't in the catalog: the ones added by name.
    var customRepositories: [String] {
        Set(installed.keys).union(downloads.keys).union(downloadErrors.keys)
            .filter { ModelCatalog.find($0) == nil }.sorted()
    }

    func refresh() {
        let known = ModelCatalog.models.flatMap(\.variants).map(\.repository)
            + library.ownRepositories() + [settings.modelRepository]
        installed = Dictionary(known.compactMap { name in library.find(name).map { (name, $0) } }) { first, _ in first }
    }

    // MARK: Loading

    func select(_ repository: String) {
        guard installed[repository] != nil else { return }
        settings.modelRepository = repository
        reload()
    }

    func reload() {
        forgetLoaded()
        warmUp()
    }

    private func forgetLoaded() {
        loadID += 1
        idleTask?.cancel()
        loadTask?.cancel()
        previousLoad = loadTask
        loadTask = nil
        loadState = .unloaded
    }

    func warmUp() {
        guard selected != nil else { return }
        Task { try? await ensureLoaded() }
    }

    /// Waits until the chosen model is ready. Callers share one load, and if the user picks
    /// another model meanwhile they go on to wait for that one.
    func ensureLoaded() async throws {
        while true {
            try Task.checkCancellation()
            guard let model = selected else { throw SpeechEngineError.noModel }
            let task = loadTask ?? startLoading(model)
            let id = loadID
            do {
                try await task.value
                if id == loadID { return }
            } catch {
                if id == loadID || loadTask == nil && loadState != .unloaded { throw error }
            }
        }
    }

    private func startLoading(_ model: InstalledModel) -> Task<Void, Error> {
        loadID += 1
        let id = loadID, engine = self.engine, precision = settings.precision
        loadState = .loading
        let previous = previousLoad
        previousLoad = nil
        let task = Task {
            _ = try? await previous?.value
            do {
                try await engine.load(directory: model.directory, precision: precision)
                if id == loadID { loadState = .ready }
            } catch {
                if id == loadID {
                    loadState = .failed(error.localizedDescription)
                    loadTask = nil
                }
                throw error
            }
        }
        loadTask = task
        return task
    }

    /// Transcribes with the chosen model, loading it first if needed.
    func transcribe(_ samples: [Float], options: TranscriptionOptions) async throws -> TranscriptionResult {
        for _ in 0 ..< 3 {
            try await ensureLoaded()
            do { return try await engine.transcribe(samples: samples, options: options) }
            catch SpeechEngineError.noModel { continue } // Unloaded in between.
        }
        throw SpeechEngineError.noModel
    }

    /// Keeps the model in memory for as long as a dictation takes.
    func cancelUnload() { idleTask?.cancel() }

    /// Restarts the idle countdown. Called after every dictation and settings change.
    func scheduleUnload() {
        cancelUnload()
        guard let minutes = settings.unloadMinutes else { return }
        idleTask = Task {
            try? await Task.sleep(for: .seconds(minutes * 60))
            guard !Task.isCancelled else { return }
            // Not through `forgetLoaded()`, which would cancel this very task.
            loadID += 1
            loadTask?.cancel()
            previousLoad = loadTask
            loadTask = nil
            loadState = .unloaded
            await engine.unload()
        }
    }

    // MARK: Downloading

    func download(_ repository: String, thenSelect: Bool = false) {
        guard downloadTasks[repository] == nil else { return }
        downloadErrors[repository] = nil
        downloads[repository] = 0
        let downloader = ModelDownloader(repository: repository, destination: library.ownDirectory(for: repository))
        downloadTasks[repository] = Task {
            do {
                try await downloader.run { fraction in
                    Task { @MainActor in
                        // Updates can arrive out of order, and after the end.
                        guard let current = self.downloads[repository], fraction > current else { return }
                        self.downloads[repository] = fraction
                    }
                }
                refresh()
                if thenSelect || selected == nil { select(repository) }
            } catch {
                if !Task.isCancelled { downloadErrors[repository] = error.localizedDescription }
            }
            downloads[repository] = nil
            downloadTasks[repository] = nil
        }
    }

    func cancelDownload(_ repository: String) { downloadTasks[repository]?.cancel() }
    func dismissError(_ repository: String) { downloadErrors[repository] = nil }

    func delete(_ repository: String) {
        guard let model = installed[repository] else { return }
        if repository == settings.modelRepository {
            forgetLoaded()
            Task { await engine.unload() }
        }
        do { try library.delete(model) } catch { downloadErrors[repository] = error.localizedDescription }
        refresh()
    }

    // MARK: Benchmark

    /// Times the chosen model on a spoken sample.
    func benchmark() async {
        guard benchmarking == nil, let repository = selected?.repository else { return }
        benchmarking = repository
        defer { benchmarking = nil }
        do {
            let samples = await BenchmarkClip.samples()
            guard !samples.isEmpty else { return }
            var work = 0.0, audio = 0.0
            for _ in 0 ..< 3 {
                let result = try await transcribe(samples, options: .init(language: "en"))
                work += result.processingTime
                audio += result.audioDuration
            }
            if work > 0 { speeds[repository] = audio / work }
        } catch {
            downloadErrors[repository] = error.localizedDescription
        }
    }
}
