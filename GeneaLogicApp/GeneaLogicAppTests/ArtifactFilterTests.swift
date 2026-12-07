import Foundation
import GeneaLogicArchive
import GeneaLogicModel
import Testing

@testable import GeneaLogicApp

/// Slice 89 — Filter's state is the model's, so the View menu and the Artifacts header's
/// menu offer the same thing.
@MainActor
@Suite struct ArtifactFilterTests {
    private func model(
        _ drafts: [ArtifactDraft]
    ) throws -> (model: ArchiveModel, root: URL) {
        let (seed, root) = try AppTestSupport.makeModel(undo: false)
        for draft in drafts { _ = try #require(seed.archive).addArtifact(draft) }
        let model = ArchiveModel(url: root)
        model.load()
        return (model, root)
    }

    @Test func theUncataloguedAreTheOnesWithNoTier() throws {
        let (model, root) = try model([
            ArtifactDraft(title: "Deed", mediaType: .image, sourceAuthorityTier: .vital),
            ArtifactDraft(title: "Letter", mediaType: .image),
            ArtifactDraft(title: "Photo", mediaType: .image),
        ])
        defer { AppTestSupport.remove(root) }
        #expect(model.uncataloguedCount == 2)
        #expect(model.canFilterArtifacts)
    }

    @Test func nothingToFilterLeavesFilterOff() throws {
        let (model, root) = try model([
            ArtifactDraft(title: "Deed", mediaType: .image, sourceAuthorityTier: .vital)
        ])
        defer { AppTestSupport.remove(root) }
        #expect(model.uncataloguedCount == 0)
        #expect(!model.canFilterArtifacts)
    }

    @Test func aTagIsSomethingToFilterBy() throws {
        let (model, root) = try model([
            ArtifactDraft(
                title: "Deed", mediaType: .image, sourceAuthorityTier: .vital, tags: ["Hanner"])
        ])
        defer { AppTestSupport.remove(root) }
        #expect(model.canFilterArtifacts)
    }

    /// A filter left on can still be cleared, even with nothing left to narrow to.
    @Test func aFilterLeftOnCanBeCleared() throws {
        let (model, root) = try model([
            ArtifactDraft(title: "Deed", mediaType: .image, sourceAuthorityTier: .vital)
        ])
        defer { AppTestSupport.remove(root) }
        model.uncataloguedOnly = true
        #expect(model.canFilterArtifacts)
    }

    /// Released by the model, not the sidebar (89's `/code-review`): with Filter in the
    /// View menu, the sidebar needn't be on screen when the last one is catalogued.
    @Test func cataloguingTheLastOneReleasesTheFilter() async throws {
        let (model, root) = try model([
            ArtifactDraft(title: "Deed", mediaType: .image, sourceAuthorityTier: .vital),
            ArtifactDraft(title: "Letter", mediaType: .image),
        ])
        defer { AppTestSupport.remove(root) }
        model.uncataloguedOnly = true
        let letter = try #require(model.artifacts.first { $0.title == "Letter" })
        await model.act {
            model.updateMetadata(of: letter.uid) { $0.sourceAuthorityTier = .vital }
        }
        #expect(model.uncataloguedCount == 0)
        #expect(!model.uncataloguedOnly)
    }

    /// A search that matches no uncatalogued artifact leaves the filter on (#116): the
    /// release is for the archive's debt reaching zero, not the search's.
    @Test func aSearchWithNoUncataloguedMatchKeepsTheFilter() throws {
        let (model, root) = try model([
            ArtifactDraft(title: "Deed", mediaType: .image, sourceAuthorityTier: .vital),
            ArtifactDraft(title: "Letter", mediaType: .image),
        ])
        defer { AppTestSupport.remove(root) }
        model.uncataloguedOnly = true
        model.searchText = "Deed"
        model.applyFilters()
        #expect(model.uncataloguedCount == 0)
        #expect(model.uncataloguedOnly)
        model.searchText = "zzz"
        model.applyFilters()
        #expect(model.uncataloguedOnly)
    }
}
