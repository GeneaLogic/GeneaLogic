import CoreGraphics
import Foundation
import GeneaLogicModel
import Testing

@testable import GeneaLogicApp
@testable import GeneaLogicArchive

/// Slice 98 — what the app does with a symbolic link or a Finder alias. The rules are the
/// engine's (its `LinkedFileTests`); these hold what the app adds, words and order.
@MainActor
@Suite struct LinkedFileTests {

    private func makeFolder() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("genealogic-links-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func makeAlias(at url: URL, to original: URL) throws {
        try URL.writeBookmarkData(
            original.bookmarkData(options: .suitableForBookmarkFile), to: url)
    }

    @Test func aDroppedAliasAddsItsOriginalUnderItsName() async throws {
        let (model, root) = try AppTestSupport.makeModel()
        let folder = try makeFolder()
        defer {
            AppTestSupport.remove(root)
            try? FileManager.default.removeItem(at: folder)
        }
        let original = folder.appendingPathComponent("letter.txt")
        try Data("words".utf8).write(to: original)
        let alias = folder.appendingPathComponent("letter.txt alias")
        try makeAlias(at: alias, to: original)

        await model.act { model.ingest([alias]) }

        let summary = try #require(model.artifacts.first)
        #expect(summary.title == "letter")
        let entry = try #require(model.fullArtifact(summary.uid)?.files.first)
        #expect(entry.originalName == "letter.txt")
        let stored = try #require(model.fileURL(of: entry.uid, in: summary.uid))
        #expect(try Data(contentsOf: stored) == Data("words".utf8))
    }

    /// The artifact is created before its file is attached, so the refusal has to come first.
    @Test func aRefusedLinkLeavesNoArtifact() async throws {
        let (model, root) = try AppTestSupport.makeModel()
        let folder = try makeFolder()
        defer {
            AppTestSupport.remove(root)
            try? FileManager.default.removeItem(at: folder)
        }
        let link = folder.appendingPathComponent("letter.txt")
        try FileManager.default.createSymbolicLink(
            at: link, withDestinationURL: folder.appendingPathComponent("gone.txt"))

        await model.act { model.ingest([link]) }

        #expect(model.artifacts.isEmpty)
        #expect(
            model.actionError?.hasPrefix(
                "“letter.txt” is a symbolic link, and its original, “gone.txt”, can't be found.")
                == true, "got: \(model.actionError ?? "nothing")")
    }

    /// Only the app can say how to get past the sandbox.
    @Test func aRefusalForPermissionSaysWhatToDo() throws {
        let (model, root) = try AppTestSupport.makeModel()
        defer { AppTestSupport.remove(root) }
        let error = ArchiveError.linkNotFollowed(
            URL(fileURLWithPath: "/x/letter.tif alias"), kind: .alias, original: "letter.tif",
            reason: .notPermitted)
        #expect(
            model.describe(error)
                == "“letter.tif alias” is an alias, and GeneaLogic doesn't have permission to "
                + "open the original, “letter.tif”. Drag in the original instead, or choose the "
                + "alias with Add Artifact….")
    }

    /// Copied, an alias is still an alias, and opening the copy would open the original.
    @Test func anAliasIsntCopiedForAnotherApp() throws {
        let (model, root) = try AppTestSupport.makeModel()
        let folder = try makeFolder()
        defer {
            AppTestSupport.remove(root)
            try? FileManager.default.removeItem(at: folder)
        }
        let original = folder.appendingPathComponent("letter.txt")
        try Data("words".utf8).write(to: original)
        let alias = folder.appendingPathComponent("alias")
        try makeAlias(at: alias, to: original)
        #expect(
            model.temporaryCopy(of: alias, id: FileID("FIL-a"), originalName: "letter.txt") == nil)
        #expect(model.actionError?.contains("“letter.txt” is a link") == true)
    }

    @Test func theBannerCountsALinkAsMissing() throws {
        let summary = try #require(
            FileDamageSummary(
                Archive.FileSweepReport(
                    issues: [
                        .linkedFile(path: "a/scan.tif", kind: .symbolicLink, target: "/x/scan.tif")
                    ], checkedFileCount: 340)))
        #expect(summary.headline == "1 file is missing from this archive")
    }

    @Test func theFindingSaysWhereItPointsAndWhatToDo() {
        let file = IntegrityReport.Issue.linkedFile(
            path: "artifacts/a/scan.tif", kind: .alias, target: "/x/scan.tif")
        #expect(file.summary == "Link, not a file")
        #expect(file.severity == .corruption)
        #expect(file.detail.hasPrefix("An alias to /x/scan.tif, so"))
        #expect(file.detail.contains("Replace…"))

        let record = IntegrityReport.Issue.linkedFile(
            path: "artifacts/a/record.json", kind: .symbolicLink, target: nil)
        #expect(record.detail.hasPrefix("A symbolic link. GeneaLogic reads"))
        #expect(!record.detail.contains("Replace…"))
    }
}
