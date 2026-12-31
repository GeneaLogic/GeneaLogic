import AppKit

/// The version `scripts/version.sh` stamped on this build (slice 102).
///
/// There is none on a build that didn't go through the script: Xcode's Run button, a plain
/// `xcodebuild`, a test. Those carry the project's placeholder, `0.0.0 (0)`, which ranks
/// below every release.
struct BuildVersion: Equatable {
    /// In full, so `1.1.0-beta.1` where `CFBundleShortVersionString` has only `1.1.0`.
    let version: String
    let build: String
    let commit: String

    /// This app's, or `nil` for a development build.
    static let current = BuildVersion(info: Bundle.main.infoDictionary ?? [:])

    init?(info: [String: Any]) {
        // Info.plist always has our two keys; unstamped, they are empty.
        guard let version = info["GeneaLogicVersion"] as? String, !version.isEmpty,
            let commit = info["GeneaLogicCommit"] as? String, !commit.isEmpty,
            let build = info["CFBundleVersion"] as? String
        else { return nil }
        self.version = version
        self.build = build
        self.commit = commit
    }

    /// What the standard About panel is given. It draws the two as `Version A (B)`, and A
    /// alone, without the word, when B is empty.
    static func aboutPanelOptions(
        for version: BuildVersion?
    ) -> [NSApplication.AboutPanelOptionKey: Any] {
        guard let version else {
            return [
                .applicationVersion: String(localized: "Development build"), .version: "",
            ]
        }
        return [
            .applicationVersion: version.version,
            .version: "\(version.build), \(version.commit)",
        ]
    }
}
