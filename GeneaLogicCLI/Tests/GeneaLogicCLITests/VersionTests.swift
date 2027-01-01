import Foundation
import Testing

@testable import GeneaLogicCLI

/// Slice 102 — `genea --version`. The stamped wording is `scripts/version.sh`'s, which
/// `scripts/version-test.sh` checks; a test run is never stamped.
@Suite struct VersionTests {

    @Test func aBuildNobodyStampedSaysSo() throws {
        #expect(try message(for: ["--version"]) == "development build")
    }

    // MARK: - In the app (slice 104)

    @Test func inTheAppItReportsTheAppsVersion() throws {
        let tool = try makeApp(version: "1.1.0-beta.1", build: "400", commit: "183b864")
        #expect(describe(tool) == "1.1.0-beta.1 (400, 183b864)")
    }

    /// Not its own stamp, which can be left over from an earlier build.
    @Test func inAnAppNobodyStampedItSaysSo() throws {
        let tool = try makeApp(version: "", build: "0", commit: "")
        #expect(describe(tool) == "development build")
    }

    @Test func throughALinkItStillFindsTheApp() throws {
        let tool = try makeApp(version: "0.1.0", build: "236", commit: "183b864")
        let link = TestSupport.makeTempDirectory().appendingPathComponent("genea")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: tool)
        #expect(describe(link) == "0.1.0 (236, 183b864)")
    }

    @Test func onItsOwnItReportsItsStamp() {
        let tool = TestSupport.makeTempDirectory().appendingPathComponent("genea")
        #expect(describe(tool) == "0.0.9 (1, stamped)")
        #expect(BuildVersion.describe(executable: nil, stamp: "s") == "s")
    }

    private func describe(_ executable: URL) -> String {
        BuildVersion.describe(executable: executable, stamp: "0.0.9 (1, stamped)")
    }

    /// The parts of an app that matter here. Returns where its `genea` is.
    private func makeApp(version: String, build: String, commit: String) throws -> URL {
        let contents = TestSupport.makeTempDirectory()
            .appendingPathComponent("GeneaLogic.app/Contents", isDirectory: true)
        let helpers = contents.appendingPathComponent("Helpers", isDirectory: true)
        try FileManager.default.createDirectory(at: helpers, withIntermediateDirectories: true)
        let info = [
            "CFBundleVersion": build, "GeneaLogicVersion": version, "GeneaLogicCommit": commit,
        ]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: contents.appendingPathComponent("Info.plist"))
        let tool = helpers.appendingPathComponent("genea")
        try Data().write(to: tool)
        return tool
    }

    private func message(for arguments: [String]) throws -> String {
        let error = try #require(throws: (any Error).self) {
            _ = try GeneaLogicCLI.parseAsRoot(arguments)
        }
        return GeneaLogicCLI.message(for: error)
    }
}
