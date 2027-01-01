import Foundation
import Testing

@Suite struct ModelDownloaderTests {
    private func needed(_ paths: [String]) throws -> [String] {
        try ModelDownloader.needed(paths.map { .init(path: $0, size: 1, sha256: nil) }).map(\.path)
    }

    @Test func keepsOnlyWhatAModelNeeds() throws {
        let kept = [
            "config.json", "model-00001-of-00002.safetensors", "model.safetensors.index.json", "vocab.txt",
            "tokenizer.model", "multilingual.tiktoken", "chat_template.jinja", "sub/folder/tokenizer.json", "MERGES.TXT",
        ]
        let skipped = [
            ".gitattributes", "README.md", "LICENSE", "model.gguf", "pytorch_model.bin", "onnx/model.onnx", "demo.wav",
            "model.fp32.safetensors", "safetensors",
        ]
        #expect(try needed(skipped + kept) == kept)
        #expect(try needed([]) == [])
    }

    @Test func keepsSizeAndChecksum() throws {
        let file = ModelDownloader.RemoteFile(path: "model.safetensors", size: 42, sha256: "abc")
        #expect(try ModelDownloader.needed([file]) == [file])
    }

    @Test(arguments: [
        "../config.json", "..", "a/../../config.json", "a/..", "/etc/config.json", "//config.json", "..\\config.json",
        "a\\b.json",
        // Rejected even if the file itself wouldn't be downloaded.
        "../README.md",
    ]) func rejectsPathsThatLeaveTheFolder(path: String) {
        #expect(throws: DownloadError.unsafePath(path)) { try needed(["config.json", path]) }
    }

    @Test func allowsDotsInsideNames() throws {
        let paths = ["model..v2.json", "..config.json", "v1.0/model.safetensors"]
        #expect(try needed(paths) == paths)
    }

    @Test func errorsSayWhatHappened() {
        #expect(DownloadError.notFound("a/b").localizedDescription.contains("a/b"))
        #expect(DownloadError.notASpeechModel("a/b").localizedDescription.contains("a/b"))
        #expect(DownloadError.http(503).localizedDescription.contains("503"))
        #expect(DownloadError.damaged("x.json").localizedDescription.contains("x.json"))
        #expect(DownloadError.unsafePath("../x").localizedDescription.contains("../x"))
        #expect(DownloadError.noSpace(needed: 4_000_000_000).localizedDescription.contains("4"))
    }
}
