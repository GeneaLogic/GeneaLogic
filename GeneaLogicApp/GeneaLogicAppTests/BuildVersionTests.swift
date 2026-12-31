import AppKit
import Testing

@testable import GeneaLogicApp

/// Slice 102 — what a build says it is.
@Suite struct BuildVersionTests {

    private func options(_ info: [String: Any]) -> [String?] {
        let options = BuildVersion.aboutPanelOptions(for: BuildVersion(info: info))
        return [options[.applicationVersion] as? String, options[.version] as? String]
    }

    @Test func aReleaseShowsItsBuildAndCommit() {
        #expect(
            options([
                "CFBundleShortVersionString": "0.1.0", "CFBundleVersion": "236",
                "GeneaLogicVersion": "0.1.0", "GeneaLogicCommit": "183b864",
            ]) == ["0.1.0", "236, 183b864"])
    }

    /// Apple's own key has only the numbers of a beta's version.
    @Test func aBetaShowsItsWholeVersion() {
        #expect(
            options([
                "CFBundleShortVersionString": "1.1.0", "CFBundleVersion": "400",
                "GeneaLogicVersion": "1.1.0-beta.1", "GeneaLogicCommit": "183b864",
            ]) == ["1.1.0-beta.1", "400, 183b864"])
    }

    @Test func aBuildNobodyStampedSaysSo() {
        #expect(
            options([
                "CFBundleShortVersionString": "0.0.0", "CFBundleVersion": "0",
                "GeneaLogicVersion": "", "GeneaLogicCommit": "",
            ]) == ["Development build", ""])
    }

    /// The test host is built without the script, so it is what Xcode's Run button makes.
    /// It must rank below every release.
    @Test func theProjectsOwnVersionIsThePlaceholder() {
        let info = Bundle.main.infoDictionary
        #expect(info?["CFBundleShortVersionString"] as? String == "0.0.0")
        #expect(info?["CFBundleVersion"] as? String == "0")
        // Present and empty: a key that went missing would hide a release's version too.
        #expect(info?["GeneaLogicVersion"] as? String == "")
        #expect(info?["GeneaLogicCommit"] as? String == "")
        #expect(BuildVersion.current == nil)
    }
}
