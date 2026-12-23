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

**Measured** with a throwaway SwiftUI app on this Mac:

- An `NSDocumentController` subclass made in `applicationWillFinishLaunching` does become
  the shared one, so the issue's likely fix can be installed.
- **The issue's reason for the bug is not confirmed.** An open-document event sent from
  inside the app reached `application(_:open:)`, as one from Finder does. So the Apple menu
  must use another route, and nothing yet shows that a subclass is on it.

## Design forks

1. **Find the route before fixing it** *(agreed)*. The first step is a temporary build
   with a logging subclass, and one real choice from the Apple menu. If the subclass is
   asked to open the archive, it stays, and passes the URL to the same code as
   `application(_:open:)`. If it isn't, the log says what is, and **the fix comes back to
   be agreed**. A fix that needs AppKit's private methods is not taken: #89 is then parked
   with what was found. *The alternative:* build the subclass now and learn in the hand-test
   whether it works.
2. **The buttons say Add to Archive, Attach and Replace** *(agreed)*, set from
   `ImportMode` with `fileDialogConfirmationLabel`. The panels that open an archive keep
   Open. *The alternative:* plain Add for the first, which is shorter but doesn't say where.
3. **Replace…'s panel selects one file** *(agreed)*. *The alternative:* leave it, and
   the extra files are still ignored in silence.

## Details

- One function takes an open from the system, whichever way it arrives: `acquire` on the
  **original** URL, whose sandbox access canonicalizing would lose, then
  `ArchiveOpenCoordinator.open`. The delegate and the subclass both call it.
- The subclass overrides opening only. It reports back no document and an error AppKit
  doesn't show, so there is no alert beside the archive's window. It keeps the system's
  recent list as `SharedSystemRecents` uses it now.
- An archive that is already open comes to the front. One that can't be reached shows what
  it shows when opened from the Dock.

## Out of scope

- **File ▸ Open Recent** and the welcome window's list: the app's own (85b), and they work.
- **Recent Items keeping an archive removed from the app's recents:** AppKit can't remove
  one (85b).
- **A message or an accessory view in the file panel.**

## The Mac surface

- **Commands, restored state and undo:** unchanged.
- **Keyboard:** Return presses the renamed button, as it pressed Open.
- **VoiceOver** reads the button's new name.

## Verification

- **App tests:** an open through the subclass holds the archive's access and reaches the
  coordinator once, as one through the delegate does; each `ImportMode` has its label, and
  only Replace is limited to one file.
- No Linux run and no accessibility audit: app only, and no new controls.
- **Hand-test (the user's):**
  1. With GeneaLogic in front, choose an archive from Apple ▸ Recent Items: once closed,
     once already open, and once with only the welcome window up, which then closes.
  2. The same with Finder in front, and from the Dock menu.
  3. After a quit and relaunch, choose one again: it opens, and can be edited.
  4. Add Artifact…, Attach File… and Replace…: each button's name, and Replace… takes only
     one file.
