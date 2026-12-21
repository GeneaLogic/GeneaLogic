import Foundation
import GeneaLogicArchive
import GeneaLogicExtract
import GeneaLogicModel

extension ArchiveModel {
    // MARK: - Trash (recoverable deletes)

    /// Re-reads the archive's `.trash/`: `trashCount` always, and the listings too when
    /// the Trash shows, whose own count then stands in for the cheap one, so the badge and
    /// the list can't disagree where both are on screen.
    func reloadTrash() {
        guard let archive else {
            trashCount = 0
            trashEntryCount = 0
            return
        }
        trashEntryCount = archive.trashedItemCount()
        guard activeTab == .trash else {
            trashCount = trashEntryCount
            return
        }
        let artifacts = archive.trashedArtifacts()
        let files = archive.trashedFiles()
        if artifacts != trashedArtifacts { trashedArtifacts = artifacts }
        if files != trashedFiles { trashedFiles = files }
        trashCount = artifacts.count + files.count
    }

    /// Lists the Trash as its view appears, before its first frame: the one thing that asks
    /// on the way in (slice 95).
    ///
    /// **It sets `activeTab` itself.** The window's mirror follows a render later, and a
    /// write landing in between would reload only the count, leaving the rows and the badge
    /// to disagree for as long as the Trash stayed open (`/code-review`).
    func trashAppeared() {
        activeTab = .trash
        reloadTrash()
    }

    /// Reloads the trash if another process changed it (the window's poll, each tick, which
    /// reads `entryCount` off the main actor).
    ///
    /// **The poll's token can't see a trash purge** (86's `/code-review`): `genea trash
    /// empty` deletes files and commits nothing to the index, so `data_version` stays put
    /// and the badge and the Trash's rows went on offering entries that were gone. The
    /// count is one directory listing, cheap enough for every tick. It misses a change
    /// that leaves the count where it was, a purge and a delete together, which the next
    /// refresh picks up.
    ///
    /// Against the last cheap count, not `trashCount`: on the Trash that is the listings',
    /// which skip a damaged entry, so it would differ on every tick and re-read them all.
    func reloadTrashIfChanged(from entryCount: Int) {
        guard entryCount != trashEntryCount else { return }
        reloadTrash()
    }

    /// Restores a trashed artifact back into the archive (the Trash's Restore
    /// action) and refreshes the browse list. **Undoable**: ⌘Z re-deletes it (back to
    /// the Trash), ⌘⇧Z restores again — the same delete↔restore ping-pong as Move to
    /// Trash, so the undo stack stays coherent with out-of-band recovery from the Trash
    /// (undoing a delete and restoring from the Trash are two doors to one store). Without this, a restore would leave the original delete's undo pointing
    /// at an entry the restore already consumed.
    func restoreFromTrash(_ uid: ArtifactID) {
        mutate(unopened: "Open an archive before restoring.") { archive in
            _ = try archive.restoreFromTrash(uid)
        } commit: { [self] _ in
            registerArtifactRedelete(of: uid, actionName: "Restore Artifact")
            bumpAndRefresh()
            Announcement.post("Restored.")
        }
    }

    /// Permanently deletes one trashed artifact (the per-row "Delete Permanently…"
    /// action) — irreversible; the bytes leave the package. Nothing outside the trash
    /// changes, so only the trash reloads.
    func deleteFromTrash(_ uid: ArtifactID) {
        mutate(unopened: "Open an archive before emptying the Trash.") { archive in
            try archive.deleteFromTrash(uid)
        } commit: { [self] _ in
            reloadTrash()
        }
    }

    /// Permanently empties the trash (the Trash's "Empty Trash…" action) —
    /// irreversible; clears both trashed artifacts **and** trashed files. Any
    /// in-session ⌘Z that still points at a now-purged entry no-ops gracefully if
    /// invoked (see `registerFileRevert` / `registerArtifactRestore`).
    func emptyTrash() {
        mutate(unopened: "Open an archive before emptying the Trash.") { archive in
            try archive.emptyTrash()
        } commit: { [self] _ in
            reloadTrash()
        }
    }

    /// Restores a trashed file back onto the artifact it was detached from (the
    /// Trash's per-file Restore). **Undoable** via the same `revert` ping-pong as a
    /// detach: modeling the restore as an `.added` change means ⌘Z re-detaches it (back
    /// to the Trash) and ⌘⇧Z restores again — so the in-session undo stack and the
    /// Trash stay two doors to one store (mirrors artifact `restoreFromTrash`).
    func restoreFile(_ trashed: TrashedFile) {
        mutate(unopened: "Open an archive before restoring.") { archive in
            try archive.restoreFile(trashed.uid)
        } commit: { [self] entry in
            registerFileRevert(
                FileChange(artifactID: trashed.artifactUID, operation: .added(entry)),
                actionName: "Restore File")
            bumpAndRefresh()
            Announcement.post("File restored.")
        }
    }

    /// Permanently deletes one trashed file (the per-row "Delete Permanently…") —
    /// irreversible; the bytes leave the package.
    func deleteFileFromTrash(_ uid: FileID) {
        mutate(unopened: "Open an archive before emptying the Trash.") { archive in
            try archive.deleteFileFromTrash(uid)
        } commit: { [self] _ in
            reloadTrash()
        }
    }
}
