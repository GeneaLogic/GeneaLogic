import Foundation
import GeneaLogicModel
import Testing

/// Slice 91 — a value the engine joins into a path is refused at decode unless it stays
/// in its folder: every id, a file entry's `path`, a trash entry's `originalSlug`, and a
/// manifest entry's `path`.
@Suite struct PathComponentTests {

    // MARK: - The rule

    @Test(arguments: ["", ".", "..", "a/b", "/", "../x", "a\u{0}b", "/\u{301}"])
    func refusedComponents(_ value: String) {
        #expect(!PathComponent.isSafe(value))
    }

    /// Containment, not tidiness: each of these stays inside its folder.
    @Test(arguments: [
        "PER-1", "1:2.jpg", ".hidden", "...", "a\\b", "e\u{301}", "שלום", "record.json",
    ])
    func acceptedComponents(_ value: String) {
        #expect(PathComponent.isSafe(value))
    }

    @Test(arguments: ["artifacts/a/b.jpg", "manifest.json", "schema/genealogic-archive-1.0.md"])
    func acceptedRelativePaths(_ path: String) {
        #expect(PathComponent.isSafeRelativePath(path))
    }

    @Test(arguments: [
        "", "/abs", "artifacts/../x", "artifacts//x", "artifacts/a/", "./a", "..", "a/\u{0}",
    ])
    func refusedRelativePaths(_ path: String) {
        #expect(!PathComponent.isSafeRelativePath(path))
    }

    @Test(arguments: ["record.json", "Record.JSON", "RECORD.json"])
    func recordJSONIsReservedUnderCaseFold(_ name: String) {
        #expect(PathComponent.isReservedInArtifactFolder(name))
    }

    @Test func otherNamesAreNotReserved() {
        #expect(!PathComponent.isReservedInArtifactFolder("record.json.bak"))
        #expect(!PathComponent.isReservedInArtifactFolder("manifest.json"))
    }

    // MARK: - The decoders

    private func decode<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
        try GeneaLogicJSON.decoder.decode(T.self, from: Data(json.utf8))
    }

    private func fileEntryJSON(uid: String = "FIL-1", path: String) -> String {
        let path = path.replacingOccurrences(of: "\u{0}", with: "\\u0000")
        return
            #"{"uid":"\#(uid)","path":"\#(path)","originalName":"x","role":"access-copy","format":"JPEG","byteLength":1,"sha256":"ab"}"#
    }

    @Test(arguments: ["../x", "..", "", "a/b"])
    func anIdThatLeavesItsFolderDoesNotDecode(_ raw: String) {
        #expect(throws: DecodingError.self) { try decode(ArtifactID.self, "\"\(raw)\"") }
        #expect(throws: DecodingError.self) { try decode(PersonID.self, "\"\(raw)\"") }
    }

    @Test func aWellFormedIdDecodes() throws {
        #expect(try decode(ArtifactID.self, #""ART-1""#) == "ART-1")
    }

    @Test(arguments: ["../other/record.json", "..", "record.json", "Record.JSON", "a\u{0}"])
    func aFilePathThatLeavesItsFolderDoesNotDecode(_ path: String) {
        #expect(throws: DecodingError.self) {
            try decode(FileEntry.self, fileEntryJSON(path: path))
        }
    }

    @Test func aFileEntryWithAHostileUidDoesNotDecode() {
        #expect(throws: DecodingError.self) {
            try decode(FileEntry.self, fileEntryJSON(uid: "../../x", path: "a.jpg"))
        }
    }

    @Test func aFileEntryRoundTrips() throws {
        let entry = FileEntry(
            uid: "FIL-1", path: "1:2 scan.jpg", originalName: "1:2 scan.jpg", role: .accessCopy,
            format: "JPEG", byteLength: 1, sha256: "ab")
        let data = try GeneaLogicJSON.encoder.encode(entry)
        #expect(try GeneaLogicJSON.decoder.decode(FileEntry.self, from: data) == entry)
    }

    @Test func aTrashSlugThatLeavesItsFolderDoesNotDecode() throws {
        #expect(throws: DecodingError.self) {
            try decode(
                ArtifactTrashInfo.self, #"{"uid":"ART-1","title":"t","originalSlug":"../../x"}"#)
        }
        #expect(
            try decode(
                ArtifactTrashInfo.self, #"{"uid":"ART-1","title":"t","originalSlug":"deed"}"#
            )
            .originalSlug == "deed")
    }

    @Test(arguments: ["../escape", "/etc/passwd", "artifacts/../../x", "artifacts//x"])
    func aManifestPathThatLeavesTheRootDoesNotDecode(_ path: String) {
        #expect(throws: DecodingError.self) {
            try decode(ManifestEntry.self, #"{"path":"\#(path)","sha256":"ab","byteLength":1}"#)
        }
    }

    @Test func aManifestPathInsideTheRootDecodes() throws {
        let entry = try decode(
            ManifestEntry.self, #"{"path":"artifacts/deed/scan.jpg","sha256":"ab","byteLength":1}"#)
        #expect(entry.path == "artifacts/deed/scan.jpg")
    }
}
