import Foundation
import GeneaLogicModel
import Testing

@testable import GeneaLogicArchive

#if canImport(Glibc)
import Glibc
#endif

/// Slice 98 — a link is not the file. Every link here points at an original **outside**
/// the archive, which must be unchanged whatever the archive is asked to do.
@Suite struct LinkedFileTests {

    private static let outside = "outside words"

    private struct Stage {
        let archive: Archive
        let root: URL
        let artifact: ArtifactID
        /// Outside the archive.
        let original: URL
        let folder: URL
    }

    private func stage(_ function: String = #function) throws -> Stage {
        let base = TestSupport.makeTempDirectory(function: function)
        let root = base.appendingPathComponent("archive", isDirectory: true)
        let original = base.appendingPathComponent("letter.txt")
        try Data(Self.outside.utf8).write(to: original)
        let archive = try Archive.create(at: root)
        let artifact = try archive.addArtifact(.sample(title: "Letter")).uid
        return Stage(
            archive: archive, root: root, artifact: artifact, original: original, folder: base)
    }

    private func originalIsUntouched(_ stage: Stage) -> Bool {
        (try? Data(contentsOf: stage.original)) == Data(Self.outside.utf8)
    }

    /// The kinds this platform can both make and follow.
    static var followable: [LinkKind] {
        #if canImport(Darwin)
        [.symbolicLink, .alias]
        #else
        [.symbolicLink]
        #endif
    }

    /// Makes a `kind` of link at `url`. Off macOS an alias is only its header, which is
    /// all the engine can know of one there.
    private func link(_ kind: LinkKind, at url: URL, to original: URL) throws {
        switch kind {
        case .symbolicLink:
            try FileManager.default.createSymbolicLink(
                atPath: url.path, withDestinationPath: original.path)
        case .alias:
            #if canImport(Darwin)
            let data = try original.bookmarkData(options: .suitableForBookmarkFile)
            try URL.writeBookmarkData(data, to: url)
            #else
            try Data(FileLink.aliasHeader + Array("and the rest".utf8)).write(to: url)
            #endif
        }
    }

    private func attachScan(_ stage: Stage, role: FileRole = .preservationMaster) throws
        -> (entry: FileEntry, url: URL, path: String)
    {
        let entry = try stage.archive.attachFile(
            copyingFrom: TestSupport.makeSourceFile(named: "scan.txt", contents: "inside words"),
            to: stage.artifact, role: role
        ).entry
        let url = try #require(stage.archive.fileURL(of: entry.uid, in: stage.artifact))
        return (entry, url, "artifacts/letter/\(entry.path)")
    }

    private func swap(_ url: URL, for kind: LinkKind, to original: URL) throws {
        try FileManager.default.removeItem(at: url)
        try link(kind, at: url, to: original)
    }

    private func linkFindings(_ issues: [IntegrityReport.Issue]) -> [IntegrityReport.Issue] {
        issues.filter { if case .linkedFile = $0 { true } else { false } }
    }

    // MARK: - Adding one

    @Test(arguments: followable)
    func attachingALinkStoresItsOriginal(_ kind: LinkKind) throws {
        let stage = try stage("attach-\(kind)")
        let source = stage.folder.appendingPathComponent("letter.txt alias")
        try link(kind, at: source, to: stage.original)

        let entry = try stage.archive.attachFile(
            copyingFrom: source, to: stage.artifact, role: .preservationMaster
        ).entry

        #expect(entry.originalName == "letter.txt")
        #expect(entry.format == "TXT")
        #expect(entry.byteLength == Int64(Self.outside.utf8.count))
        // Its contents outlive the original.
        try FileManager.default.removeItem(at: stage.original)
        let url = try #require(stage.archive.fileURL(of: entry.uid, in: stage.artifact))
        #expect(try String(contentsOf: url, encoding: .utf8) == Self.outside)
        #expect(try stage.archive.verifyIntegrity().isClean)
    }

    @Test(arguments: followable)
    func replacingWithALinkStoresItsOriginal(_ kind: LinkKind) throws {
        let stage = try stage("replace-with-\(kind)")
        let scan = try attachScan(stage)
        let source = stage.folder.appendingPathComponent("link")
        try link(kind, at: source, to: stage.original)

        try stage.archive.replaceFile(scan.entry.uid, in: stage.artifact, copyingFrom: source)

        let url = try #require(stage.archive.fileURL(of: scan.entry.uid, in: stage.artifact))
        #expect(url.lastPathComponent == "letter.txt")
        #expect(try String(contentsOf: url, encoding: .utf8) == Self.outside)
        #expect(try stage.archive.verifyIntegrity().isClean)
    }

    /// A relative link, a link to a link, and on macOS a link to an alias.
    @Test func aChainOfLinksIsFollowedToItsEnd() throws {
        let stage = try stage()
        let last = stage.folder.appendingPathComponent("last")
        try link(Self.followable.last!, at: last, to: stage.original)
        let first = stage.folder.appendingPathComponent("first")
        try FileManager.default.createSymbolicLink(
            atPath: first.path, withDestinationPath: "last")
        #expect(try Archive.originalFile(at: first).lastPathComponent == "letter.txt")
        #expect(try Archive.originalFile(at: stage.original) == stage.original)
    }

    enum Unfollowable: CaseIterable { case missing, folder, loop }

    @Test(arguments: Unfollowable.allCases)
    func aLinkThatCantBeFollowedAddsNothing(_ shape: Unfollowable) throws {
        let stage = try stage("unfollowable-\(shape)")
        let source = stage.folder.appendingPathComponent("link")
        let target =
            switch shape {
            case .missing: stage.folder.appendingPathComponent("gone.txt")
            case .folder: stage.folder.appendingPathComponent("archive")
            case .loop: source
            }
        try link(.symbolicLink, at: source, to: target)
        let before = try TestSupport.snapshotOutsideIndex(stage.root)

        let error = #expect(throws: ArchiveError.self) {
            try stage.archive.attachFile(
                copyingFrom: source, to: stage.artifact, role: .preservationMaster)
        }
        guard case .linkNotFollowed(_, .symbolicLink, _, let reason) = error else {
            Issue.record("got \(String(describing: error))")
            return
        }
        #expect(reason == (shape == .folder ? .originalIsFolder : .originalNotFound))
        #expect(try TestSupport.snapshotOutsideIndex(stage.root) == before)
    }

    @Test func anOriginalThatCantBeReadIsRefusedByName() throws {
        // Root reads anything, and the Linux container runs as root.
        guard geteuid() != 0 else { return }
        let stage = try stage()
        let source = stage.folder.appendingPathComponent("link")
        try link(.symbolicLink, at: source, to: stage.original)
        try FileManager.default.setAttributes(
            [.posixPermissions: 0], ofItemAtPath: stage.original.path)

        #expect(
            throws: ArchiveError.linkNotFollowed(
                source, kind: .symbolicLink, original: "letter.txt", reason: .notPermitted)
        ) {
            try Archive.originalFile(at: source)
        }
    }

    #if canImport(Darwin)
    @Test func anAliasIsFollowedWithoutItsFinderFlag() throws {
        let stage = try stage()
        let flagged = stage.folder.appendingPathComponent("flagged")
        try link(.alias, at: flagged, to: stage.original)
        let bare = stage.folder.appendingPathComponent("bare")
        try Data(contentsOf: flagged).write(to: bare)
        #expect(try bare.resourceValues(forKeys: [.isAliasFileKey]).isAliasFile == false)

        #expect(Archive.linkKind(at: bare) == .alias)
        #expect(try Archive.originalFile(at: bare).lastPathComponent == "letter.txt")
    }

    @Test func anAliasWithNoOriginalIsRefused() throws {
        let stage = try stage()
        let source = stage.folder.appendingPathComponent("alias")
        try link(.alias, at: source, to: stage.original)
        try FileManager.default.removeItem(at: stage.original)
        #expect(
            throws: ArchiveError.linkNotFollowed(
                source, kind: .alias, original: nil, reason: .originalNotFound)
        ) {
            try Archive.originalFile(at: source)
        }
    }
    #else
    @Test func anAliasIsRefusedWhereNothingCanFollowIt() throws {
        let stage = try stage()
        let source = stage.folder.appendingPathComponent("alias")
        try link(.alias, at: source, to: stage.original)
        #expect(
            throws: ArchiveError.linkNotFollowed(
                source, kind: .alias, original: nil, reason: .aliasUnsupported)
        ) {
            try stage.archive.attachFile(
                copyingFrom: source, to: stage.artifact, role: .preservationMaster)
        }
    }
    #endif

    // MARK: - One already in the archive

    @Test(arguments: [LinkKind.symbolicLink, .alias], [true, false])
    func verifyReportsALinkWithAndWithoutItsOriginal(_ kind: LinkKind, hasOriginal: Bool) throws {
        let stage = try stage("verify-\(kind)-\(hasOriginal)")
        let scan = try attachScan(stage)
        try swap(scan.url, for: kind, to: stage.original)
        if !hasOriginal { try FileManager.default.removeItem(at: stage.original) }

        let issues = try stage.archive.verifyIntegrity().issues

        guard issues.count == 1, case .linkedFile(scan.path, kind, let target) = issues[0] else {
            Issue.record("got \(issues)")
            return
        }
        #expect(!issues[0].isResolvableByRebaseline)
        if kind == .symbolicLink { #expect(target == stage.original.path) }
        #if canImport(Darwin)
        if kind == .alias { #expect((target != nil) == hasOriginal) }
        #endif
    }

    /// What `attachFile` left before this slice: the record describes the alias itself, so
    /// the size and the hash both match.
    @Test func verifyReportsAnAliasThatMatchesItsRecord() throws {
        let stage = try stage()
        let scan = try attachScan(stage)
        try swap(scan.url, for: .alias, to: stage.original)
        let bytes = try Data(contentsOf: scan.url)
        try stage.archive.updateMetadata(of: stage.artifact) {
            $0.files[0].sha256 = Checksum.sha256Hex(of: bytes)
            $0.files[0].byteLength = Int64(bytes.count)
        }
        #expect(stage.archive.sweepFileSizes().foundNothingMissing)
        #expect(try linkFindings(stage.archive.verifyIntegrity().issues).count == 1)
    }

    /// The check on open doesn't follow a link either, whatever size its target is.
    @Test func theSweepReportsASymbolicLink() throws {
        let stage = try stage()
        let scan = try attachScan(stage)
        try Data("inside words".utf8).write(to: stage.original)
        try swap(scan.url, for: .symbolicLink, to: stage.original)
        #expect(
            stage.archive.sweepFileSizes().issues == [
                .linkedFile(path: scan.path, kind: .symbolicLink, target: stage.original.path)
            ])
    }

    @Test(arguments: [LinkKind.symbolicLink, .alias])
    func nothingReadsThroughALink(_ kind: LinkKind) throws {
        let stage = try stage("reads-\(kind)")
        let scan = try attachScan(stage, role: .transcript)
        try swap(scan.url, for: kind, to: stage.original)
        try stage.archive.rebuildIndex()

        #expect(stage.archive.fileURL(of: scan.entry.uid, in: stage.artifact) == nil)
        #expect(stage.archive.artifacts(matching: ArtifactQuery(text: "outside")).isEmpty)

        try stage.archive.detachFile(scan.entry.uid, in: stage.artifact)
        #expect(stage.archive.trashedFileContent(scan.entry.uid) == nil)
        #expect(stage.archive.trashedFiles().map(\.hasContent) == [false])
        try stage.archive.restoreFile(scan.entry.uid)

        try stage.archive.removeArtifact(stage.artifact)
        #expect(stage.archive.trashedFileContents(ofArtifact: stage.artifact).isEmpty)
        #expect(originalIsUntouched(stage))
    }

    /// The link moves, with a target or without one, and comes back as it was.
    @Test(arguments: [LinkKind.symbolicLink, .alias], [true, false])
    func detachAndUndoMoveTheLinkItself(_ kind: LinkKind, hasOriginal: Bool) throws {
        let stage = try stage("detach-\(kind)-\(hasOriginal)")
        let scan = try attachScan(stage)
        try swap(scan.url, for: kind, to: stage.original)
        if !hasOriginal { try FileManager.default.removeItem(at: stage.original) }

        let change = try stage.archive.detachFile(scan.entry.uid, in: stage.artifact)
        #expect(!FileLink.isPresent(scan.url), "left behind as a stray")
        #expect(try stage.archive.verifyIntegrity().isClean)

        try stage.archive.revert(change)
        #expect(Archive.linkKind(at: scan.url) == kind)
        #expect(try stage.archive.verifyIntegrity().issues.count == 1)
        if hasOriginal { #expect(originalIsUntouched(stage)) }
    }

    /// Reported, since the archive doesn't hold it, and still read: a record is the
    /// archive's own, and the next write puts a real file there.
    @Test func aLinkedRecordIsReportedAndStillReads() throws {
        let stage = try stage()
        let record = stage.root.appendingPathComponent("artifacts/letter/record.json")
        let moved = stage.folder.appendingPathComponent("record.json")
        try FileManager.default.moveItem(at: record, to: moved)
        try link(.symbolicLink, at: record, to: moved)

        let archive = try Archive.open(at: stage.root)
        #expect(
            try archive.verifyIntegrity().issues == [
                .linkedFile(
                    path: "artifacts/letter/record.json", kind: .symbolicLink, target: moved.path)
            ])
        #expect(archive.sweepFileSizes().foundNothingMissing)
        #expect(archive.artifact(withID: stage.artifact)?.title == "Letter")

        let before = try Data(contentsOf: moved)
        try archive.updateMetadata(of: stage.artifact) { $0.title = "Postcard" }
        #expect(try archive.verifyIntegrity().isClean)
        #expect(try Data(contentsOf: moved) == before)
    }

    /// Accepting the contents hashes through the link, so it must measure through it too.
    @Test func acceptingALinkedRecordRecordsItsTargetsLength() throws {
        let stage = try stage()
        let path = "artifacts/letter/record.json"
        let record = stage.root.appendingPathComponent(path)
        let moved = stage.folder.appendingPathComponent("record.json")
        try FileManager.default.moveItem(at: record, to: moved)
        try link(.symbolicLink, at: record, to: moved)

        let archive = try Archive.open(at: stage.root)
        try archive.rebaseline()
        #expect(
            try archive.verifyIntegrity().issues == [
                .linkedFile(path: path, kind: .symbolicLink, target: moved.path)
            ])
        #expect(archive.sweepFileSizes().foundNothingMissing)
    }

    /// Nothing reads a record through an alias, so it is damage and not a link that the
    /// next write puts right.
    @Test func aRecordThatIsAnAliasIsDamage() throws {
        let stage = try stage()
        let record = stage.root.appendingPathComponent("artifacts/letter/record.json")
        let moved = stage.folder.appendingPathComponent("record.json")
        try FileManager.default.moveItem(at: record, to: moved)
        try link(.alias, at: record, to: moved)

        let issues = try Archive.open(at: stage.root).verifyIntegrity().issues
        #expect(!issues.isEmpty)
        #expect(linkFindings(issues).isEmpty, "got \(issues)")
    }

    /// A check leaves a file that isn't downloaded unread; adding one has to know.
    @Test func anEvictedAliasIsReadOnlyWhenAdding() throws {
        let stage = try stage()
        let alias = stage.folder.appendingPathComponent("alias")
        try link(.alias, at: alias, to: stage.original)
        #expect(Archive.linkKind(at: alias, downloading: false, isDataless: { _ in true }) == nil)
        #expect(
            Archive.linkKind(at: alias, downloading: true, isDataless: { _ in true }) == .alias)
    }

    @Test func aStrayLinkWithNoTargetIsNamedRelativeToTheArchive() throws {
        let stage = try stage()
        try link(
            .symbolicLink, at: stage.root.appendingPathComponent("artifacts/letter/stray.txt"),
            to: stage.folder.appendingPathComponent("gone"))
        #expect(
            try stage.archive.verifyIntegrity().issues == [
                .unreferencedFile(path: "artifacts/letter/stray.txt")
            ])
    }

    // MARK: - Replace, when there was nothing to replace (#83)

    enum Gap: CaseIterable { case missing, symbolicLink, linkWithNoTarget, alias }

    @Test(arguments: Gap.allCases)
    func replaceRepairsAFileWithNoContents(_ gap: Gap) throws {
        let stage = try stage("gap-\(gap)")
        let scan = try attachScan(stage)
        switch gap {
        case .missing: try FileManager.default.removeItem(at: scan.url)
        case .symbolicLink: try swap(scan.url, for: .symbolicLink, to: stage.original)
        case .linkWithNoTarget:
            try swap(
                scan.url, for: .symbolicLink, to: stage.folder.appendingPathComponent("gone"))
        case .alias: try swap(scan.url, for: .alias, to: stage.original)
        }
        let source = try TestSupport.makeSourceFile(named: "rescan.txt", contents: "rescanned")
        func contents() -> String? {
            stage.archive.fileURL(of: scan.entry.uid, in: stage.artifact)
                .flatMap { try? String(contentsOf: $0, encoding: .utf8) }
        }

        let replace = try stage.archive.replaceFile(
            scan.entry.uid, in: stage.artifact, copyingFrom: source)
        #expect(contents() == "rescanned")
        #expect(try stage.archive.verifyIntegrity().isClean)

        let undo = try stage.archive.revert(replace)
        #expect(stage.archive.artifact(withID: stage.artifact)?.files == [scan.entry])
        #expect(
            try stage.archive.verifyIntegrity().issues == [.missingFile(path: scan.path)])

        let redo = try stage.archive.revert(undo)
        #expect(contents() == "rescanned")
        #expect(try stage.archive.verifyIntegrity().isClean)

        try stage.archive.revert(redo)
        #expect(contents() == nil)
        #expect(originalIsUntouched(stage))
    }

    /// Only a gap skips the staging. Bytes that are there and can't be kept for undo still
    /// refuse the replace.
    @Test func bytesThatCantBeSetAsideStillRefuseTheReplace() throws {
        guard geteuid() != 0 else { return }
        let stage = try stage()
        let scan = try attachScan(stage)
        let fm = FileManager.default
        try fm.setAttributes([.posixPermissions: 0], ofItemAtPath: scan.url.path)
        defer { try? fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: scan.url.path) }

        #expect(throws: (any Error).self) {
            try stage.archive.replaceFile(
                scan.entry.uid, in: stage.artifact,
                copyingFrom: TestSupport.makeSourceFile(named: "rescan.txt"))
        }
        #expect(stage.archive.artifact(withID: stage.artifact)?.files == [scan.entry])
        #expect(fm.fileExists(atPath: scan.url.path))
    }
}
