import Foundation
import Testing

@testable import GeneaLogicApp

/// Slice 89 — the UI tests' launch keeps what it stores away from the developer's own.
@MainActor
@Suite final class UITestLaunchTests {
    private let suiteName = "genealogic-uitest-launch-tests-\(UUID().uuidString)"

    deinit {
        UserDefaults().removePersistentDomain(forName: suiteName)
    }

    @Test func itsDefaultsStartEmpty() throws {
        let earlier = try #require(UserDefaults(suiteName: suiteName))
        earlier.set(["/somewhere/Old.genea"], forKey: "recentArchivePaths")

        let defaults = UITestLaunch.freshDefaults(suiteName: suiteName)
        #expect(defaults.object(forKey: "recentArchivePaths") == nil)
        #expect(
            ArchiveBookmarks(defaults: defaults, systemRecents: NoSystemRecents()).recents.isEmpty)
    }

    @Test func anOpenIsRecordedInItsDefaultsOnly() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("genealogic-uitest-launch-\(UUID().uuidString)")
        let archive = root.appending(path: "One.genea", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: archive, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let standardBefore = UserDefaults.standard.stringArray(forKey: "recentArchivePaths")

        let defaults = UITestLaunch.freshDefaults(suiteName: suiteName)
        ArchiveBookmarks(defaults: defaults, systemRecents: NoSystemRecents()).remember(archive)

        #expect(
            defaults.stringArray(forKey: "recentArchivePaths") == [archive.standardizedFileURL.path]
        )
        #expect(UserDefaults.standard.stringArray(forKey: "recentArchivePaths") == standardBefore)
    }

    /// Under a folder of the test's own: the default is the one a running audit opens
    /// its sample from.
    @Test func itsSampleIsBuiltFresh() throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("genealogic-uitest-sample-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: base) }
        let first = UITestLaunch.freshSampleLocation(in: base)
        try FileManager.default.createDirectory(at: first, withIntermediateDirectories: true)

        let second = UITestLaunch.freshSampleLocation(in: base)
        #expect(second == first)
        #expect(second.path.hasPrefix(base.path))
        #expect(!FileManager.default.fileExists(atPath: second.path))
    }

    @Test func onlyYesTurnsTheModeOn() {
        #expect(UITestLaunch.isActive(in: ["GeneaLogic", "-GeneaLogicUITest", "YES"]))
        #expect(!UITestLaunch.isActive(in: ["GeneaLogic", "-GeneaLogicUITest", "NO"]))
        #expect(!UITestLaunch.isActive(in: ["GeneaLogic", "-GeneaLogicUITest"]))
        #expect(!UITestLaunch.isActive(in: ["GeneaLogic"]))
    }

    @Test func anOrdinaryLaunchIsNotTheUITests() {
        #expect(!UITestLaunch.isActive)
    }
}
