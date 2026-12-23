import AppKit

/// The system's recent documents for this app, behind the Dock menu; each one noted also
/// joins Apple ▸ Recent Items, which is every app's. Told of what `ArchiveBookmarks` opens
/// and of Clear Menu, never read for the app's own menu (slice 85b): an ad-hoc signed build
/// loses the system's list at every rebuild, and it can't be observed. A seam, so a test
/// doesn't write to the developer's own list.
///
/// **No removal of one archive.** AppKit has none, and clearing the list and noting the
/// rest again lost what AppKit couldn't hand back: everything from before a rebuild (in the
/// hand-test), and presumably an archive on a drive that isn't connected. The system's list
/// keeps a removed recent until it ages out or Clear Menu, as Apple ▸ Recent Items does.
@MainActor
protocol SystemRecents {
    /// Puts an archive at the front. Needs its sandbox access.
    func note(_ url: URL)
    /// Empties this app's list (Clear Menu). Apple ▸ Recent Items keeps its entries.
    func clear()
    /// Gives the app access to the archives in its list, until it quits (slice 100, #89).
    ///
    /// Apple ▸ Recent Items runs in the frontmost app, and macOS opens the chosen archive on
    /// that app's behalf. So with GeneaLogic in front, one it had no access to was refused
    /// before the app was told anything: no window, no error.
    ///
    /// Only what is in the list: after Clear Menu, Apple ▸ Recent Items still shows archives
    /// that this no longer reaches, and choosing one with GeneaLogic in front does nothing
    /// until it is opened another way.
    func reach()
}

/// The real list. Choosing from it arrives as an ordinary open
/// (`AppDelegate.application(_:open:)`), with access, so it needs no
/// `NSDocumentController` subclass.
struct SharedSystemRecents: SystemRecents {
    private var controller: NSDocumentController { .shared }

    func note(_ url: URL) {
        controller.noteNewRecentDocumentURL(url)
    }

    func clear() {
        controller.clearRecentDocuments(nil)
    }

    /// AppKit's bookmarks extend the sandbox when they are resolved, and reading the list
    /// resolves them. An app with AppKit's own Open Recent menu gets this as the menu fills;
    /// this app has its own (slice 85b), so nothing read the list. An archive on a drive that
    /// isn't connected is left out, and the drive isn't mounted.
    func reach() {
        _ = controller.recentDocumentURLs
    }
}
