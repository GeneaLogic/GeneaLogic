# 100 — Recent Items open, and panels say what they do

Specced 2026-12-23 from [#89](https://github.com/GeneaLogic/GeneaLogic/issues/89) (85c's
hand-test) and [#55](https://github.com/GeneaLogic/GeneaLogic/issues/55) (slice 82's
hand-test). Step 3 of ROADMAP's order for the rest of `0.1`; #89 is the last of its bugs.

**Problem.** Two small faults in how files come in.

- **Apple ▸ Recent Items does nothing while GeneaLogic is in front.** Choosing an archive
  there gives no window and no error. It works with another app in front, and the Dock menu
  always works.
- **The file panel's button says Open whatever it is about to do.** Add Artifact…, Attach
  File… and Replace… share one panel, and none of them opens the file. Replace… also lets
  several files be selected, then uses the first and ignores the rest without saying so
  *(not in the issue)*.

**Layer.** App only. No format, engine or CLI change.

**Cause of #89** *(found in the build; the issue's guess was wrong)*. The Apple menu runs in
the frontmost app, and macOS opens the chosen archive on that app's behalf. GeneaLogic is
sandboxed, and has access only to the archives it has open. For any other, macOS refuses
before the app is told anything ("the calling process does not have sandbox access at its
location", `permErr`). So an `NSDocumentController` subclass would never be asked.

**Measured** with small sandboxed apps, asking macOS for the same kind of open:

- Reading `NSDocumentController.recentDocumentURLs` gives the app access to every document in
  its own list, read and write, until it quits. The open was refused with that error before the
  read, and went through after it. GeneaLogic adds to that list but never read it, because
  File ▸ Open Recent is its own menu (85b).
- A document opened through the app's own bookmark and then closed is out of reach again,
  until the list is read again.
- One on a disconnected drive is left out, and the drive isn't mounted. Once it is connected,
  another read reaches it. A read of one or two
  documents took 5 to 20 ms.

## Design forks

1. **Read the system's list at launch, and again when a window's access ends** *(agreed
   2026-12-23)*, and when a drive is connected *(added from `/code-review`)*. **Start the app's
   saved bookmarks at the same moments** *(added from the hand-test)*: Clear Menu empties the
   system's list but not Apple's menu, and choosing an archive there is asking for it. The app then keeps access until it quits to every archive
   it has a bookmark for, not only while each is open. The user has opened them all with it. *The
   alternatives:* turn the app's own bookmarks on while a menu is open, which keeps access for
   less time but is more to get wrong; or the subclass this fork first proposed to try, which
   can't work.
2. **The buttons say Add to Archive, Attach and Replace** *(agreed)*, set from
   `ImportMode` with `fileDialogConfirmationLabel`. The panels that open an archive keep
   Open. *The alternative:* plain Add for the first, which is shorter but doesn't say where.
3. **Replace…'s panel selects one file** *(agreed)*. *The alternative:* leave it, and
   the extra files are still ignored in silence.

## Details

- `ArchiveBookmarks.reachRecentItems()` reads the system's list (`SystemRecents.reach`) and starts
  each saved bookmark, resolved again each time so a moved archive or a reconnected drive is
  followed, and off the main actor. It never mounts a drive, never prunes a bookmark that doesn't
  resolve, and skips an archive in the Trash.
  Remove from Recents ends the access its bookmark gave.
- `ArchiveAccessStore` says when access it started has ended, and the app reads the list then.
- The open itself arrives at `application(_:open:)`, as from Finder or the Dock.
- An archive that is already open comes to the front. One that can't be reached shows what
  it shows when opened from the Dock.

## Out of scope

- **File ▸ Open Recent** and the welcome window's list: the app's own (85b), and they work.
- **Recent Items keeping an archive removed from the app's recents:** AppKit can't remove
  one (85b).
- **Another app's document** chosen from Recent Items while GeneaLogic is in front. macOS
  probably refuses that for any sandboxed app.
- **A message or an accessory view in the file panel.**

## The Mac surface

- **Commands, restored state and undo:** unchanged.
- **Keyboard:** Return presses the renamed button, as it pressed Open.
- **VoiceOver** reads the button's new name.

## Verification

- **App tests:** a window's access ending reads the system's list again, once the access is
  gone and not before; a cleared archive is reached after a relaunch, one that is away once it is
  back, a moved one where it is now, and one in the Trash not at all; each `ImportMode` has its label, and only Replace is limited to one
  file. That reading the list gives access can't be a unit test: it needs the sandbox, which a
  test build relaxes, and the developer's own recents.
- No Linux run and no accessibility audit: app only, and no new controls.
- **Hand-test (the user's):**
  1. **Start from a fresh launch, without opening the archive first.** An archive opened from
     Finder or with `open` stays reachable until the app quits, which hid the bug twice here.
     A rebuild empties the system's list (85b), so open the archive once with the new build,
     quit, and start again. Then choose it from Apple ▸ Recent Items: it opens.
  2. Close it, open it from File ▸ Open Recent, close it, and choose it from Recent Items again.
  3. The same with it already open, which brings it to the front, and with Finder in front.
  4. Clear Menu, quit, start again, and choose it from Recent Items: it opens.
  5. Add Artifact…, Attach File… and Replace…: each button's name, and Replace… takes only
     one file.
