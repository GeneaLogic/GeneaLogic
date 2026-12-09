import Foundation
import GeneaLogicArchive
import Testing

/// Slice 90 (#113): a name from a record becomes one path component, and a destination
/// built from such components can't leave its folder.
@Suite struct LocalFileNameTests {

    @Test(arguments: [
        ("scan.jpg", "scan.jpg"),
        ("a/b.jpg", "a:b.jpg"),
        // Finder's `1/2 scan.jpg` as it is stored: left as it is.
        ("1:2 scan.jpg", "1:2 scan.jpg"),
        ("../../escape.txt", ":..:escape.txt"),
        ("/etc/passwd", ":etc:passwd"),
        (".hidden", "hidden"),
        ("...", "fallback.pdf"),
        ("a\0b.txt", "ab.txt"),
        ("Brief an Großmutter.pdf", "Brief an Großmutter.pdf"),
        ("a?b#c%20.jpg", "a?b#c%20.jpg"),
        (".", "fallback.pdf"),
        ("..", "fallback.pdf"),
        ("", "fallback.pdf"),
        ("\0", "fallback.pdf"),
    ])
    func aNameBecomesOneComponent(name: String, expected: String) {
        #expect(LocalFileName.component(name, fallback: "fallback.pdf") == expected)
    }

    @Test func aFallbackIsReducedToo() {
        #expect(LocalFileName.component("..", fallback: "a/b") == "a:b")
        #expect(LocalFileName.component("..", fallback: "..") == "file")
        #expect(LocalFileName.component("", fallback: "") == "file")
    }

    @Test func reducedComponentsLandWhereAsked() throws {
        let folder = URL(fileURLWithPath: "/tmp/GeneaLogicPreview", isDirectory: true)
        let id = LocalFileName.component("../../x", fallback: "file")
        let name = LocalFileName.component("../../escape.txt", fallback: "file")
        let url = try #require(LocalFileName.url(in: folder, components: [id, name]))
        #expect(
            url.deletingLastPathComponent().deletingLastPathComponent()
                == folder.standardizedFileURL)
        #expect(url.lastPathComponent == ":..:escape.txt")

        let odd = try #require(
            LocalFileName.url(in: folder, components: ["FIL-1", "a?b#c%20 1:2.jpg"]))
        #expect(odd.lastPathComponent == "a?b#c%20 1:2.jpg")
    }

    /// On Darwin, standardizing drops `/private` only from a path that exists, so a
    /// destination not yet written must still match a folder under `/private`.
    @Test func aFolderUnderPrivateTakesANewDestination() throws {
        let folder = URL(fileURLWithPath: "/private/var/tmp", isDirectory: true)
        let name = "never-written-\(UUID().uuidString)"
        let url = try #require(LocalFileName.url(in: folder, components: ["FIL-1", name]))
        #expect(url.lastPathComponent == name)
        #expect(url.deletingLastPathComponent().lastPathComponent == "FIL-1")
    }

    @Test(arguments: [
        ["..", "x"],
        ["FIL-1", ".."],
        ["FIL-1", "."],
        ["FIL-1", ""],
        ["FIL-1", "a/b"],
        ["FIL-1", ".hidden"],
        ["../..", "x"],
        ["a\0b"],
        [],
    ])
    func anUnreducedComponentIsRefused(components: [String]) {
        let folder = URL(fileURLWithPath: "/tmp/GeneaLogicPreview", isDirectory: true)
        #expect(LocalFileName.url(in: folder, components: components) == nil)
    }
}
