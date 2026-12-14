import Foundation
import os

/// Where the store and the bookmarks note what they refuse (slice 93), so a read-only
/// grant turning up again (#88) can be traced to the path that brought it.
let accessLog = Logger(subsystem: "app.genealogic.GeneaLogic", category: "access")

/// Bridges security-scoped access to an archive URL across the value-based
/// `WindowGroup(for: URL.self)` boundary.
///
/// `openWindow(value:)` **serializes** the URL to hand it to the new window (the
/// same mechanism state restoration uses), so the deserialized copy that reaches
/// the archive window can't `startAccessingSecurityScopedResource()` on its own
/// (it returns `false`). The fix: at the moment we still hold the *original*
/// scoped URL from a picker, `acquire(_:)` starts access and **retains** that
/// original URL here. Starting a security-scoped resource activates a sandbox
/// extension process-wide for that path, so once acquired, any window in this
/// process can `Archive.open(at:)` the (path-equal) URL until `release(_:)`.
///
/// `acquire` is idempotent per path and `release` removes the entry, which stays
/// balanced under the value-based group's window de-duplication (one window per
/// URL → one acquire that matters, one release on that window's close).
///
/// Powerbox-vended URLs (`NSOpenPanel` / `NSSavePanel`) are already accessible
/// and report `false` from `start…`; the store records that (`started == false`)
/// and simply skips the balancing `stop…`. `.fileImporter` URLs report `true`
/// and are stopped on release.
///
/// Live scope is session-scoped (it holds URL objects, not bookmarks). Persistence
/// *across* relaunch is delegated to `ArchiveBookmarks`: `acquire` records an
/// app-scoped bookmark, and `restore` re-derives a live scope from one when a
/// restored / reopened window arrives without it (ARCHITECTURE.md §7).
@MainActor
final class ArchiveAccessStore {
    static let shared = ArchiveAccessStore()
    private init() {}

    private struct Entry {
        /// The original, still-scoped URL object — retained so its sandbox
        /// extension stays active for the lifetime of the window.
        let url: URL
        /// Whether `startAccessingSecurityScopedResource()` actually granted a
        /// scope that must be balanced with a `stop…` (true for `.fileImporter`
        /// URLs, false for already-accessible Powerbox URLs).
        let started: Bool
        /// Taken by `restore` for a window whose container hasn't claimed the archive yet
        /// (slice 93). Until a claim, the window owes the release (`releaseIfUnclaimed`);
        /// after one, the container does, once its writes have landed.
        var unclaimed = false
    }

    private var held: [URL: Entry] = [:]

    /// One live window per archive, keyed by canonical URL → the owning window's
    /// token. Backs `claimWindow`/`resignWindow` — a safety net against a duplicate
    /// window `WindowGroup(for:)` can't dedup on its own (slice 31). See
    /// `claimWindow`.
    private var windowClaims: [URL: UUID] = [:]

    // MARK: - Single-window-per-archive registry

    /// Claims the single window slot for `url` on behalf of `token` (one token per
    /// archive window). Returns `true` if this window owns the slot (proceed),
    /// `false` if another window already holds it (the caller should `dismiss()` —
    /// it's a duplicate).
    ///
    /// **Why this exists.** `WindowGroup(for: URL.self)` de-duplicates by value only
    /// among windows *already in the scene table*, so it can't stop a duplicate that
    /// races state restoration (slice 31). `ArchiveOpenCoordinator` already prevents
    /// that race by deferring the Finder-open's `openWindow` until *after*
    /// restoration — so the restored window is always in the scene table first, and a
    /// deferred open just focuses it. This registry is the **safety net**: should a
    /// second window ever appear, it's necessarily the later (post-restoration) one,
    /// so a plain **first-wins** rule dismisses it and keeps the restored window. (The
    /// document architecture, `NSDocumentController`/`DocumentGroup`, has this kind of
    /// URL-keyed open registry built in; we reimplement it because the package/engine
    /// design rules `DocumentGroup` out.)
    func claimWindow(_ url: URL, token: UUID) -> Bool {
        let key = url.canonicalArchiveURL
        if let owner = windowClaims[key], owner != token { return false }
        windowClaims[key] = token
        held[key]?.unclaimed = false
        return true
    }

    /// Whether a window holds `url`'s slot: a window restored for a moved archive, finding
    /// its new path already claimed, is the duplicate (85c's `/code-review`).
    func isClaimed(_ url: URL) -> Bool { windowClaims[url.canonicalArchiveURL] != nil }

    /// Relinquishes `url`'s window slot if `token` owns it. Returns `true` when this
    /// window was the owner — the signal to also `release(_:)` the archive's access
    /// (a dismissed *duplicate* was never the owner, so it must **not** release the
    /// scope the surviving window still relies on).
    @discardableResult
    func resignWindow(_ url: URL, token: UUID) -> Bool {
        let key = url.canonicalArchiveURL
        guard windowClaims[key] == token else { return false }
        windowClaims[key] = nil
        return true
    }

    /// Begins (or no-ops, if already held) session access to `url`. Call this
    /// while still holding the original picker URL, immediately before
    /// `ArchiveOpenCoordinator.open`, which opens the window (once launch has finished).
    /// Also records an app-scoped bookmark so this archive can be reopened/restored next
    /// launch.
    ///
    /// **Only write access is recorded** (slice 93, #88). An open can arrive read-only, and
    /// a bookmark saved from it fails every later reopen at the archive's lock. So an open
    /// that can't write falls back to the saved bookmark, if that one can; one that still
    /// can't is held as it is (the window then says it needs write access) and is neither
    /// recorded nor added to Recent.
    func acquire(_ url: URL, bookmarks: ArchiveBookmarks = .shared) {
        let key = url.canonicalArchiveURL
        if let entry = held[key] {
            // Held without write access (its window says so): this open may bring it.
            if !bookmarks.canWrite(key) { upgrade(entry, at: key, to: url, bookmarks: bookmarks) }
        } else {
            let started = url.startAccessingSecurityScopedResource()
            held[key] = Entry(url: url, started: started)
            if !bookmarks.canWrite(key), takeSavedBookmark(for: key, bookmarks: bookmarks) {
                // The saved bookmark is the good one: leave it as it is.
                bookmarks.promote(key)
                return
            }
        }
        guard bookmarks.canWrite(key) else {
            accessLog.debug("open without write access: \(key.path, privacy: .public)")
            return
        }
        // Record the bookmark from the URL whose access is held, and bump it to the front
        // of recents.
        if let entry = held[key] { bookmarks.remember(entry.url) }
    }

    /// Replaces held access that can't write with `url`'s, if that one can.
    private func upgrade(_ entry: Entry, at key: URL, to url: URL, bookmarks: ArchiveBookmarks) {
        let started = url.startAccessingSecurityScopedResource()
        guard bookmarks.canWrite(key) else {
            if started { url.stopAccessingSecurityScopedResource() }
            return
        }
        if entry.started { entry.url.stopAccessingSecurityScopedResource() }
        held[key] = Entry(url: url, started: started, unclaimed: entry.unclaimed)
    }

    /// Swaps a read-only open's access for the saved bookmark's, if that one can write
    /// (#88's repair). Only a bookmark for this very path: one that followed a move is
    /// another archive's now.
    private func takeSavedBookmark(for key: URL, bookmarks: ArchiveBookmarks) -> Bool {
        guard let saved = bookmarks.resolve(key), saved.canonicalArchiveURL == key else {
            return false
        }
        let started = saved.startAccessingSecurityScopedResource()
        guard bookmarks.canWrite(key) else {
            if started { saved.stopAccessingSecurityScopedResource() }
            return false
        }
        accessLog.debug("read-only open; the saved bookmark writes: \(key.path, privacy: .public)")
        release(key)
        held[key] = Entry(url: saved, started: started)
        return true
    }

    /// What `restore` found: where to open the archive, and whether the call took access
    /// to it. The window that took access releases it if nothing claimed the archive
    /// (85c's `/code-review`, `releaseIfUnclaimed`): until a container claims the window,
    /// nothing else would.
    struct Restored {
        let location: URL
        let tookAccess: Bool
    }

    /// Re-derives access to the archive a window was restored with (slice 85c), or one
    /// reopened from Recent, and returns the canonical URL to open it at: **where the
    /// archive is now**, if its bookmark followed a move or rename. Already held — an open
    /// in this session — it is left alone. When nothing resolves, `url` comes back with no
    /// access held, and the window shows the "couldn't reopen" state.
    ///
    /// The rules are `ArchiveBookmarks.resolveRecent`'s: only a move the bookmark saw,
    /// another spelling of the same folder is not one, and an archive in the Trash is not
    /// opened there. A restore doesn't promote the recent; relaunching isn't opening.
    ///
    /// **The one resolve on the way to a window.** `ArchiveModel.load()` only checks
    /// `isHolding`: when it resolved too (`ensureAccess`, before 85c's `/code-review`), a
    /// second resolve could follow a move the window hadn't, re-keying the bookmark to a
    /// path the window would never restore at.
    @discardableResult
    func restore(_ url: URL, bookmarks: ArchiveBookmarks = .shared) -> Restored {
        let key = url.canonicalArchiveURL
        guard held[key] == nil else { return Restored(location: key, tookAccess: false) }
        guard let resolved = bookmarks.resolveRecent(key) else {
            return Restored(location: key, tookAccess: false)
        }
        let target = resolved.location.canonicalArchiveURL
        guard held[target] == nil else { return Restored(location: target, tookAccess: false) }
        let started = resolved.scoped.startAccessingSecurityScopedResource()
        held[target] = Entry(url: resolved.scoped, started: started, unclaimed: true)
        // Already held, it was opened there, which told the system's list.
        if target != key { bookmarks.noteMove(to: target) }
        return Restored(location: target, tookAccess: true)
    }

    /// Reopens a **recent** archive: `restore`, then — on success — bumps it to the top of
    /// Recent (TextEdit-style). Returns the canonical URL the caller opens a window for
    /// (`openWindow(value:)`), where the archive is now (slice 85b). A failed reopen isn't
    /// promoted — the dead bookmark is pruned, and the opened window then shows the
    /// "couldn't reopen" state (slice 93: it was, back to the top with nothing to open it
    /// through). The single source of the recent-reopen policy, shared by File ▸ Open
    /// Recent and the welcome window's Recent list.
    @discardableResult
    func reopenRecent(_ url: URL, bookmarks: ArchiveBookmarks = .shared) -> URL {
        let target = restore(url, bookmarks: bookmarks).location
        if isHolding(target) { bookmarks.promote(target) }
        return target
    }

    /// Whether session access to `url` is held, which an open archive's is.
    func isHolding(_ url: URL) -> Bool { held[url.canonicalArchiveURL] != nil }

    /// Records session access to `url` **without** starting a scope or storing a
    /// bookmark — for a path this process can already reach on its own.
    ///
    /// A test seam (slice 52's app test target), in the same spirit as
    /// `Archive.lockTimeout`. Tests build archives under the host's own container,
    /// which needs no security scope, but `load()` still refuses them
    /// because there is no live entry. Going through
    /// `acquire` instead would mint a real security-scoped bookmark and write it
    /// into the *developer's own* app defaults, which is both a side effect on the
    /// user's Open Recent menu and slow enough under the test host's sandbox to
    /// dominate the suite's runtime.
    func adoptAlreadyReachable(_ url: URL) {
        let key = url.canonicalArchiveURL
        if held[key] == nil { held[key] = Entry(url: url, started: false) }
    }

    /// Ends access a window's `restore` took, **unless a container claimed the archive**
    /// (slice 93, #114). A claiming container releases it itself, once its writes have
    /// landed; asking `isClaimed` instead depended on which `onDisappear` ran first, and
    /// with the container's first, the window released access under a write in flight.
    func releaseIfUnclaimed(_ url: URL) {
        guard held[url.canonicalArchiveURL]?.unclaimed == true else { return }
        release(url)
    }

    /// Ends session access to `url`, balancing any scope `acquire(_:)` started.
    /// Call this when the archive window closes.
    func release(_ url: URL) {
        let key = url.canonicalArchiveURL
        guard let entry = held.removeValue(forKey: key) else { return }
        if entry.started { entry.url.stopAccessingSecurityScopedResource() }
    }
}
