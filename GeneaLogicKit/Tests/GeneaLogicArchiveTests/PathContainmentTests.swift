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

    // MARK: - From `/code-review`

    /// The record with an attached file, its record path, and the bytes GeneaLogic
    /// wrote, plus the same record with that file's `path` made hostile.
    private func artifactWithAFile(_ stage: Stage) throws -> (
        artifact: Artifact, path: String, original: Data, hostile: Data
    ) {
        let artifact = try stage.archive.addArtifact(.sample(title: "Deed of Sale"))
        _ = try stage.archive.attachFile(
            copyingFrom: try TestSupport.makeSourceFile(named: "scan.txt"), to: artifact.uid,
            role: .accessCopy)
        let path = "artifacts/deed-of-sale/record.json"
        let original = try Data(contentsOf: stage.root.appendingPathComponent(path))
        var object = try #require(try JSONSerialization.jsonObject(with: original) as? [String: Any])
        var files = object["files"] as! [[String: Any]]
        files[0]["path"] = "../x"
        object["files"] = files
        return (artifact, path, original, try JSONSerialization.data(withJSONObject: object))
    }

    /// Plays a v7 index that served a record slice 91 refuses: its live row holds
    /// the hostile bytes, as does the file, and the index is one version behind.
    private func makeV7IndexServe(
        _ hostile: Data, for artifact: Artifact, at path: String, in stage: Stage,
        earlierCopy: Data? = nil
    ) throws {
        try hostile.write(to: stage.root.appendingPathComponent(path))
        let db = try SQLiteDatabase(at: ArchiveLayout.indexDatabaseURL(in: stage.root))
        let update = try db.prepare("UPDATE artifact SET json = ? WHERE uid = ?;")
        try db.bind(hostile, at: 1, on: update)
        try db.bind(artifact.uid.raw, at: 2, on: update)
        try db.run(update)
        if let earlierCopy {
            let insert = try db.prepare(
                "INSERT OR REPLACE INTO orphaned_record (path, uid, json) VALUES (?, ?, ?);")
            try db.bind(path, at: 1, on: insert)
            try db.bind(artifact.uid.raw, at: 2, on: insert)
            try db.bind(earlierCopy, at: 3, on: insert)
            try db.run(insert)
        }
        try db.setUserVersion(ArchiveIndex.schemaVersion - 1)
    }

    /// The bump carries the v7 live row in as the copy, but a copy that doesn't
    /// decode is no copy: no repair is offered, and asking for one says so.
    @Test func aCarriedCopyThatNoLongerDecodesIsNotOffered() throws {
        let stage = try stage()
        let (artifact, path, _, hostile) = try artifactWithAFile(stage)
        try makeV7IndexServe(hostile, for: artifact, at: path, in: stage)

        let reopened = try Archive.open(at: stage.root)
        #expect(try unreadablePaths(reopened) == [path])
        #expect(try reopened.repairPlan(forRecordAt: path) == nil)
        #expect(try reopened.repairPlans(forRecordsAt: [path]).isEmpty)
        #expect {
            _ = try reopened.repairRecord(atPath: path)
        } throws: { error in
            guard case .noPreservedCopy(path) = error as? ArchiveError else { return false }
            return true
        }
    }

    /// And a v7 live row that no longer decodes doesn't replace an earlier copy
    /// that does.
    @Test func aCarriedRowThatNoLongerDecodesKeepsTheEarlierCopy() throws {
        let stage = try stage()
        let (artifact, path, original, hostile) = try artifactWithAFile(stage)
        try makeV7IndexServe(hostile, for: artifact, at: path, in: stage, earlierCopy: original)

        let reopened = try Archive.open(at: stage.root)
        #expect(try reopened.preservedRecord(atPath: path)?.json == original)
        _ = try reopened.repairRecord(atPath: path)
        #expect(try Data(contentsOf: stage.root.appendingPathComponent(path)) == original)
        #expect(reopened.artifact(withID: artifact.uid) != nil)
    }

    /// A uid handed to Restore is checked before anything is read or moved: a
    /// payload outside the archive stays there.
    @Test func restoreHandedAHostileUidMovesNothingIn() throws {
        let stage = try stage()
        let payload = stage.sentinel.appendingPathComponent("payload", isDirectory: true)
        try FileManager.default.createDirectory(at: payload, withIntermediateDirectories: true)
        let elsewhere = TestSupport.makeTempDirectory(function: "elsewhere")
        _ = try Archive.create(at: elsewhere).addArtifact(.sample(title: "Elsewhere"))
        try FileManager.default.copyItem(
            at: elsewhere.appendingPathComponent("artifacts/elsewhere/record.json"),
            to: payload.appendingPathComponent("record.json"))
        try Data("bytes".utf8).write(to: payload.appendingPathComponent("payload"))

        #expect(throws: ArchiveError.self) {
            _ = try stage.archive.restoreFromTrash("../../escape")
        }
        #expect(throws: ArchiveError.self) {
            _ = try stage.archive.restoreFile("../../escape")
        }
        #expect(FileManager.default.fileExists(atPath: payload.appendingPathComponent("record.json").path))
        #expect(stage.archive.artifacts().isEmpty)
        #expect(
            try FileManager.default.contentsOfDirectory(
                atPath: ArchiveLayout.artifactsDirectory(in: stage.root).path
            ).isEmpty)
    }

    /// A trashed record that no longer decodes is still listed, and Restore says
    /// which record and why rather than a bare decoding error.
    @Test func restoringATrashedRecordThatNoLongerDecodesNamesIt() throws {
        let stage = try stage()
        let (artifact, _, _, hostile) = try artifactWithAFile(stage)
        _ = try stage.archive.removeArtifact(artifact.uid)
        try hostile.write(
            to: stage.root.appendingPathComponent(".trash/\(artifact.uid.raw)/payload/record.json"))

        #expect(stage.archive.trashedArtifacts().count == 1)
        #expect {
            _ = try stage.archive.restoreFromTrash(artifact.uid)
        } throws: { error in
            guard let error = error as? ArchiveError,
                case .trashedRecordUnreadable(artifact.uid, _) = error
            else { return false }
            return error.description.contains("`files[0].path` is not a valid value")
        }
        #expect(stage.archive.trashedArtifacts().count == 1, "nothing moved")
    }
}
