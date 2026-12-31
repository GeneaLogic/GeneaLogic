import Foundation
import GeneaLogicModel
import Testing

@testable import GeneaLogicApp
@testable import GeneaLogicArchive

/// Slice 96 — an import and another process share the archive. The other process
/// can now get in between two files, so an import has to outlast it, and say what
/// it left out when it can't.
@MainActor
@Suite struct BatchImportTests {

    /// The engine's ordinary limit would have failed these files.
    @Test func anImportOutlastsAnotherProcessThatHoldsTheArchive() async throws {
        let (model, root) = try AppTestSupport.makeModel(undo: false)
        let folder = try makeFiles(3)
        defer { cleanUp(root, folder.url) }
        try #require(model.archive).lockTimeout = 0.1

        try await AppTestSupport.withCompetitor(holdingTheLockAt: root) {
            model.ingest(folder.files)
            #expect(await AppTestSupport.poll { model.isWaitingOnAnotherProcess })
            try await Task.sleep(for: .milliseconds(300))
        }
        await model.writesSettled()

        #expect(model.actionError == nil)
        #expect(model.artifacts.count == 3)
    }

    @Test func anAttachOutlastsAnotherProcessThatHoldsTheArchive() async throws {
        let (model, root) = try AppTestSupport.makeModel(undo: false)
        let folder = try makeFiles(2)
        defer { cleanUp(root, folder.url) }
        let archive = try #require(model.archive)
        let id = try archive.addArtifact(ArtifactDraft(title: "Album", mediaType: .image)).uid
        archive.lockTimeout = 0.1

        try await AppTestSupport.withCompetitor(holdingTheLockAt: root) {
            model.importMode = .attach(to: id)
            model.handleImport(folder.files)
            #expect(await AppTestSupport.poll { model.isWaitingOnAnotherProcess })
            try await Task.sleep(for: .milliseconds(300))
        }
        await model.writesSettled()

        #expect(model.actionError == nil)
        #expect(model.fullArtifact(id)?.files.count == 2)
    }

    /// The archive is taken partway through and not given back: what landed stays,
    /// the rest isn't waited for file by file, and the alert says how many.
    @Test func anImportThatRunsOutOfTimeStopsAndCountsWhatItLeftOut() async throws {
        let (model, root) = try AppTestSupport.makeModel(undo: false)
        // Enough that waiting for each file left would take far longer than `cost` may.
        let total = 200
        let folder = try makeFiles(total)
        defer { cleanUp(root, folder.url) }
        let archive = try #require(model.archive)
        model.batchWait = 0.5

        var cost = Duration.zero
        try await AppTestSupport.withBatch(
            of: model, heldAfter: 2, start: { model.ingest(folder.files) }
        ) { gate in
            try await AppTestSupport.withCompetitor(holdingTheLockAt: root) {
                let started = ContinuousClock.now
                gate.open()
                await model.writesSettled()
                cost = ContinuousClock.now - started
            }
        }

        #expect(archive.artifacts().count { $0.fileCount > 0 } == 2)
        let message = try #require(model.actionError)
        #expect(
            message.hasPrefix("\(total - 2) of \(total) files weren't added.\n\nAnother"),
            "got: \(message)")
        #expect(cost < .seconds(20), "took \(cost): did it wait for every file?")
    }

    /// Any other failure is one file's own, and the rest still land.
    @Test func aFileThatFailsDoesNotStopTheRest() async throws {
        let (model, root) = try AppTestSupport.makeModel(undo: false)
        let folder = try makeFiles(2)
        defer { cleanUp(root, folder.url) }
        let missing = folder.url.appendingPathComponent("not-there.jpg")

        await model.act { model.ingest([folder.files[0], missing, folder.files[1]]) }

        #expect(model.actionError?.hasPrefix("1 of 3 files wasn't added.\n\n") == true)
        #expect(model.archive?.artifacts().count { $0.fileCount > 0 } == 2)
    }

    // MARK: - Helpers

    private func makeFiles(_ count: Int) throws -> (url: URL, files: [URL]) {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("genealogic-batch-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        let files = try (0..<count).map { index in
            let file = url.appendingPathComponent("Page \(index).txt")
            try Data("page \(index)".utf8).write(to: file)
            return file
        }
        return (url, files)
    }

    private func cleanUp(_ root: URL, _ folder: URL) {
        AppTestSupport.remove(root)
        try? FileManager.default.removeItem(at: folder)
    }
}
