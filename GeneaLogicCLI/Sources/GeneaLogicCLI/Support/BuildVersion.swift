import CBuildVersion
import Foundation

/// What `genea --version` prints.
///
/// The app ships `genea` in its `Contents/Helpers`, and there it reports **the app's**
/// version (slice 104). Its own stamp can be an older build's: Xcode caches this package's
/// manifest, which is where the stamp is read from the environment.
enum BuildVersion {
    static let current = describe(
        executable: Bundle.main.executableURL, stamp: String(cString: genealogic_build_version()))

    /// - Parameter stamp: what this executable was compiled with, for one that is on its own.
    static func describe(executable: URL?, stamp: String) -> String {
        executable.flatMap(versionOfApp(around:)) ?? stamp
    }

    /// `nil` when `executable` is not in an app that says its version the way ours does.
    private static func versionOfApp(around executable: URL) -> String? {
        // Run through the link in `/usr/local/bin`, the path is the link's.
        let helpers = executable.resolvingSymlinksInPath().deletingLastPathComponent()
        let contents = helpers.deletingLastPathComponent()
        guard helpers.lastPathComponent == "Helpers", contents.lastPathComponent == "Contents",
            let data = try? Data(contentsOf: contents.appendingPathComponent("Info.plist")),
            let plist = try? PropertyListSerialization.propertyList(from: data, format: nil),
            let info = plist as? [String: Any],
            // `scripts/version.sh` fills these in. They are there, and empty, in a build that
            // didn't go through it.
            let version = info["GeneaLogicVersion"] as? String,
            let commit = info["GeneaLogicCommit"] as? String,
            let build = info["CFBundleVersion"] as? String
        else { return nil }
        guard !version.isEmpty, !commit.isEmpty else { return "development build" }
        return "\(version) (\(build), \(commit))"
    }
}
