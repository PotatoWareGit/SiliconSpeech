import Foundation
import Testing

@Suite struct ModelCatalogTests {
    private var variants: [ModelVariant] { ModelCatalog.models.flatMap(\.variants) }

    @Test func repositoriesAndNamesAreUnique() {
        #expect(Set(variants.map(\.repository)).count == variants.count)
        #expect(Set(ModelCatalog.models.map(\.name)).count == ModelCatalog.models.count)
    }

    @Test func everyEntryIsUsable() {
        for model in ModelCatalog.models {
            #expect(!model.variants.isEmpty)
            #expect(Set(model.variants.map(\.label)).count == model.variants.count)
            // Best quality first, which is also the largest.
            #expect(model.variants.map(\.megabytes) == model.variants.map(\.megabytes).sorted(by: >))
        }
        for variant in variants {
            #expect(variant.megabytes > 0)
            #expect(ModelCatalog.repository(from: variant.repository) == variant.repository)
        }
    }

    @Test func findsModels() throws {
        let (model, variant) = try #require(ModelCatalog.find(ModelCatalog.defaultRepository))
        #expect(model.name == "Cohere Transcribe 2")
        #expect(variant.repository == ModelCatalog.defaultRepository)
        #expect(ModelCatalog.find("someone/else") == nil)
    }

    @Test func showsReadableNames() {
        #expect(ModelCatalog.displayName(ModelCatalog.defaultRepository) == "Cohere Transcribe 2 (16-bit)")
        #expect(ModelCatalog.displayName("mlx-community/parakeet-tdt-0.6b-v3") == "Parakeet TDT 0.6B v3")
        #expect(ModelCatalog.displayName("someone/my-model") == "my-model")
        #expect(ModelCatalog.displayName("") == "")
    }

    // MARK: Typed or pasted repositories

    @Test(arguments: [
        "owner/My_model-1.0",
        "  owner/My_model-1.0\n",
        "https://huggingface.co/owner/My_model-1.0",
        "http://huggingface.co/owner/My_model-1.0/",
        "https://www.huggingface.co/owner/My_model-1.0",
        "huggingface.co/owner/My_model-1.0/tree/main",
        "https://huggingface.co/owner/My_model-1.0/blob/main/config.json",
        "https://hf.co/owner/My_model-1.0",
        "www.huggingface.co/owner/My_model-1.0",
    ]) func acceptsNamesAndLinks(input: String) {
        #expect(ModelCatalog.repository(from: input) == "owner/My_model-1.0")
    }

    @Test(arguments: [
        "", " ", "model", "/", "/model", "owner/", "owner//model", "../model", "owner/..", "./model", "owner/.hidden",
        "owner/my model", "my owner/model", "ówner/model", "owner/model%2F..", "owner\\model/x", "https://huggingface.co",
        "https://huggingface.co/owner",
    ]) func rejectsEverythingElse(input: String) {
        #expect(ModelCatalog.repository(from: input) == nil)
    }

    /// Hugging Face adds these itself, for example when a model is opened from a filtered list.
    @Test(arguments: [
        "https://huggingface.co/owner/model?library=mlx",
        "https://huggingface.co/owner/model#usage",
        "https://huggingface.co/owner/model/tree/main?library=mlx#usage",
    ]) func acceptsLinksWithAQueryOrAnchor(input: String) {
        #expect(ModelCatalog.repository(from: input) == "owner/model")
    }

    /// Without this the app would look for a repository called "github.com/owner".
    @Test(arguments: [
        "https://github.com/owner/model",
        "https://example.com/model",
        "https://huggingface.co/datasets/owner/data",
        "https://huggingface.co/spaces/owner/demo",
    ]) func rejectsLinksToOtherThings(input: String) {
        #expect(ModelCatalog.repository(from: input) == nil)
    }
}
