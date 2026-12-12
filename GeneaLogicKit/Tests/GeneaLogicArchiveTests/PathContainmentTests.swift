import Foundation
@testable import GeneaLogicArchive
import GeneaLogicModel
import Testing

/// Slice 91 — a record's paths stay in the archive.
///
/// Each test puts the archive one level down, at `<base>/archive`, and a sentinel at
/// `<base>/escape`, where every hostile value here points. The sentinel must survive
/// whatever the archive is asked to do.
@Suite struct PathContainmentTests {

    private struct Stage {
        let archive: Archive
        let root: URL
        let sentinel: URL
    }

    private func stage(function: String = #function) throws -> Stage {
        let base = TestSupport.makeTempDirectory(function: function)
        let root = base.appendingPathComponent("archive", isDirectory: true)
        let sentinel = base.appendingPathComponent("escape", isDirectory: true)
        try FileManager.default.createDirectory(at: sentinel, withIntermediateDirectories: true)
        try Data("keep".utf8).write(to: sentinel.appendingPathComponent("keep.txt"))
        return Stage(archive: try Archive.create(at: root), root: root, sentinel: sentinel)
    }

    private func sentinelSurvives(_ stage: Stage) -> Bool {
        FileManager.default.fileExists(
            atPath: stage.sentinel.appendingPathComponent("keep.txt").path)
    }

    /// Rewrites one JSON file in place through `edit`.
    private func rewrite(_ url: URL, _ edit: (inout [String: Any]) -> Void) throws {
        var object = try #require(
            try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        edit(&object)
        try JSONSerialization.data(withJSONObject: object).write(to: url)
    }

    private func unreadablePaths(_ archive: Archive) throws -> [String] {
        try archive.verifyIntegrity().issues.compactMap {
            if case .unreadableRecord(let path, _) = $0 { return path }
            return nil
        }
    }

    // MARK: - A record holding one is unreadable, and the rest opens

    enum HostileValue: String, CaseIterable, Sendable {
        case artifactUID, fileUID, filePath
    }

    @Test(arguments: HostileValue.allCases)
    func aRecordThatLeavesItsFolderIsUnreadableAndRepairable(_ value: HostileValue) throws {
        let stage = try stage(function: "unreadable-\(value.rawValue)")
        let archive = stage.archive
        let hostile = try archive.addArtifact(.sample(title: "Hostile"))
        _ = try archive.attachFile(
            copyingFrom: try TestSupport.makeSourceFile(named: "scan.txt"), to: hostile.uid,
            role: .accessCopy)
        let intact = try archive.addArtifact(.sample(title: "Intact"))
        let slug = try #require(archive.artifacts().first { $0.title == "Hostile" }?.slug)
        let path = "artifacts/\(slug)/record.json"
        let record = stage.root.appendingPathComponent(path)
        let original = try Data(contentsOf: record)

        try rewrite(record) { object in
            switch value {
            case .artifactUID:
                object["uid"] = "../../escape"
            case .fileUID, .filePath:
                var files = object["files"] as! [[String: Any]]
                files[0][value == .fileUID ? "uid" : "path"] = "../../../escape"
                object["files"] = files
            }
        }
        try archive.rebuildIndex()

        #expect(archive.artifacts().map(\.title) == ["Intact"])
        #expect(archive.artifact(withID: intact.uid) != nil)
        #expect(try unreadablePaths(archive) == [path])

        // Nothing the archive is asked to do reaches outside it.
        _ = try archive.removeArtifact(intact.uid)
        try archive.emptyTrash()
        #expect(sentinelSurvives(stage))

        // And slice 59's repair puts back the last copy GeneaLogic wrote.
        _ = try archive.repairRecord(atPath: path)
        #expect(try Data(contentsOf: record) == original)
        #expect(archive.artifact(withID: hostile.uid) != nil)
    }

    // MARK: - The trash

    @Test func aTrashEntryWithAHostileSlugIsNotListedAndRestoresUnderItsTitle() throws {
        let stage = try stage()
        let archive = stage.archive
        let artifact = try archive.addArtifact(.sample(title: "Deed of Sale"))
        _ = try archive.removeArtifact(artifact.uid)
        let deletion = stage.root.appendingPathComponent(".trash/\(artifact.uid.raw)/deletion.json")
        try rewrite(deletion) { object in
            var info = object["artifact"] as! [String: Any]
            info["originalSlug"] = "../../escape"
            object["artifact"] = info
        }

        #expect(archive.trashedArtifacts().isEmpty)

        let restored = try archive.restoreFromTrash(artifact.uid)
        #expect(restored.uid == artifact.uid)
        let slug = try #require(archive.artifacts().first?.slug)
        #expect(slug == "deed-of-sale")
        #expect(sentinelSurvives(stage))
        #expect(
            !FileManager.default.fileExists(
                atPath: stage.sentinel.appendingPathComponent("record.json").path))
    }

    // MARK: - The manifest

    @Test func aManifestEntryThatLeavesTheRootRefusesTheOpenAndSaysWhich() throws {
        let stage = try stage()
        _ = try stage.archive.addArtifact(.sample(title: "One"))
        try rewrite(stage.root.appendingPathComponent("manifest.json")) { object in
            var files = object["files"] as! [[String: Any]]
            files[0]["path"] = "../escape/keep.txt"
            object["files"] = files
        }

        do {
            _ = try Archive.open(at: stage.root)
            Issue.record("open succeeded on a manifest naming a path outside the archive")
        } catch let error as ArchiveError {
            guard case .corruptManifest = error else {
                Issue.record("threw \(error), not corruptManifest")
                return
            }
            #expect(error.description.contains("`files[0].path` is not a valid value"))
            #expect(error.description.contains("outside its folder"))
        }
    }

    // MARK: - The check behind decoding

    @Test(arguments: ["..", "../escape", "a/b", "", "."])
    func containmentRefusesAnythingButOneComponent(_ component: String) {
        let folder = URL(fileURLWithPath: "/archive/.trash", isDirectory: true)
        #expect(throws: ArchiveError.self) {
            try ArchiveLayout.contained(in: folder, component)
        }
    }

    @Test func containmentAppendsOneComponent() throws {
        let folder = URL(fileURLWithPath: "/archive/artifacts", isDirectory: true)
        let url = try ArchiveLayout.contained(in: folder, "deed", "1:2 scan.jpg")
        #expect(url.path == "/archive/artifacts/deed/1:2 scan.jpg")
    }

    @Test func aPurgeHandedAHostileUidRemovesNothing() throws {
        let stage = try stage()
        #expect(throws: ArchiveError.self) {
            try TrashStore.purge(uid: "../../escape", in: stage.root)
        }
        #expect(sentinelSurvives(stage))
    }

    @Test func aStashHandedAHostileUidMovesNothing() throws {
        let stage = try stage()
        let item = try TestSupport.makeSourceFile(named: "bytes.txt")
        let entry = TrashEntry(
            kind: .artifact, deletedAt: "2026-12-12T00:00:00Z",
            artifact: ArtifactTrashInfo(uid: "ART-1", title: "t", originalSlug: "t"))
        #expect(throws: ArchiveError.self) {
            try TrashStore.stash(item: item, uid: "../../escape", entry: entry, in: stage.root)
        }
        #expect(FileManager.default.fileExists(atPath: item.path))
        #expect(sentinelSurvives(stage))
    }
}
