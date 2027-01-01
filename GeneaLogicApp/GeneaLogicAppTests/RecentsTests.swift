import Foundation
import GeneaLogicArchive
import Testing

@testable import GeneaLogicApp

/// Stands in for the system's recent documents, so no test writes to the developer's own.
@MainActor
final class RecordingSystemRecents: SystemRecents {
    /// Most recent first, as canonical paths.
    private(set) var paths: [String] = []

    /// How often the app asked for access to the archives in the list.
    private(set) var reaches = 0

    nonisolated init() {}

    func reach() {
        reaches += 1
    }

    func note(_ url: URL) {
        let path = url.canonicalArchiveURL.path
        paths.removeAll { $0 == path }
        paths.insert(path, at: 0)
    }

    /// The system's entries follow a moved archive.
    func follow(_ old: URL, to new: URL) {
        paths = paths.map { $0 == old.canonicalArchiveURL.path ? new.canonicalArchiveURL.path : $0 }
    }

    func clear() {
        paths = []
    }
}

/// Stands in for `access(W_OK)` (slice 93). Answers from `answers` in turn, then keeps
/// giving the last: once access that writes has been started, the process can write.
@MainActor
final class WriteProbe {
    var answers: [Bool] = [true]

    nonisolated init() {}

    func answer(_ url: URL) -> Bool {
        answers.count > 1 ? answers.removeFirst() : answers.first ?? true
    }
}

/// Slices 85b and 85c — the app's recents, what the system's list is told of them, and
/// where a reopened or restored window finds its archive.
@MainActor
@Suite final class RecentsTests {
    private let root: URL
    private let suiteName: String
    private let defaults: UserDefaults
    private let system = RecordingSystemRecents()
    private let probe = WriteProbe()
    private let bookmarks: ArchiveBookmarks

    init() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("genealogic-recents-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        suiteName = "genealogic-recents-tests-\(UUID().uuidString)"
        defaults = try #require(UserDefaults(suiteName: suiteName))
        bookmarks = ArchiveBookmarks(
            defaults: defaults, systemRecents: system, canWrite: { [probe] in probe.answer($0) })
    }

    deinit {
        UserDefaults().removePersistentDomain(forName: suiteName)
        try? FileManager.default.removeItem(at: root)
    }

    private func makeArchive(_ name: String) throws -> URL {
        let url = root.appending(path: "\(name).genea", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func path(_ url: URL) -> String { url.standardizedFileURL.path }

    @Test func anOpenIsRecordedHereAndWithTheSystem() throws {
        let one = try makeArchive("One")
        let two = try makeArchive("Two")
        bookmarks.remember(one)
        bookmarks.remember(two)
        #expect(bookmarks.recents == [path(two), path(one)])
        #expect(system.paths == bookmarks.recents)

        // Reopened from Open Recent: back to the front of both.
        bookmarks.promote(one)
        #expect(bookmarks.recents == [path(one), path(two)])
        #expect(system.paths == bookmarks.recents)
    }

    @Test func clearMenuEmptiesBothListsAndKeepsTheBookmarks() throws {
        let one = try makeArchive("One")
        bookmarks.remember(one)
        bookmarks.clearRecents()
        #expect(bookmarks.recents.isEmpty)
        #expect(system.paths.isEmpty)
        // What restoration needs to reach the archive again.
        #expect(bookmarks.resolve(one) != nil)
    }

    /// The system has no way to remove one archive, and clearing and noting the rest again
    /// lost what AppKit couldn't hand back.
    @Test func aRemovedRecentLeavesTheAppsListOnlyAndKeepsItsBookmark() throws {
        let one = try makeArchive("One")
        let two = try makeArchive("Two")
        bookmarks.remember(one)
        bookmarks.remember(two)
        bookmarks.removeRecent(one, isOpen: true)
        #expect(bookmarks.recents == [path(two)])
        #expect(system.paths == [path(two), path(one)])
        // It is open, and its window restores through this.
        #expect(bookmarks.resolve(one) != nil)
    }

    /// One that isn't open keeps no access it isn't listed for.
    @Test func aRemovedRecentThatIsntOpenLosesItsBookmark() throws {
        let one = try makeArchive("One")
        bookmarks.remember(one)
        bookmarks.removeRecent(one, isOpen: false)
        #expect(bookmarks.recents.isEmpty)
        #expect(bookmarks.resolve(one) == nil)
    }

    /// Opening it there would edit an archive that emptying the Trash destroys. It stays
    /// listed, in case it is put back.
    @Test func aRecentInTheTrashIsNotReopenedThere() throws {
        let one = try makeArchive("One")
        bookmarks.remember(one)
        let trash = root.appending(path: ".Trash", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: trash, withIntermediateDirectories: true)
        try FileManager.default.moveItem(
            at: one, to: trash.appending(path: "One.genea", directoryHint: .isDirectory))
        let opened = ArchiveAccessStore.shared.reopenRecent(one, bookmarks: bookmarks)
        #expect(opened == one.canonicalArchiveURL)
        #expect(!ArchiveAccessStore.shared.isHolding(opened))
        #expect(bookmarks.recents == [path(one)])
    }

    /// The same folder spelled another way is not a move: the recent keeps its key, so the
    /// archive never gets two window values.
    @Test func anotherSpellingOfTheSameFolderIsNotAMove() throws {
        let one = try makeArchive("One")
        // The firmlinked spelling: a bookmark made from it resolves to the plain one.
        let alias = URL(fileURLWithPath: "/System/Volumes/Data" + one.path, isDirectory: true)
        bookmarks.remember(alias)
        let resolved = try #require(bookmarks.resolve(alias))
        try #require(resolved.standardizedFileURL.path != alias.standardizedFileURL.path)
        let opened = ArchiveAccessStore.shared.reopenRecent(alias, bookmarks: bookmarks)
        defer { ArchiveAccessStore.shared.release(opened) }
        #expect(opened == alias.canonicalArchiveURL)
        #expect(bookmarks.recents == [path(alias)])
    }

    @Test func aRecentWhoseArchiveIsGoneDropsOut() throws {
        let one = try makeArchive("One")
        let two = try makeArchive("Two")
        bookmarks.remember(one)
        bookmarks.remember(two)
        try FileManager.default.removeItem(at: one)
        #expect(bookmarks.resolve(one) == nil)
        #expect(bookmarks.recents == [path(two)])
    }

    /// The bookmark follows a move or rename, and the reopen follows the bookmark.
    @Test func reopeningAMovedArchiveOpensItWhereItIs() throws {
        let one = try makeArchive("One")
        let two = try makeArchive("Two")
        bookmarks.remember(one)
        bookmarks.remember(two)
        let renamed = root.appending(path: "Renamed.genea", directoryHint: .isDirectory)
        try FileManager.default.moveItem(at: one, to: renamed)
        system.follow(one, to: renamed)

        let opened = ArchiveAccessStore.shared.reopenRecent(one, bookmarks: bookmarks)
        defer { ArchiveAccessStore.shared.release(opened) }
        #expect(opened == renamed.canonicalArchiveURL)
        #expect(ArchiveAccessStore.shared.isHolding(renamed))
        #expect(bookmarks.recents == [path(renamed), path(two)])
        #expect(system.paths.first == path(renamed))
        // The bookmark moved with it, so the next reopen and a restore find it.
        #expect(bookmarks.resolve(renamed) != nil)
        #expect(bookmarks.resolve(one) == nil)
    }

    /// A promote is told only of a path that is there.
    @Test func aMissingArchiveIsNotPromoted() throws {
        let one = try makeArchive("One")
        let two = try makeArchive("Two")
        bookmarks.remember(one)
        bookmarks.remember(two)
        try FileManager.default.removeItem(at: one)
        bookmarks.promote(one)
        #expect(bookmarks.recents.first == path(two))
        #expect(system.paths.first == path(two))
    }

    /// An archive put at a moved one's old path is the one that opens there: a bookmark
    /// resolves by path first.
    @Test func aNewcomerAtTheOldPathIsWhatOpens() throws {
        let one = try makeArchive("One")
        bookmarks.remember(one)
        try FileManager.default.moveItem(
            at: one, to: root.appending(path: "Renamed.genea", directoryHint: .isDirectory))
        _ = try makeArchive("One")
        let opened = ArchiveAccessStore.shared.reopenRecent(one, bookmarks: bookmarks)
        defer { ArchiveAccessStore.shared.release(opened) }
        #expect(opened == one.canonicalArchiveURL)
        #expect(bookmarks.recents == [path(one)])
    }

    // MARK: - Restoring a window (slice 85c)

    /// A window restored for a moved or renamed archive opens it where it is, and its
    /// recent keeps its place: relaunching isn't opening. The system's list is told the new
    /// path, or the Dock keeps the old name (85c's hand-test); it has no rename, so that
    /// entry goes to the front.
    @Test func aMovedArchiveRestoresWhereItIs() throws {
        let one = try makeArchive("One")
        let two = try makeArchive("Two")
        bookmarks.remember(one)
        bookmarks.remember(two)
        let renamed = root.appending(path: "Renamed.genea", directoryHint: .isDirectory)
        try FileManager.default.moveItem(at: one, to: renamed)
        system.follow(one, to: renamed)

        let restored = ArchiveAccessStore.shared.restore(one, bookmarks: bookmarks)
        defer { ArchiveAccessStore.shared.release(restored.location) }
        #expect(restored.location == renamed.canonicalArchiveURL)
        #expect(restored.tookAccess)
        #expect(ArchiveAccessStore.shared.isHolding(renamed))
        #expect(!ArchiveAccessStore.shared.isHolding(one))
        #expect(bookmarks.recents == [path(two), path(renamed)])
        #expect(system.paths == [path(renamed), path(two)])
        // The next launch restores it there.
        #expect(bookmarks.resolve(renamed) != nil)
    }

    @Test func anUnmovedArchiveRestoresAtItsOwnURL() throws {
        let one = try makeArchive("One")
        bookmarks.remember(one)
        let restored = ArchiveAccessStore.shared.restore(one, bookmarks: bookmarks)
        defer { ArchiveAccessStore.shared.release(restored.location) }
        #expect(restored.location == one.canonicalArchiveURL)
        #expect(ArchiveAccessStore.shared.isHolding(one))
        #expect(bookmarks.recents == [path(one)])
    }

    /// A bookmark resolves by path first, so an archive put at the old path is the one a
    /// restored window opens.
    @Test func aNewcomerAtTheOldPathIsWhatRestores() throws {
        let one = try makeArchive("One")
        bookmarks.remember(one)
        try FileManager.default.moveItem(
            at: one, to: root.appending(path: "Renamed.genea", directoryHint: .isDirectory))
        _ = try makeArchive("One")
        let restored = ArchiveAccessStore.shared.restore(one, bookmarks: bookmarks)
        defer { ArchiveAccessStore.shared.release(restored.location) }
        #expect(restored.location == one.canonicalArchiveURL)
        #expect(bookmarks.recents == [path(one)])
    }

    /// Opening it there would edit an archive that emptying the Trash destroys. Before 85c,
    /// `load()`'s access check resolved the bookmark straight into the Trash and reported
    /// access; now it only asks whether the window's `restore` took any.
    @Test func anArchiveInTheTrashIsNotRestoredThere() throws {
        let one = try makeArchive("One")
        bookmarks.remember(one)
        let trash = root.appending(path: ".Trash", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: trash, withIntermediateDirectories: true)
        try FileManager.default.moveItem(
            at: one, to: trash.appending(path: "One.genea", directoryHint: .isDirectory))
        let restored = ArchiveAccessStore.shared.restore(one, bookmarks: bookmarks)
        #expect(restored.location == one.canonicalArchiveURL)
        #expect(!restored.tookAccess)
        #expect(!ArchiveAccessStore.shared.isHolding(one))
        #expect(bookmarks.recents == [path(one)])
    }

    /// An archive opened in this session already holds access, so a window opened for it
    /// stays at its URL and its bookmark isn't consulted.
    @Test func anArchiveAlreadyHeldIsLeftAlone() throws {
        let one = try makeArchive("One")
        bookmarks.remember(one)
        ArchiveAccessStore.shared.adoptAlreadyReachable(one)
        defer { ArchiveAccessStore.shared.release(one) }
        try FileManager.default.moveItem(
            at: one, to: root.appending(path: "Renamed.genea", directoryHint: .isDirectory))
        let restored = ArchiveAccessStore.shared.restore(one, bookmarks: bookmarks)
        #expect(restored.location == one.canonicalArchiveURL)
        #expect(!restored.tookAccess)
        #expect(bookmarks.recents == [path(one)])
    }

    /// Launched by double-clicking the renamed archive: its open recorded the new path, with
    /// a fresh bookmark, before the window for the old one was restored. The restore must
    /// not demote it, drop it from a cleared menu, or overwrite its bookmark (85c's
    /// `/code-review`).
    @Test func aRestoreKeepsAnOpenAlreadyRecordedAtTheNewPath() throws {
        let one = try makeArchive("One")
        bookmarks.remember(one)
        bookmarks.clearRecents()
        let renamed = root.appending(path: "Renamed.genea", directoryHint: .isDirectory)
        try FileManager.default.moveItem(at: one, to: renamed)
        bookmarks.remember(renamed)
        let fresh = try #require(storedBookmarks()[path(renamed)])

        let restored = ArchiveAccessStore.shared.restore(one, bookmarks: bookmarks)
        defer { ArchiveAccessStore.shared.release(restored.location) }
        #expect(restored.location == renamed.canonicalArchiveURL)
        #expect(bookmarks.recents == [path(renamed)])
        #expect(storedBookmarks()[path(renamed)] == fresh)
        #expect(storedBookmarks()[path(one)] == nil)
    }

    /// The same launch with the old path still listed: it goes, and the new path keeps the
    /// front its open gave it.
    @Test func aRestoreDropsTheOldPathBehindAnOpenAtTheNewOne() throws {
        let one = try makeArchive("One")
        let two = try makeArchive("Two")
        bookmarks.remember(one)
        bookmarks.remember(two)
        let renamed = root.appending(path: "Renamed.genea", directoryHint: .isDirectory)
        try FileManager.default.moveItem(at: one, to: renamed)
        bookmarks.remember(renamed)

        let restored = ArchiveAccessStore.shared.restore(one, bookmarks: bookmarks)
        defer { ArchiveAccessStore.shared.release(restored.location) }
        #expect(bookmarks.recents == [path(renamed), path(two)])
    }

    /// A restore that finds the new path already held (that open again) took nothing, so
    /// its window has nothing to release: the open's window owns the access.
    @Test func aRestoreOntoAHeldPathTakesNothing() throws {
        let one = try makeArchive("One")
        bookmarks.remember(one)
        let renamed = root.appending(path: "Renamed.genea", directoryHint: .isDirectory)
        try FileManager.default.moveItem(at: one, to: renamed)
        ArchiveAccessStore.shared.adoptAlreadyReachable(renamed)
        defer { ArchiveAccessStore.shared.release(renamed) }
        let restored = ArchiveAccessStore.shared.restore(one, bookmarks: bookmarks)
        #expect(restored.location == renamed.canonicalArchiveURL)
        #expect(!restored.tookAccess)
    }

    // MARK: - Slice 93: who releases, what's promoted, and only write access is kept

    /// A restored archive, as a window's `restore` leaves it: held, and not yet claimed.
    private func restored(_ name: String) throws -> URL {
        let url = try makeArchive(name)
        bookmarks.remember(url)
        let restored = ArchiveAccessStore.shared.restore(url, bookmarks: bookmarks)
        try #require(restored.tookAccess)
        return restored.location
    }

    /// With no container, the window is the only one to release a restore's access.
    @Test func aRestoreNoContainerClaimedIsReleasedByItsWindow() throws {
        let one = try restored("One")
        ArchiveAccessStore.shared.releaseIfUnclaimed(one)
        #expect(!ArchiveAccessStore.shared.isHolding(one))
    }

    /// #114: once a container claims the archive, its release is the container's, after its
    /// writes land, whichever `onDisappear` runs first.
    @Test(arguments: [true, false])
    func aClaimedRestoreIsLeftToItsContainer(containerFirst: Bool) throws {
        let one = try restored("One")
        let store = ArchiveAccessStore.shared
        let token = UUID()
        #expect(store.claimWindow(one, token: token))
        defer { store.release(one) }
        if containerFirst {
            // The container resigns, and its release waits on `writesSettled()`.
            #expect(store.resignWindow(one, token: token))
            store.releaseIfUnclaimed(one)
        } else {
            store.releaseIfUnclaimed(one)
            #expect(store.resignWindow(one, token: token))
        }
        #expect(store.isHolding(one))
    }

    /// Access an open acquired is never the window's to release.
    @Test func anOpensAccessIsNotAWindowsToRelease() throws {
        let one = try makeArchive("One")
        ArchiveAccessStore.shared.acquire(one, bookmarks: bookmarks)
        defer { ArchiveAccessStore.shared.release(one) }
        ArchiveAccessStore.shared.releaseIfUnclaimed(one)
        #expect(ArchiveAccessStore.shared.isHolding(one))
    }

    /// #114: a reopen whose bookmark doesn't resolve isn't promoted, here or in the system's
    /// list, even though the archive is still at its path.
    @Test func aFailedReopenIsNotPromoted() throws {
        let one = try makeArchive("One")
        let two = try makeArchive("Two")
        bookmarks.remember(one)
        bookmarks.remember(two)
        var stored = storedBookmarks()
        stored[path(one)] = Data("not a bookmark".utf8)
        defaults.set(stored, forKey: "archiveBookmarks")

        let opened = ArchiveAccessStore.shared.reopenRecent(one, bookmarks: bookmarks)
        #expect(!ArchiveAccessStore.shared.isHolding(opened))
        #expect(bookmarks.recents == [path(two)])
        #expect(system.paths.first == path(two))
    }

    /// One already open has nothing to resolve, and is promoted.
    @Test func aReopenOfAnArchiveAlreadyHeldIsPromoted() throws {
        let one = try makeArchive("One")
        let two = try makeArchive("Two")
        bookmarks.remember(two)
        ArchiveAccessStore.shared.adoptAlreadyReachable(one)
        defer { ArchiveAccessStore.shared.release(one) }
        ArchiveAccessStore.shared.reopenRecent(one, bookmarks: bookmarks)
        #expect(bookmarks.recents == [path(one), path(two)])
    }

    /// A closed window's release, once its writes land, leaves alone access a window opened
    /// since has claimed (`/code-review`): the reopen found the entry still held.
    @Test func aClosedWindowsLateReleaseSparesAWindowOpenedSince() throws {
        let one = try restored("One")
        let store = ArchiveAccessStore.shared
        let closed = UUID()
        let reopened = UUID()
        #expect(store.claimWindow(one, token: closed))
        #expect(store.resignWindow(one, token: closed))
        // Reopened before the closed window's write landed: nothing new to take.
        #expect(!store.restore(one, bookmarks: bookmarks).tookAccess)
        #expect(store.claimWindow(one, token: reopened))
        defer { _ = store.resignWindow(one, token: reopened) }

        store.release(one, claimedBy: closed)
        #expect(store.isHolding(one))
        store.release(one, claimedBy: reopened)
        #expect(!store.isHolding(one))
    }

    /// With no window since, the closed window's release is the one that ends access.
    @Test func aClosedWindowsLateReleaseEndsItsOwnAccess() throws {
        let one = try restored("One")
        let store = ArchiveAccessStore.shared
        let token = UUID()
        #expect(store.claimWindow(one, token: token))
        #expect(store.resignWindow(one, token: token))
        store.release(one, claimedBy: token)
        #expect(!store.isHolding(one))
    }

    /// #89: once a window's access has ended, the app is told, to reach for the recents again.
    /// Not while a window still has it, and only once it is gone: before, reaching adds nothing.
    @Test func endingAWindowsAccessSaysSoOnceItIsGone() throws {
        let one = try restored("One")
        let store = ArchiveAccessStore.shared
        let appsOwn = store.accessDidEnd
        defer { store.accessDidEnd = appsOwn }
        var heldWhenCalled: [Bool] = []
        store.accessDidEnd = { heldWhenCalled.append(store.isHolding(one)) }
        let token = UUID()
        #expect(store.claimWindow(one, token: token))
        store.releaseIfUnclaimed(one)
        #expect(heldWhenCalled.isEmpty)

        #expect(store.resignWindow(one, token: token))
        store.release(one, claimedBy: token)
        #expect(heldWhenCalled == [false])
        // Nothing held any more, so nothing ends.
        store.release(one)
        #expect(heldWhenCalled == [false])
    }

    /// Clear Menu empties both lists, but not Apple ▸ Recent Items, so after a relaunch the
    /// archives are reached through the bookmarks it keeps (slice 100's hand-test).
    @Test func aClearedArchiveIsStillReachedAfterARelaunch() async throws {
        let one = try makeArchive("One")
        bookmarks.remember(one)
        bookmarks.clearRecents()

        let relaunched = ArchiveBookmarks(defaults: defaults, systemRecents: system)
        await relaunched.reachRecentItems()
        #expect(system.reaches == 1)
        #expect(relaunched.reachedLocation(of: one) != nil)
        // Reached, not listed: the menu stays cleared.
        #expect(relaunched.recents.isEmpty)
        #expect(system.paths.isEmpty)

        // Removing it from the recents drops its bookmark, and the access with it.
        relaunched.removeRecent(one, isOpen: false)
        #expect(relaunched.reachedLocation(of: one) == nil)
    }

    /// One that can't be found may be on a drive that isn't connected: it keeps its recent
    /// and its bookmark, and is reached once it is back.
    @Test func anArchiveThatIsAwayIsReachedOnceItIsBack() async throws {
        let one = try makeArchive("One")
        bookmarks.remember(one)
        let saved = storedBookmarks()[path(one)]
        // Not a rename, which its bookmark would follow.
        try FileManager.default.removeItem(at: one)

        await bookmarks.reachRecentItems()
        #expect(bookmarks.reachedLocation(of: one) == nil)
        #expect(bookmarks.recents == [path(one)])
        #expect(storedBookmarks()[path(one)] == saved)

        _ = try makeArchive("One")
        await bookmarks.reachRecentItems()
        #expect(bookmarks.reachedLocation(of: one) != nil)
    }

    /// An archive renamed while the app runs is reached where it is now (`/code-review`), and
    /// once its bookmark has moved to the new path, nothing is held for the old one.
    @Test func aMovedArchiveIsReachedWhereItIs() async throws {
        let one = try makeArchive("One")
        bookmarks.remember(one)
        await bookmarks.reachRecentItems()
        let renamed = root.appending(path: "Renamed.genea", directoryHint: .isDirectory)
        try FileManager.default.moveItem(at: one, to: renamed)

        await bookmarks.reachRecentItems()
        let reached = try #require(bookmarks.reachedLocation(of: one))
        #expect(reached.canonicalArchiveURL == renamed.canonicalArchiveURL)

        #expect(bookmarks.resolveRecent(one) != nil)
        #expect(bookmarks.reachedLocation(of: one) == nil)
        await bookmarks.reachRecentItems()
        #expect(bookmarks.reachedLocation(of: renamed) != nil)
    }

    /// Opening it there would edit an archive that emptying the Trash destroys.
    @Test func anArchiveInTheTrashIsNotReached() async throws {
        let one = try makeArchive("One")
        bookmarks.remember(one)
        await bookmarks.reachRecentItems()
        let trash = root.appending(path: ".Trash", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: trash, withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: one, to: trash.appending(path: "One.genea"))

        await bookmarks.reachRecentItems()
        #expect(bookmarks.reachedLocation(of: one) == nil)
    }

    /// A reopen through a bookmark that resolves is promoted, here and in the system's list.
    @Test func aReopenThroughItsBookmarkIsPromoted() throws {
        let one = try makeArchive("One")
        let two = try makeArchive("Two")
        bookmarks.remember(one)
        bookmarks.remember(two)
        let opened = ArchiveAccessStore.shared.reopenRecent(one, bookmarks: bookmarks)
        defer { ArchiveAccessStore.shared.release(opened) }
        #expect(ArchiveAccessStore.shared.isHolding(opened))
        #expect(bookmarks.recents == [path(one), path(two)])
        #expect(system.paths.first == path(one))
    }

    /// An archive held read-only isn't promoted on a reopen: the system's list would save a
    /// bookmark from that access (`/code-review`).
    @Test func aReopenOfAnArchiveHeldReadOnlyIsNotPromoted() throws {
        let one = try makeArchive("One")
        let two = try makeArchive("Two")
        bookmarks.remember(one)
        bookmarks.remember(two)
        ArchiveAccessStore.shared.adoptAlreadyReachable(one)
        defer { ArchiveAccessStore.shared.release(one) }

        probe.answers = [false]
        ArchiveAccessStore.shared.reopenRecent(one, bookmarks: bookmarks)
        #expect(bookmarks.recents == [path(two), path(one)])
        #expect(system.paths.first == path(two))
    }

    /// The fallback takes a bookmark for the same folder spelled another way, as
    /// `resolveRecent` does (`/code-review`).
    @Test func aReadOnlyOpenFallsBackThroughAnotherSpelling() throws {
        let one = try makeArchive("One")
        let two = try makeArchive("Two")
        let alias = URL(fileURLWithPath: "/System/Volumes/Data" + one.path, isDirectory: true)
        bookmarks.remember(alias)
        bookmarks.remember(two)
        let saved = try #require(storedBookmarks()[path(alias)])
        try #require(bookmarks.resolve(alias)?.standardizedFileURL.path != path(alias))

        probe.answers = [false, true]
        ArchiveAccessStore.shared.acquire(alias, bookmarks: bookmarks)
        defer { ArchiveAccessStore.shared.release(alias) }
        #expect(storedBookmarks()[path(alias)] == saved)
        #expect(bookmarks.recents == [path(alias), path(two)])
    }

    /// An open that brings write access counts a grant, which a window that couldn't open
    /// its archive watches; one that doesn't, doesn't.
    @Test func onlyAnOpenThatWritesCountsAGrant() throws {
        let one = try makeArchive("One")
        let store = ArchiveAccessStore.shared
        let key = one.canonicalArchiveURL
        let before = store.writeGrants[key] ?? 0
        probe.answers = [false]
        store.acquire(one, bookmarks: bookmarks)
        defer { store.release(one) }
        #expect((store.writeGrants[key] ?? 0) == before)

        probe.answers = [true]
        store.acquire(one, bookmarks: bookmarks)
        #expect(store.writeGrants[key] == before + 1)
    }

    /// #88: a read-only grant saves no bookmark and lists nothing.
    @Test func noBookmarkIsSavedWithoutWriteAccess() throws {
        let one = try makeArchive("One")
        probe.answers = [false]
        bookmarks.remember(one)
        #expect(storedBookmarks()[path(one)] == nil)
        #expect(bookmarks.recents.isEmpty)
        #expect(system.paths.isEmpty)
    }

    /// #88's repair: an open that arrives read-only takes the saved bookmark's access when
    /// that one writes, and leaves the bookmark as it was.
    @Test func aReadOnlyOpenFallsBackToTheSavedBookmark() throws {
        let one = try makeArchive("One")
        let two = try makeArchive("Two")
        bookmarks.remember(one)
        bookmarks.remember(two)
        let saved = try #require(storedBookmarks()[path(one)])

        probe.answers = [false, true]
        ArchiveAccessStore.shared.acquire(one, bookmarks: bookmarks)
        defer { ArchiveAccessStore.shared.release(one) }
        #expect(ArchiveAccessStore.shared.isHolding(one))
        #expect(storedBookmarks()[path(one)] == saved)
        #expect(bookmarks.recents == [path(one), path(two)])
    }

    /// With neither the open nor the bookmark able to write, the archive is held as it is
    /// (its window says it needs write access), and nothing is saved or promoted.
    @Test func aReadOnlyOpenWithNoBetterBookmarkChangesNothing() throws {
        let one = try makeArchive("One")
        let two = try makeArchive("Two")
        bookmarks.remember(one)
        bookmarks.remember(two)
        let saved = try #require(storedBookmarks()[path(one)])

        probe.answers = [false]
        ArchiveAccessStore.shared.acquire(one, bookmarks: bookmarks)
        defer { ArchiveAccessStore.shared.release(one) }
        #expect(ArchiveAccessStore.shared.isHolding(one))
        #expect(storedBookmarks()[path(one)] == saved)
        #expect(bookmarks.recents == [path(two), path(one)])
        #expect(system.paths.first == path(two))
    }

    /// Open Archive… on an archive held read-only brings the write access it was missing,
    /// and the bookmark is saved from it.
    @Test func anOpenThatWritesReplacesAccessHeldReadOnly() throws {
        let one = try makeArchive("One")
        probe.answers = [false]
        ArchiveAccessStore.shared.acquire(one, bookmarks: bookmarks)
        defer { ArchiveAccessStore.shared.release(one) }
        #expect(storedBookmarks()[path(one)] == nil)

        probe.answers = [false, true]
        ArchiveAccessStore.shared.acquire(one, bookmarks: bookmarks)
        #expect(storedBookmarks()[path(one)] != nil)
        #expect(bookmarks.recents == [path(one)])
    }

    /// #88's message: an archive held without write access says so, instead of the lock's
    /// "Operation not permitted". Real permissions, so the check is the one `load()` makes.
    @Test func anArchiveThatCantBeWrittenSaysSo() throws {
        let archive = root.appending(path: "Locked.genea", directoryHint: .isDirectory)
        _ = try Archive.create(at: archive)
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o555], ofItemAtPath: archive.path)
        defer {
            try? FileManager.default.setAttributes(
                [.posixPermissions: 0o755], ofItemAtPath: archive.path)
        }
        ArchiveAccessStore.shared.adoptAlreadyReachable(archive)
        defer { ArchiveAccessStore.shared.release(archive) }

        let model = ArchiveModel(url: archive)
        model.load()
        #expect(model.archive == nil)
        #expect(model.openError == ArchiveModel.needsWriteAccess)

        // Once it can write, a second try opens it, as the window's does on a new grant.
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: archive.path)
        model.load()
        #expect(model.archive != nil)
        #expect(model.openError == nil)
    }

    private func storedBookmarks() -> [String: Data] {
        defaults.dictionary(forKey: "archiveBookmarks") as? [String: Data] ?? [:]
    }
}

/// Slice 85b — which window a launch, an open or a Dock click brings up.
@MainActor
@Suite struct ArchiveOpenCoordinatorTests {
    /// A coordinator over a pretend window list, recording what it opens.
    @MainActor
    private final class Harness {
        var hasWindows = false
        var hasMinimizedWindows = false
        var isHidden = false
        /// The restoration deadline, when one was set.
        var deadline: (@MainActor () -> Void)?
        var opened: [URL] = []
        var welcomes = 0
        var welcomesClosed = 0
        let coordinator: ArchiveOpenCoordinator

        init() {
            var windows: () -> Bool = { false }
            var minimized: () -> Bool = { false }
            var hidden: () -> Bool = { false }
            var schedule: (@escaping @MainActor () -> Void) -> Void = { _ in }
            coordinator = ArchiveOpenCoordinator(
                hasWindows: { windows() }, hasMinimizedWindows: { minimized() },
                isHidden: { hidden() }, after: { _, work in schedule(work) })
            windows = { [unowned self] in hasWindows }
            minimized = { [unowned self] in hasMinimizedWindows }
            hidden = { [unowned self] in isHidden }
            schedule = { [unowned self] in deadline = $0 }
            coordinator.openArchive = { [unowned self] in opened.append($0) }
            coordinator.openWelcome = { [unowned self] in welcomes += 1 }
            coordinator.closeWelcome = { [unowned self] in welcomesClosed += 1 }
        }

        func finishLaunch() {
            coordinator.launchDidFinish()
            coordinator.restorationDidFinish()
        }
    }

    private let archive = URL(fileURLWithPath: "/a/One.genea", isDirectory: true)

    @Test func aLaunchWithNothingElseShowsWelcome() {
        let harness = Harness()
        harness.finishLaunch()
        #expect(harness.welcomes == 1)
    }

    @Test func aLaunchThatRestoredAWindowDoesNot() {
        let harness = Harness()
        harness.hasWindows = true
        harness.finishLaunch()
        #expect(harness.welcomes == 0)
    }

    /// The updater's question is a window, so it mustn't be there when the welcome window
    /// is decided (slice 105).
    @Test(arguments: [true, false])
    func theLaunchSettlesOnceAfterItsWindows(opensArchive: Bool) {
        let harness = Harness()
        var settled: [Int] = []
        harness.coordinator.launchDidSettle = {
            settled.append(harness.welcomes + harness.opened.count)
        }
        if opensArchive { harness.coordinator.open(archive) }
        harness.coordinator.launchDidFinish()
        #expect(settled.isEmpty)
        harness.coordinator.restorationDidFinish()
        harness.finishLaunch()
        #expect(settled == [1])
    }

    /// Started hidden, the welcome window is decided when the app is shown, and so is this.
    @Test func aHiddenLaunchSettlesOnceItIsShown() {
        let harness = Harness()
        var settled: [Int] = []
        harness.coordinator.launchDidSettle = { settled.append(harness.welcomes) }
        harness.isHidden = true
        harness.finishLaunch()
        #expect(settled.isEmpty)

        harness.isHidden = false
        harness.coordinator.appDidUnhide()
        #expect(settled == [1])

        // Hidden, clicked in the Dock and shown again: not a second launch.
        harness.isHidden = true
        _ = harness.coordinator.reopen()
        harness.isHidden = false
        harness.coordinator.appDidUnhide()
        #expect(settled == [1])
    }

    /// The archive's window isn't up yet when the launch finishes, so this can't rest on
    /// the window list.
    @Test func aFinderOpenAtLaunchWaitsAndNeverShowsWelcome() {
        let harness = Harness()
        harness.coordinator.open(archive)
        #expect(harness.opened.isEmpty)
        harness.finishLaunch()
        #expect(harness.opened == [archive])
        #expect(harness.welcomes == 0)
    }

    @Test func anOpenWhileRunningIsImmediateAndCanonical() {
        let harness = Harness()
        harness.finishLaunch()
        harness.coordinator.open(URL(fileURLWithPath: "/a/One.genea", isDirectory: false))
        #expect(harness.opened == [archive])
    }

    @Test func anOpenClosesTheWelcomeWindow() {
        let harness = Harness()
        harness.finishLaunch()
        #expect(harness.welcomes == 1)
        #expect(harness.welcomesClosed == 0)
        harness.coordinator.open(archive)
        #expect(harness.welcomesClosed == 1)
    }

    @Test func aDockClickShowsWelcomeOnlyWithNoWindows() {
        let harness = Harness()
        harness.hasWindows = true
        harness.finishLaunch()
        // AppKit's own part: a minimized window comes back.
        #expect(harness.coordinator.reopen())
        #expect(harness.welcomes == 0)

        harness.hasWindows = false
        #expect(!harness.coordinator.reopen())
        #expect(harness.welcomes == 1)
    }

    /// Before the launch is decided, AppKit's default would be a window with no archive.
    @Test func aDockClickDuringTheLaunchLeavesItToTheLaunch() {
        let harness = Harness()
        #expect(!harness.coordinator.reopen())
        harness.finishLaunch()
        #expect(harness.welcomes == 1)
    }

    /// No restoration notification must not hold opens and the welcome window for ever.
    @Test func theRestorationDeadlineStandsInForAMissingNotification() throws {
        let harness = Harness()
        harness.coordinator.open(archive)
        harness.coordinator.launchDidFinish()
        #expect(harness.opened.isEmpty)
        let deadline = try #require(harness.deadline)
        deadline()
        #expect(harness.opened == [archive])
        // A notification arriving after the deadline changes nothing.
        harness.coordinator.restorationDidFinish()
        #expect(harness.opened == [archive])
    }

    @Test func noDeadlineWhenRestorationCameFirst() {
        let harness = Harness()
        harness.coordinator.restorationDidFinish()
        harness.coordinator.launchDidFinish()
        #expect(harness.deadline == nil)
    }

    /// AppKit may finish restoring after it finishes launching.
    @Test(arguments: [true, false])
    func nothingIsDecidedUntilBothAreDone(launchFirst: Bool) {
        let harness = Harness()
        harness.coordinator.open(archive)
        if launchFirst {
            harness.coordinator.launchDidFinish()
        } else {
            harness.coordinator.restorationDidFinish()
        }
        #expect(harness.opened.isEmpty)
        #expect(harness.welcomes == 0)
        harness.finishLaunch()
        #expect(harness.opened == [archive])
    }

    /// A hidden app's windows say they aren't visible.
    @Test func aHiddenAppIsAskedWhenItIsShown() {
        let harness = Harness()
        harness.isHidden = true
        harness.finishLaunch()
        // Nothing minimized to bring back, and a new window would have no archive.
        #expect(!harness.coordinator.reopen())
        #expect(harness.welcomes == 0)

        harness.isHidden = false
        harness.hasWindows = true
        harness.coordinator.appDidUnhide()
        #expect(harness.welcomes == 0)

        // Hidden with nothing open: shown, it is the welcome window's turn.
        harness.isHidden = true
        harness.hasWindows = false
        #expect(!harness.coordinator.reopen())
        harness.isHidden = false
        harness.coordinator.appDidUnhide()
        #expect(harness.welcomes == 1)
    }

    /// Asked for once, not at every unhide.
    @Test func showingTheAppAloneDoesNotShowWelcome() {
        let harness = Harness()
        harness.hasWindows = true
        harness.finishLaunch()
        harness.hasWindows = false
        harness.coordinator.appDidUnhide()
        #expect(harness.welcomes == 0)
    }

    @Test func aRestoredWindowClosesAPrematureWelcome() {
        let harness = Harness()
        harness.finishLaunch()
        harness.coordinator.archiveWindowDidOpen()
        #expect(harness.welcomesClosed == 1)
    }

    /// Hidden with a window minimized: AppKit brings it back.
    @Test func aHiddenAppWithAMinimizedWindowLetsAppKitBringItBack() {
        let harness = Harness()
        harness.hasWindows = true
        harness.hasMinimizedWindows = true
        harness.finishLaunch()
        harness.isHidden = true
        #expect(harness.coordinator.reopen())
    }
}
