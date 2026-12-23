import Foundation
import GeneaLogicModel
import Testing

@testable import GeneaLogicApp

/// Slice 100 (#55): the one file panel Add Artifact…, Attach File… and Replace… share says
/// what its button will do, and takes only as many files as will be used.
@MainActor
@Suite struct FilePanelTests {
    private let artifact = ArtifactID("ART-a")
    private let file = FileID("FIL-a")

    @Test func theButtonSaysWhatChoosingDoes() {
        let model = ArchiveModel(url: URL(fileURLWithPath: "/never-opened"))

        model.beginAddMedia()
        #expect(model.importMode.confirmationLabel == "Add to Archive")
        model.beginAttach(to: artifact)
        #expect(model.importMode.confirmationLabel == "Attach")
        model.beginReplace(fileID: file, artifactID: artifact)
        #expect(model.importMode.confirmationLabel == "Replace")
    }

    @Test func onlyReplaceIsLimitedToOneFile() {
        #expect(ArchiveModel.ImportMode.addMedia.allowsMultipleSelection)
        #expect(ArchiveModel.ImportMode.attach(to: artifact).allowsMultipleSelection)
        #expect(
            !ArchiveModel.ImportMode.replace(fileID: file, artifactID: artifact)
                .allowsMultipleSelection)
    }
}
