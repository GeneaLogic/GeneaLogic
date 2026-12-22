# 97 — Quitting keeps your edits

Specced 2026-12-21 from [#137](https://github.com/GeneaLogic/GeneaLogic/issues/137) (slice
96's `/code-review`). One of the milestone's bugs: step 3 of ROADMAP's order for the rest of `0.1`.

**Problem.** Quitting loses work, with no warning, in two ways:

- **Writes still queued are dropped.** Rename an artifact during an import and quit before
  the import ends: the rename and the files not yet reached are never written.
- **Text in a field you haven't left is dropped** *(not in the issue)*. The artifact
  inspector's five text fields (title, tags, language, original format, notes) save on Return
  or when focus leaves them, and quitting does neither. No import is needed: type a note, press
  ⌘Q. **Closing the window loses it too.**

**Layer.** App only. No engine, CLI or format change.

**Prototyped** in a small SwiftUI app, not yet reproduced in GeneaLogic: ⌘Q and closing the
window both lose the field's text. With the quit held (`.terminateLater`), main-actor work
still runs, so a queued write lands, and the quit can still be called off to show an error.

## Design forks

1. **A quit waits for the writes** *(agreed)*. `applicationShouldTerminate` holds the
   quit while any archive has writes in flight, including one whose window has closed.
   Nearly always that is too short to notice.
2. **If that takes more than a second, a panel says so,** and the app quits when it's done
   *(agreed; widened from imports to any write at the user's question)*. During an import:

   > **GeneaLogic is still adding files.**
   > 162 of 400 added. GeneaLogic will quit when the rest are in.
   > [Don't Quit] [Stop Adding and Quit]

   For any other write (another process has the archive, a very large file, an index rebuild):

   > **GeneaLogic is still saving your changes.**
   > It will quit when they're saved.
   > [Don't Quit]

   The second says "Another process is using the archive" when that is the reason. It has no
   stop button, since stopping would lose the edit; Force Quit is that.
   Doing nothing finishes the work. *Stop Adding* ends the import after the current file, then
   writes the edits queued behind it. *Not:* always finishing an import (minutes, with no way
   out) or always stopping it (it drops files the user asked for).
3. **A field's text is saved on quit and on close** *(agreed)*. The fields save what they
   hold when the app quits or their view goes away. *The alternative:* quit only, leaving
   close as it is, though it is the same loss with the same fix.
4. **A write that fails calls off the quit** *(agreed)*, and its window shows the usual
   error. If that window has closed, the app shows the alert itself and names the archive;
   today such a failure is silent. *The alternative:* quit anyway, which loses the edit.

## Details

- Models with writes in flight are held in one app-wide place, so a closed window's count too.
- The import reports how many files it has done, and checks between files whether to stop.
  Attach and scans share that code. #138 will use both.
- **A closing window saves its fields before it gives up access to the archive** *(found in
  the hand-test)*. The inspector goes away later than the window, too late to write.
- **A scan is never stopped** *(changed while building)*. Its pages exist nowhere else. A
  refused scan is offered back in an alert (67), and an app that is quitting has none. So a
  scan gets the second panel.
- **A second quit while one is held** (Quit in the Dock, say) *(found while building)*. AppKit
  exits at once, without asking. `applicationWillTerminate` therefore waits too, for up to
  a minute, and stops an import after its current file, since the panel can't take a click by then.
- **Logging out and shutting down** go through the same path. If the writes outlast macOS's
  patience, it calls off the logout and names GeneaLogic, and nothing is lost.
- **An import that was stopped is reported if the app then stays open** *(from
  `/code-review`)*: how many files weren't added, and that the originals are where they were.
- **A field with unsaved typing isn't overwritten** by a write landing under it *(from
  `/code-review`)*, such as the one a called-off quit had queued.
- An empty title still goes back to the stored one.
- **Showing another artifact saves too** *(found while building)*. An import that ended while
  you typed selected what it had added, and the new artifact's text replaced yours.

## Out of scope

- **Progress in the window, and cancelling an import without quitting:** #138. It won't
  replace the panel, which also covers other writes and closed windows.
- **A crash, Force Quit or power loss.** The engine keeps the archive consistent (65);
  unwritten edits are lost.
- **Undo after relaunch:** #78, parked.
- **Unsaved text in a sheet.** A sheet has its own Save and Cancel. The hand-test checks
  that an open one still blocks ⌘Q.

## The Mac surface

- **Commands:** none new. Quit and Close keep their names and shortcuts.
- **Keyboard:** Esc is *Don't Quit*; Return does nothing, so a stray one can't stop an import.
  Focus returns to where it was.
- **VoiceOver** reads the panel when it appears, but not each change of the count.
- **Undo:** an edit saved by closing is an ordinary edit, but its window's undo stack is gone.
- **Restored state:** unchanged.

## Verification

- **App tests:** a quit with nothing in flight goes straight through; with a queued edit it
  waits, and the edit is on disk; the same for a window already closed; *Stop Adding* keeps
  what landed and writes the edit behind it; *Don't Quit* lets the import finish;
  a slow write that isn't an import gets the panel without a stop button; a failed
  write calls off the quit; a field's text is saved on quit and when its view goes away.
- No engine change, so no Linux run beyond CI's.
- **The accessibility audit** at hand-off, since the panel is new UI.
- **Hand-test (the user's),** on a throwaway archive:
  1. Type in Notes and press ⌘Q; reopen. The same with ⌘W.
  2. Import about 400 files of 5 MB, rename an artifact, press ⌘Q. Try the panel's two buttons,
     and leaving it alone. Each time the rename is there on reopening.
  3. Close a window during an import, then quit: the panel still appears.
  4. Log out of macOS during an import.
