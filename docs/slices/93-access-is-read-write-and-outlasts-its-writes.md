# 93 — Access is read-write, and outlasts its writes

Specced 2026-12-14 from [#114](https://github.com/GeneaLogic/GeneaLogic/issues/114) (the
workstream 5 exit review) and [#88](https://github.com/GeneaLogic/GeneaLogic/issues/88)
(seen hand-testing 85c). Step 3 of ROADMAP's order for the rest of `0.1`.

**Problem.** Three gaps in how the app holds an archive's sandbox access
(`ArchiveAccessStore`, `ArchiveBookmarks`):

- **A restored window can release access mid-write.** `ArchiveWindow` releases the
  access its `restore` took on `onDisappear` unless the archive is still claimed. The
  container resigns its claim at once and defers its own release until
  `writesSettled()`. SwiftUI doesn't order the two `onDisappear`s: if the container's
  runs first, the window sees no claim and stops access while a write may be parked on
  the lock or running off the main actor.
- **A failed reopen is promoted.** `reopenRecent` calls `promote` unconditionally, so a
  recent whose bookmark was just pruned goes back to the top of Recent, and to the
  system's list, with nothing to open it through.
- **A read-only grant can replace a good bookmark,** and every later reopen and restore
  then fails at the lock (`O_RDWR`) with "Operation not permitted". Two writers save a
  bookmark from whatever access is in hand: `acquire` → `remember`, and `resolve`'s
  refresh of a stale bookmark, which doesn't start access first. What first saved the
  read-only one isn't established; the fix makes it harmless either way.

**Layer.** App only. No format, engine or CLI change.

## Design forks

1. **One slice for #114 and #88** *(agreed)*. Same two types, the same lifecycle,
   and a test seam (the writability probe below) that both halves use. *The
   alternative:* #114 alone, as ROADMAP's order names it, and #88 after.
2. **The store owns who releases a restore's access** *(agreed)*. `restore` marks
   the access it takes as *unclaimed*; `claimWindow` clears the mark, and from then the
   claiming container owes the release, after `writesSettled()` as now. The window's
   `onDisappear` calls `releaseIfUnclaimed`, which releases only access no container
   ever claimed. Order no longer matters, and a unit test can drive it with no views.
   The window keeps `tookAccess`, so it only ever releases its own restore's. *The
   alternative:* the window waits on `writesSettled()` itself: it has no model to wait on
   until the container builds one, and it would duplicate the container's path.
3. **Access is kept only if it can write** *(agreed)*. A probe,
   `access(path, W_OK)` on the package while access is held, with a seam for tests.
   - `acquire`: when the open brings write access, as now. When it doesn't, try the
     saved bookmark; if that writes, hold it instead. Either way a read-only grant is
     never saved over a bookmark, and an open that can't write isn't added to Recent.
   - `resolve`: a stale bookmark is refreshed while its access is started, and only
     if it writes.
   - `load()`: an archive held without write access says so instead of the lock error:
     GeneaLogic can read it but needs to write to it. On a locked or read-only disk, or
     without permission to change it, it can't be opened there; otherwise closing the
     window and File ▸ Open Archive… grant the access. One message: `access(W_OK)`
     can't tell those causes from a read-only sandbox grant.
   - `acquire` on an archive already held read-only (its window showing that message)
     takes the new open's access if that one writes, so Open Archive… repairs the
     bookmark even before the window is closed.

   *The alternative:* map the engine's lock error to the message. That reads any
   `EPERM` at the lock as a sandbox problem, and leaves the bookmark to be overwritten.
4. **A promote follows access.** *Settled by #114.* `reopenRecent` promotes only when
   the store holds the archive after `restore`, whether it took access or already had it.

**Added from `/code-review`:**

- **A closed window's late release spares a window opened since.** Each held entry
  records the window that claimed it; a container's release after `writesSettled()`
  ends the access only if it is still that window's. Before, an archive reopened while a
  closed window's write was running shared the entry, and the late release pulled access
  from under the new window. (Older than this slice, which routes more releases there.)
- **Nothing reaches a recents list under read-only access**: `promote` and `noteMove`
  ask `canWrite`, since the system's list saves its own bookmark from the access in hand.
- **The window opens its archive when Open Archive… brings write access.** The store
  counts write grants per archive (`writeGrants`, observed); a container with no archive
  calls `load()` again, which now clears the last error first. The message no longer
  says to close the window.
- **The fallback accepts the same folder spelled another way**, by file identity, as
  `resolveRecent` does.

## Out of scope

- **Opening an archive read-only** (a viewer for a locked disk or a shared copy): the
  engine has no read-only open, and that's a feature, not this fix. File an issue if
  wanted.
- **Finding what first saved a read-only bookmark.** Neither writer can do it after
  this slice; if one turns up again, the log the store leaves (below) says which path.
- The rest of step 3 ([#111](https://github.com/GeneaLogic/GeneaLogic/issues/111),
  [#63](https://github.com/GeneaLogic/GeneaLogic/issues/63),
  [#115](https://github.com/GeneaLogic/GeneaLogic/issues/115)): their own slices.

## The Mac surface

- **Commands:** none new.
- **Keyboard and VoiceOver:** the window's open-error state is unchanged; only its
  message is new, and it is read as the state's text, as now.
- **Undo:** nothing is undoable here.
- **Restore:** a window restored through a read-only bookmark shows the write-access
  message rather than the lock error, and the next File ▸ Open Archive… repairs the
  bookmark, so the launch after that restores normally.

A `Logger` (`category: "access"`) notes each refusal to save a bookmark and each
fallback, at `.debug`, so a recurrence of #88 can be traced without new code.

## Verification

- **App unit tests** (`RecentsTests`, with an injected probe and an in-memory
  `ArchiveBookmarks`):
  - restore then claim, then `releaseIfUnclaimed` → still held; restore with no claim,
    then `releaseIfUnclaimed` → released; claim, resign and `releaseIfUnclaimed` in
    either order → released only by the container's path.
  - `reopenRecent` of a recent whose bookmark doesn't resolve isn't promoted, and the
    system's list isn't told; one that resolves, or one already held, is.
  - `acquire` with a probe that says read-only keeps the saved bookmark's data
    byte-for-byte, and holds the bookmark's access when the probe says that one writes;
    with neither writable, nothing is saved or promoted.
  - `load()` on an archive held without write access reports the write-access message,
    not the lock error.
- No Linux run: app only. No accessibility audit: no control changes.
- **Hand-test (the user's):** on a throwaway archive, close a window mid-scan after a
  relaunch restored it, and the scan lands; reopen a recent whose archive was deleted
  and it isn't promoted; `chmod a-w` the throwaway's package, open it from Finder, and
  read the write-access message, then `chmod u+w`, open it again, and quit and relaunch
  to see it restore.
