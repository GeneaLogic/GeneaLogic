import Darwin
import Foundation
import os

/// Persists **app-scoped security-scoped bookmarks** for the archives the user has
/// opened, so access (and the windows themselves) can survive relaunch — a restored
/// `URL` window-value carries no live sandbox scope, so we re-derive one from a
/// bookmark (ARCHITECTURE.md §7). Requires the
/// `com.apple.security.files.bookmarks.app-scope` entitlement.
///
/// Two concerns, deliberately separate:
///   - **`bookmarks`** (`path → Data`) is the *access* mechanism — the source of
///     truth that `ArchiveAccessStore.restore` resolves on window restore /
///     reopen. Pruned only when a bookmark fails to resolve (archive deleted).
///   - **`recents`** (ordered `[path]`) is the *display* list behind File ▸ Open
///     Recent. "Clear Menu" empties it but leaves the bookmarks intact, so an
///     already-open (or restoring) window can still re-acquire access. The system's own
///     recents (the Dock menu, and Apple ▸ Recent Items) are told of each open and of
///     Clear Menu, not of a removal (`SystemRecents`, slice 85b).
///   - **window states** are how each archive's window was left (slice 85), keyed by
///     the archive's file identity rather than its path (`identity(of:)`). They don't
///     share the bookmarks' lifetime: only the cap below drops one.
///
/// All paths are standardized file-URL paths (`url.standardizedFileURL.path`).
/// Backed by `UserDefaults`; tiny and synchronous, fine for the handful of archives
/// a user keeps.
@MainActor
@Observable
final class ArchiveBookmarks {
    /// In the UI tests' launch, a throwaway store (`UITestLaunch`).
    static let shared =
        UITestLaunch.isActive
        ? ArchiveBookmarks(defaults: UITestLaunch.freshDefaults(), systemRecents: NoSystemRecents())
        : ArchiveBookmarks(systemRecents: SharedSystemRecents())

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let systemRecents: any SystemRecents
    /// Whether the process can write to an archive now (slice 93): a test's stand-in, or
    /// `processCanWrite`.
    @ObservationIgnored private let canWriteProbe: @MainActor (URL) -> Bool
    @ObservationIgnored private let bookmarksKey = "archiveBookmarks"
    @ObservationIgnored private let recentsKey = "recentArchivePaths"
    @ObservationIgnored private let recentsLimit = 10
    @ObservationIgnored private let windowStatesKey = "archiveWindowStates"
    /// How many archives' window states are kept, the most recently opened first. Nothing
    /// else drops one (see `forget`), so this is what bounds them.
    @ObservationIgnored private let windowStatesLimit: Int
    /// The stored records, encoded, read from `defaults` once. A write re-encodes only its
    /// own record: a selection step writes one.
    @ObservationIgnored private var windowStatesCache: [String: Data]?

    /// Access taken by `reachRecentItems`, by bookmark path: separate from a window's, which
    /// `ArchiveAccessStore` starts and stops itself.
    @ObservationIgnored private var reached: [String: URL] = [:]

    /// The recent archives' standardized paths, most-recent-first. Observed source
    /// of truth for File ▸ Open Recent (so the menu updates live), mirrored into
    /// `UserDefaults` on every change.
    private(set) var recents: [String]

    init(
        defaults: UserDefaults = .standard, systemRecents: any SystemRecents,
        windowStatesLimit: Int = 100,
        canWrite: @escaping @MainActor (URL) -> Bool = ArchiveBookmarks.processCanWrite
    ) {
        self.defaults = defaults
        self.systemRecents = systemRecents
        self.canWriteProbe = canWrite
        self.windowStatesLimit = windowStatesLimit
        self.recents = defaults.stringArray(forKey: recentsKey) ?? []
    }

    // MARK: - Write access (slice 93)

    /// Whether this process can write to the archive at `url` now: `access(W_OK)`, which
    /// answers for the sandbox's grants as well as the file system's permissions.
    nonisolated static func processCanWrite(_ url: URL) -> Bool {
        Darwin.access(url.standardizedFileURL.path, W_OK) == 0
    }

    /// Whether this process can write to the archive at `url` now. A bookmark is saved only
    /// while it can (#88): one minted under read-only access grants read-only access, and
    /// every open through it fails at the archive's lock.
    func canWrite(_ url: URL) -> Bool { canWriteProbe(url) }

    // MARK: - Recording

    /// Records `url` as opened: stores a fresh app-scoped security-scoped bookmark
    /// for it and moves it to the front of the recents list (de-duplicated, capped).
    /// Best-effort — a bookmark that can't be created (e.g. a transient I/O error)
    /// simply isn't persisted; the in-session live scope still works.
    ///
    /// **Not without write access** (slice 93): it would replace a good bookmark with one
    /// that can't open the archive, and list an archive that can't be opened.
    func remember(_ url: URL) {
        let key = url.standardizedFileURL.path
        guard canWrite(url) else {
            accessLog.debug("no bookmark from read-only access: \(key, privacy: .public)")
            return
        }
        if let data = try? url.bookmarkData(
            options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
        {
            var all = bookmarkData()
            all[key] = data
            setBookmarkData(all)
        }
        moveToFront(key)
        systemRecents.note(url)
    }

    /// Moves an already-recorded archive to the front of the recents list **without**
    /// touching its bookmark — the "opened again from Open Recent" bump (TextEdit-style).
    /// `ArchiveAccessStore.reopenRecent` calls it once it holds access (a reopen records no
    /// new bookmark, unlike `acquire`/`remember`).
    func promote(_ url: URL) {
        // Nothing there: the archive moved, and its bookmark followed it. The window that
        // opens says so, and a dead path mustn't be told to the system.
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        // Nor one held read-only: the system's list saves its own bookmark from the access
        // in hand, and the Dock would then reopen it read-only (slice 93's `/code-review`).
        guard canWrite(url) else { return }
        moveToFront(url.standardizedFileURL.path)
        systemRecents.note(url)
    }

    /// Tells the system's list (the Dock menu) that a restored archive is now at `url`,
    /// leaving the app's own list as it is: a restore doesn't promote. The system's entry
    /// takes the new name, with no second entry, but goes to the front — its list has no
    /// rename (85c's hand-test). Needs `url`'s sandbox access.
    func noteMove(to url: URL) {
        guard canWrite(url) else { return }
        systemRecents.note(url)
    }

    // MARK: - Reaching what Apple ▸ Recent Items lists (slice 100, #89)

    /// Gives the app access, until it quits, to the archives Apple ▸ Recent Items may list.
    /// That menu runs in the frontmost app, and macOS opens the chosen archive on that app's
    /// behalf. So with GeneaLogic in front, one it had no access to was refused before the
    /// app was told anything: no window, no error.
    ///
    /// Through the system's list, which has archives removed from the recents, and through
    /// the bookmarks here, which outlast Clear Menu. Apple's menu keeps both, and choosing an
    /// archive there is asking for it.
    ///
    /// **Every bookmark is resolved again each time**, and its new access replaces the old: a
    /// drive may have been reconnected since, or the archive moved. Off the main actor, since
    /// one on a network drive that has stopped answering can take as long as it likes. One
    /// that doesn't resolve is left alone, not pruned as `resolve` would: its archive may be on
    /// a drive that isn't connected, which this must not mount. One in the Trash isn't
    /// reached, as `resolveRecent` doesn't open it there.
    func reachRecentItems() async {
        systemRecents.reach()
        let saved = bookmarkData()
        let found = await Self.locate(saved)
        let current = bookmarkData()
        for key in saved.keys {
            // Removed or replaced meanwhile: its access has ended, or the next call takes it.
            guard current[key] == saved[key] else { continue }
            let old = reached.removeValue(forKey: key)
            if let url = found[key], url.startAccessingSecurityScopedResource() {
                reached[key] = url
            }
            // After the new one starts, so an archive reached throughout never lapses.
            old?.stopAccessingSecurityScopedResource()
        }
    }

    /// Where the archives behind these bookmarks are now, without mounting a drive.
    @concurrent
    private nonisolated static func locate(_ saved: [String: Data]) async -> [String: URL] {
        saved.compactMapValues { data in
            var isStale = false
            let url = try? URL(
                resolvingBookmarkData: data,
                options: [.withSecurityScope, .withoutMounting, .withoutUI],
                relativeTo: nil, bookmarkDataIsStale: &isStale)
            return url.flatMap { isInTrash($0) ? nil : $0 }
        }
    }

    /// Where `reachRecentItems` last reached the archive bookmarked at `url`, if it did.
    func reachedLocation(of url: URL) -> URL? { reached[url.standardizedFileURL.path] }

    /// Ends the access `reachRecentItems` took to an archive whose bookmark is going.
    private func endReach(_ key: String) {
        reached.removeValue(forKey: key)?.stopAccessingSecurityScopedResource()
    }

    /// Front-inserts `key` into the recents list, de-duplicated and capped.
    private func moveToFront(_ key: String) {
        var paths = recents
        paths.removeAll { $0 == key }
        paths.insert(key, at: 0)
        if paths.count > recentsLimit { paths = Array(paths.prefix(recentsLimit)) }
        setRecents(paths)
    }

    // MARK: - Resolving

    /// Resolves the persisted bookmark for `url`'s path back into a security-scoped
    /// URL (the caller is responsible for `startAccessingSecurityScopedResource()`).
    /// Refreshes a stale bookmark in place. Returns `nil` — and prunes the entry —
    /// if there's no bookmark or it no longer resolves (archive moved away/deleted).
    func resolve(_ url: URL) -> URL? {
        let key = url.standardizedFileURL.path
        guard let data = bookmarkData()[key] else { return nil }

        var isStale = false
        guard
            let resolved = try? URL(
                resolvingBookmarkData: data, options: [.withSecurityScope],
                relativeTo: nil, bookmarkDataIsStale: &isStale)
        else {
            forget(pathKey: key)
            return nil
        }

        if isStale { refresh(key, from: resolved) }
        return resolved
    }

    /// Re-mints a stale bookmark from the URL it resolved to, so the next launch starts
    /// fresh. **Under that URL's own access, and only if it writes** (slice 93): minted
    /// without starting it, the new bookmark took whatever access the process had then,
    /// the likelier way a read-only one replaced a good one (#88). A stale bookmark that
    /// still resolves is better kept than replaced by a worse one.
    private func refresh(_ key: String, from resolved: URL) {
        let started = resolved.startAccessingSecurityScopedResource()
        defer { if started { resolved.stopAccessingSecurityScopedResource() } }
        guard canWrite(resolved) else {
            accessLog.debug("stale bookmark kept, no write access: \(key, privacy: .public)")
            return
        }
        guard
            let refreshed = try? resolved.bookmarkData(
                options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
        else { return }
        var all = bookmarkData()
        all[key] = refreshed
        setBookmarkData(all)
    }

    /// A recent, resolved to reopen it: the security-scoped URL to start access on, and
    /// where to open the archive.
    struct ResolvedRecent {
        let scoped: URL
        let location: URL
    }

    /// Resolves a **recent** to reopen it, following the archive if it has moved: when its
    /// bookmark finds it somewhere else, the bookmark and the recent take that path, so the
    /// archive opens where it is. `nil` when there is nothing to open: no bookmark, one that
    /// no longer resolves (and the entry is pruned, as `resolve` does), or an archive moved
    /// to the Trash, which is left listed in case it is put back. Its recent keeps its place;
    /// a reopen promotes it, a restore doesn't.
    ///
    /// Only a move the bookmark saw: one resolves by path first, so an archive put at the
    /// old path is the one that opens, as before. And only a move: a path spelled another
    /// way for the same folder (`/var` and `/private/var`, a firmlink) keeps its key, by
    /// file identity, so one archive never gets two window values.
    func resolveRecent(_ url: URL) -> ResolvedRecent? {
        guard let resolved = resolve(url) else { return nil }
        let old = url.standardizedFileURL.path
        let new = resolved.standardizedFileURL.path
        guard new != old else { return ResolvedRecent(scoped: resolved, location: url) }
        // Opening it there would edit an archive that emptying the Trash destroys.
        guard !Self.isInTrash(resolved) else { return nil }
        let started = resolved.startAccessingSecurityScopedResource()
        let moved = Self.identity(of: URL(fileURLWithPath: old)) != Self.identity(of: resolved)
        if started { resolved.stopAccessingSecurityScopedResource() }
        guard moved else { return ResolvedRecent(scoped: resolved, location: url) }
        // The old path's bookmark moves to the new one, unless the new path has its own: an
        // open there (a Finder double-click at launch) minted a fresher one (85c's
        // `/code-review`).
        var all = bookmarkData()
        let carried = all.removeValue(forKey: old)
        if all[new] == nil { all[new] = carried }
        setBookmarkData(all)
        // Nothing is bookmarked at the old path now; the caller holds its own access.
        endReach(old)
        // The new path takes the old one's place: a restore doesn't promote, and a reopen
        // brings it to the front itself (slice 85c). One already listed keeps its own place,
        // and a cleared menu stays cleared.
        if recents.contains(new) {
            setRecents(recents.filter { $0 != old })
        } else {
            setRecents(recents.map { $0 == old ? new : $0 })
        }
        // The system's entry keeps working, its bookmark following the move, but it keeps the
        // old name until it is told the new path (85c's hand-test). The caller tells it,
        // holding access: `noteMove`.
        return ResolvedRecent(scoped: resolved, location: resolved)
    }

    /// Whether `url` is in a Trash: the home folder's, or a volume's `.Trashes`.
    nonisolated static func isInTrash(_ url: URL) -> Bool {
        url.standardizedFileURL.pathComponents.contains { $0 == ".Trash" || $0 == ".Trashes" }
    }

    // MARK: - Recents (Open Recent menu)

    /// The recent archives, most-recent-first, as URLs for the Open Recent menu.
    func recentURLs() -> [URL] {
        recents.map { URL(fileURLWithPath: $0) }
    }

    /// Clears the Open Recent list. Bookmarks are intentionally **kept** so any
    /// window still open (or restoring) can re-acquire access.
    func clearRecents() {
        setRecents([])
        systemRecents.clear()
    }

    /// Takes one archive out of the recents (the welcome window's Remove from Recents). Its
    /// bookmark goes too, unless the archive `isOpen`: its window restores through it. The
    /// system's lists keep it (`SystemRecents`).
    func removeRecent(_ url: URL, isOpen: Bool) {
        let key = url.standardizedFileURL.path
        setRecents(recents.filter { $0 != key })
        guard !isOpen else { return }
        endReach(key)
        var all = bookmarkData()
        all[key] = nil
        setBookmarkData(all)
    }

    /// Drops a single path from both the recents list and the bookmark store —
    /// used when a resolve fails, so a vanished archive stops haunting the menu.
    ///
    /// **Window states are left alone** (slice 85's `/code-review`). One is keyed by its
    /// archive's identity, so it can't be inherited by whatever takes this path, and a path
    /// can't say which record was this archive's anyway: a record moved away from it is not
    /// re-pathed until it is reopened. Removing a recent mustn't reset the archive's window,
    /// and a bookmark that fails to resolve may only be on a drive that isn't mounted.
    func forget(pathKey key: String) {
        setRecents(recents.filter { $0 != key })
        endReach(key)

        var all = bookmarkData()
        all[key] = nil
        setBookmarkData(all)
    }

    // MARK: - Window state (slice 85)

    /// How the archive with this identity (`identity(of:)`) was left on this Mac, or `nil`
    /// if it is new here.
    func windowState(forIdentity identity: String) -> WindowState? {
        guard let data = windowStates()[identity] else { return nil }
        return (try? JSONDecoder().decode(StoredWindowState.self, from: data))?.state
    }

    /// Records how the archive with this identity was left, and that it was just opened.
    /// Past the cap, the least recently opened records go.
    func setWindowState(_ state: WindowState, forIdentity identity: String) {
        var states = windowStates()
        guard let data = try? JSONEncoder().encode(StoredWindowState(state: state, opened: .now))
        else { return }
        states[identity] = data
        if states.count > windowStatesLimit {
            let decoded = states.compactMapValues {
                try? JSONDecoder().decode(StoredWindowState.self, from: $0)
            }
            let oldest = decoded.sorted { $0.value.opened > $1.value.opened }
                .dropFirst(windowStatesLimit)
            for (evicted, _) in oldest { states[evicted] = nil }
            // A record that no longer decodes has no date to sort by; it goes first.
            for key in states.keys where decoded[key] == nil { states[key] = nil }
        }
        setWindowStates(states)
    }

    /// The key an archive's window state is stored under: its **file identity**, the
    /// volume's UUID and the folder's inode, or its path where the volume gives none.
    ///
    /// A move or rename on the volume keeps the identity, and a copy doesn't get it. So a
    /// moved archive keeps its state, and a Finder copy starts fresh, as does another
    /// archive put where a moved one used to be. A cross-volume move or a restore from
    /// backup starts fresh too, the accepted cost.
    ///
    /// Not through the bookmarks, which looked like the same thing: a bookmark resolves by
    /// **path** first, so an archive placed at a moved one's old path would inherit its
    /// state. Nor the kernel's document identifier, which APFS assigns lazily.
    ///
    /// **Read from a fresh `URL`**: a `URL` caches its resource values, so asking a
    /// long-lived one after the folder was replaced returns the old folder's inode. Needs
    /// the archive's sandbox access.
    static func identity(of url: URL) -> String {
        let path = url.standardizedFileURL.path
        let fresh = URL(fileURLWithPath: path, isDirectory: true)
        let values = try? fresh.resourceValues(forKeys: [.volumeUUIDStringKey, .fileIdentifierKey])
        guard let volume = values?.volumeUUIDString, let inode = values?.fileIdentifier else {
            return "path:\(path)"
        }
        return "\(volume):\(inode)"
    }

    /// A window state and when its archive was last opened, for the cap.
    private struct StoredWindowState: Codable {
        var state: WindowState
        var opened: Date
    }

    // MARK: - Storage

    private func setRecents(_ paths: [String]) {
        recents = paths
        defaults.set(paths, forKey: recentsKey)
    }

    /// The records, encoded per record so one that doesn't decode drops alone. Cached
    /// after the first read; this object is the only writer.
    private func windowStates() -> [String: Data] {
        if let windowStatesCache { return windowStatesCache }
        let raw = defaults.dictionary(forKey: windowStatesKey) as? [String: Data] ?? [:]
        windowStatesCache = raw
        return raw
    }

    private func setWindowStates(_ value: [String: Data]) {
        windowStatesCache = value
        defaults.set(value, forKey: windowStatesKey)
    }

    private func bookmarkData() -> [String: Data] {
        defaults.dictionary(forKey: bookmarksKey) as? [String: Data] ?? [:]
    }

    private func setBookmarkData(_ value: [String: Data]) {
        defaults.set(value, forKey: bookmarksKey)
    }
}
