import Foundation
import GeneaLogicSample

/// The UI tests' launch (slice 89): `-GeneaLogicUITest YES` on the command line.
///
/// A UI test runs the real app, with the developer's own bundle id and sandbox container.
/// Launched plainly it would restore their windows, list their recents and open the
/// sample they hand-test in, so the audit's findings would depend on the machine. In this
/// mode the app keeps everything `ArchiveBookmarks` stores (bookmarks, recents, window
/// states and frames) in a throwaway defaults suite, emptied at launch; tells the system's
/// recents nothing; and opens a freshly built sample from the container's temporary
/// folder. Window restore is skipped by the other argument the tests pass,
/// `-ApplePersistenceIgnoreState YES`.
nonisolated enum UITestLaunch {
    static let argument = "-GeneaLogicUITest"

    /// Read from the command line, not the defaults: the argument domain would also
    /// answer for a value someone once wrote to the app's real defaults.
    static let isActive = isActive(in: CommandLine.arguments)

    /// Whether `arguments` turn the mode on: the flag followed by `YES`, as a scheme's
    /// arguments pass a default. `-GeneaLogicUITest NO` leaves it off.
    static func isActive(in arguments: [String]) -> Bool {
        guard let index = arguments.firstIndex(of: argument), index + 1 < arguments.count
        else { return false }
        return arguments[index + 1] == "YES"
    }

    static let suiteName = "app.genealogic.GeneaLogic.uitest"

    /// The mode's defaults, emptied.
    static func freshDefaults(suiteName: String = suiteName) -> UserDefaults {
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        return defaults
    }

    /// Where the mode's sample is built, under `base` (the container's temporary folder);
    /// emptied first, so each launch audits the sample as `SampleArchive` builds it.
    static func freshSampleLocation(
        in base: URL = FileManager.default.temporaryDirectory
    ) -> URL {
        let folder = base.appendingPathComponent("GeneaLogicUITest", isDirectory: true)
        try? FileManager.default.removeItem(at: folder)
        return folder.appendingPathComponent("Sample", isDirectory: true)
            .appendingPathComponent(SampleArchive.fileName, isDirectory: true)
    }
}

/// The system's recents, told nothing: the UI tests' (`UITestLaunch`).
struct NoSystemRecents: SystemRecents {
    func note(_ url: URL) {}
    func clear() {}
    func reach() {}
}
