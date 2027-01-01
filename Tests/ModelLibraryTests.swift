import Foundation
import Testing

@Suite final class ModelLibraryTests {
    private let root = FileManager.default.temporaryDirectory.appending(path: "ModelLibraryTests-\(UUID().uuidString)")
    private let library: ModelLibrary
    private let manager = FileManager.default

    init() throws {
        library = ModelLibrary(ownFolder: root.appending(path: "own"), sharedFolder: root.appending(path: "shared"))
        try manager.createDirectory(at: root, withIntermediateDirectories: true)
    }

    deinit { try? FileManager.default.removeItem(at: root) }

    private func write(_ files: [String: String], to directory: URL) throws {
        try manager.createDirectory(at: directory, withIntermediateDirectories: true)
        for (name, content) in files {
            try Data(content.utf8).write(to: directory.appending(path: name))
        }
    }

    private func link(_ name: String, in directory: URL, to target: URL) throws {
        try manager.createSymbolicLink(at: directory.appending(path: name), withDestinationURL: target)
    }

    private let complete = ["config.json": "{}", "model.safetensors": "weights"]
    private let index = """
        {"metadata": {"total_size": 2}, "weight_map": {
            "a": "model-00001-of-00002.safetensors", "b": "model-00002-of-00002.safetensors",
            "c": "model-00002-of-00002.safetensors"}}
        """

    /// Lays files out the way the Hugging Face tools do.
    private func share(_ files: [String: String], as name: String, revision: String = "abc123") throws -> URL {
        let cached = library.sharedFolder.appending(path: name)
        try write(["main": revision + "\n"], to: cached.appending(path: "refs"))
        let blobs = cached.appending(path: "blobs"), snapshot = cached.appending(path: "snapshots/\(revision)")
        try write(files, to: blobs)
        try manager.createDirectory(at: snapshot, withIntermediateDirectories: true)
        for file in files.keys { try link(file, in: snapshot, to: blobs.appending(path: file)) }
        return snapshot
    }

    // MARK: Complete or not

    @Test func needsConfigurationAndWeights() throws {
        let folder = root.appending(path: "model")
        #expect(!ModelLibrary.isComplete(folder))
        try write([:], to: folder)
        #expect(!ModelLibrary.isComplete(folder))
        try write(["config.json": "{}"], to: folder)
        #expect(!ModelLibrary.isComplete(folder))
        try write(["model.safetensors": "weights"], to: folder)
        #expect(ModelLibrary.isComplete(folder))
        try manager.removeItem(at: folder.appending(path: "config.json"))
        #expect(!ModelLibrary.isComplete(folder))
    }

    @Test(arguments: ["config.json", "model.safetensors"]) func brokenLinksAreIncomplete(name: String) throws {
        let folder = root.appending(path: "model")
        try write(complete.filter { $0.key != name }, to: folder)
        try link(name, in: folder, to: root.appending(path: "nowhere"))
        #expect(!ModelLibrary.isComplete(folder))
    }

    @Test func aBrokenLinkBesideGoodWeightsIsIncomplete() throws {
        let folder = root.appending(path: "model")
        try write(complete, to: folder)
        try link("model-00002-of-00002.safetensors", in: folder, to: root.appending(path: "nowhere"))
        #expect(!ModelLibrary.isComplete(folder))
    }

    @Test func everyShardInTheIndexHasToBeThere() throws {
        let folder = root.appending(path: "model")
        try write(["config.json": "{}", "model.safetensors.index.json": index, "model-00001-of-00002.safetensors": "1"], to: folder)
        #expect(!ModelLibrary.isComplete(folder))
        try write(["model-00002-of-00002.safetensors": "2"], to: folder)
        #expect(ModelLibrary.isComplete(folder))
    }

    /// Shards arrive in parallel, so the index can still be on its way when the first is done.
    @Test func aBrokenLinkToTheIndexIsIncomplete() throws {
        let folder = root.appending(path: "model")
        try write(["config.json": "{}", "model-00001-of-00002.safetensors": "1"], to: folder)
        try link("model.safetensors.index.json", in: folder, to: root.appending(path: "nowhere"))
        #expect(!ModelLibrary.isComplete(folder))
    }

    // MARK: Finding

    @Test func findsNothingInEmptyOrMissingFolders() {
        #expect(library.find("owner/model") == nil)
        #expect(library.ownRepositories().isEmpty)
    }

    @Test func findsOwnModels() throws {
        try write(complete, to: library.ownDirectory(for: "owner/model"))
        let model = try #require(library.find("owner/model"))
        #expect(model.repository == "owner/model")
        #expect(!model.isShared)
        #expect(model.directory.path == library.ownFolder.path + "/owner/model")
    }

    @Test func findsSharedModelsThroughTheirLinks() throws {
        let snapshot = try share(complete, as: "models--owner--model")
        let model = try #require(library.find("owner/model"))
        #expect(model.isShared)
        #expect(model.directory.path == snapshot.path)
    }

    @Test func aSharedModelStillDownloadingIsNotFound() throws {
        let snapshot = try share(complete, as: "models--owner--model")
        try manager.removeItem(at: library.sharedFolder.appending(path: "models--owner--model/blobs/model.safetensors"))
        #expect(manager.fileExists(atPath: snapshot.path))
        #expect(library.find("owner/model") == nil)
    }

    @Test(arguments: ["", "  ", "../../elsewhere", "missing"]) func aBadRevisionIsNotFound(revision: String) throws {
        _ = try share(complete, as: "models--owner--model")
        try write(["main": revision], to: library.sharedFolder.appending(path: "models--owner--model/refs"))
        #expect(library.find("owner/model") == nil)
    }

    @Test func ownModelsGoFirstUnlessIncomplete() throws {
        _ = try share(complete, as: "models--owner--model")
        try write(["config.json": "{}"], to: library.ownDirectory(for: "owner/model"))
        #expect(library.find("owner/model")?.isShared == true)
        try write(complete, to: library.ownDirectory(for: "owner/model"))
        #expect(library.find("owner/model")?.isShared == false)
    }

    // MARK: Listing and deleting

    @Test func listsCompleteOwnModels() throws {
        for name in ["zeta/b", "alpha/a", "zeta/a", "zeta/c.partial"] {
            try write(complete, to: library.ownDirectory(for: name))
        }
        try write(["config.json": "{}"], to: library.ownDirectory(for: "zeta/broken"))
        try write([".DS_Store": ""], to: library.ownFolder)
        _ = try share(complete, as: "models--owner--shared")
        #expect(library.ownRepositories() == ["alpha/a", "zeta/a", "zeta/b"])
    }

    @Test func deletesOwnModels() throws {
        try write(complete, to: library.ownDirectory(for: "owner/model"))
        try write(complete, to: library.ownDirectory(for: "owner/other"))
        try library.delete(#require(library.find("owner/model")))
        #expect(library.find("owner/model") == nil)
        #expect(library.ownRepositories() == ["owner/other"])
    }

    @Test func neverDeletesSharedModels() throws {
        _ = try share(complete, as: "models--owner--model")
        try library.delete(#require(library.find("owner/model")))
        #expect(library.find("owner/model") != nil)
    }
}
