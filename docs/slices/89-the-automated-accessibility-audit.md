# 89 — The automated accessibility audit

Specced 2026-12-03 from the [second UI audit](workstream-5-ui-audit.md) (G18):
[#100](https://github.com/GeneaLogic/GeneaLogic/issues/100), the first half of
[#45](https://github.com/GeneaLogic/GeneaLogic/issues/45). The keyboard and VoiceOver half
is 89b. *Forks agreed 2026-12-03, all four as recommended.*

**Problem.** Nobody has checked the app's accessibility since slice 36, and nothing would
catch a regression: a new icon-only button with no label, a control VoiceOver can't
find, or a hit area smaller than what it draws. Each slice since has added views.

**Layer.** App only. It adds a UI-test target, a test-only launch mode in the app, and
fixes for what the audit reports. No format change, and the engine and CLI are
untouched.

## What the audit is (macOS SDK, Xcode 26)

`XCUIApplication.performAccessibilityAudit(for:_:)` runs Accessibility Inspector's audit
from a UI test. On macOS it checks six things: **contrast, element detection, hit region,
sufficient element description, action, and parent/child**. Text clipping, Dynamic Type
and traits are iOS-only. It audits **only what is on screen**, so the test has to drive
the app to each state. It doesn't cover keyboard reachability, focus order, reading
order, or whether a label makes sense. That is 89b's work.

## Design forks

1. **A test-only launch mode** *(recommended)*. A UI test launches the real app, with the
   bundle id and sandbox container you use day to day. Left alone, it would restore your
   windows, list your recents, and open the sample you've been hand-testing in.
   Launched with `-GeneaLogicUITest YES` (and `-ApplePersistenceIgnoreState YES`, which
   skips restore):
   - `ArchiveBookmarks` uses a throwaway `UserDefaults` suite, cleared at launch. That
     covers bookmarks, recents and window states, which all live there.
   - The system's recents list (`SharedSystemRecents`) isn't fed.
   - A fresh sample is built under the container's temporary folder and opened at launch.

   *The alternative:* no seam. The test clicks *Explore a Sample Archive*. That touches
   your real sample and recents, so findings would vary with whatever state your machine
   is in. **Recommended: the launch mode.** It's one argument, read in one place.
2. **Navigation goes through the menu bar** *(recommended)*. Since 82 the menu bar is
   the command map, so a sheet opens from its menu title (`New Person…`, `Add Fact…`,
   `Verify Integrity…`) and an area from the View menu. Accessibility identifiers are
   added only where nothing visible names the target, such as the sidebar lists. A
   renamed command fails the test as *menu item not found*, which is a clear failure.
   *The alternative:* identifiers on everything, which survives a rename but adds a
   second set of names to keep in step.
3. **An issue fails the test, unless it's on a reviewed list** *(recommended)*. Known
   false positives go in one list in the test file. Each entry gives the audit type, the
   element, and **why** it's a false positive. Contrast over vibrant materials is the one
   to expect. Everything else is fixed in this slice. *The alternative:* the audit only
   reports, and nothing guards against regressions.
4. **Its own scheme, then a CI trial** *(recommended)*. `GeneaLogicAppUITests` gets its
   own scheme, so CLAUDE.md's `xcodebuild … test` doesn't get slower or take over the
   screen. A CI job runs it on `macos-26` during this slice's PR. If it passes reliably
   there, it stays. If not, it comes out, and running it in CI becomes an issue.
   *Worth knowing:* CI runs macOS 26 (the floor) and this machine runs 27.2, so the two
   may build different accessibility trees, and the list may need entries for one OS
   only.

   *Outcome (2026-12-04):* the walk ran on the runner but failed, because macOS 26
   builds a different tree (251 issues). The job came out. Until CI runs it
   ([#102](https://github.com/GeneaLogic/GeneaLogic/issues/102)), it is run locally at
   the hand-off of a slice that changes the UI. GitHub has no `macos-27` image yet, so
   #102 adds one when it ships.

## What the walk covers

On the fresh sample:

- **The welcome window.**
- **The archive window's five areas:** Artifacts, People, Tree, Review and Trash, each
  with a selection and the inspector showing.
- **Review's four lanes:** suggested links, facts, relationships and duplicates. The
  sample has a case for each.
- **Trash with something in it:** the walk moves an artifact to the Trash first, since
  the archive is a throwaway.
- **Every sheet the app draws that a menu reaches:** New Person, Add Name, Add Fact,
  Add Relationship, Add Event, Add Place, Add Person Mentioned, Edit Transcript, Resolve,
  Edit Mention, Merge Into / Merge People, This Is Somebody New, and the Verify Integrity
  report. Resolve and Edit Mention open from a mention row's context menu (83b). *Found
  while building:* Choose Focus is a popover, audited as one. Replace Person is offered
  only for a relationship whose other person is gone, which the sample has none of.
- **The popped-out file preview window.**

## Found while building

- **A sidebar section header reaches accessibility as one element**, whatever the header
  asks for. SwiftUI dropped its buttons: Review's read as text, and Artifacts' as one
  "Artifacts" menu with no action, so VoiceOver couldn't collapse a section, refresh
  Review or filter. *Agreed 2026-12-03:* the header is one element whose press shows or
  hides its section, with Refresh Review as a named action; and **Filter joins the View
  menu** beside Sort By, so the keyboard reaches it too. The uncatalogued filter moved
  from the sidebar's state to the model for that.
- **View ▸ Sort By named no list.** With all three sections on screen, a bare "Sort By"
  could mean any of them, and it was enabled only on the Artifacts area: with a person
  selected it greyed out, the Artifacts section in view. A sort or filter for People or
  Review would have made it modal. *Agreed 2026-12-04 (hand-test):* **View ▸ Sort
  Artifacts By** and **View ▸ Filter Artifacts**, enabled whenever an archive is in
  front. A section that gains its own gets its own pair; past a few, a submenu each.

## Out of scope

- **Keyboard and VoiceOver** (Full Keyboard Access traversal, focus after an action,
  reading order, announcements, whether labels make sense) are 89b. Its findings come
  from a read of the accessibility tree and the code, confirmed by your hand-test.
- **System-drawn UI:** the open and save panels, alerts, context menus and the Quick
  Look panel. A context menu's commands are covered through the menu bar.
- **The damaged-record row** (`UnreadableRecordRowView`). The sample has no damage, and
  staging some is more rig than the row warrants. 89b's hand-walk covers it.

**Handed to 89b**, from what the audit can't judge: that VoiceOver opens a form's
menu-style pickers (the audit reports them as having no action), and the parent/child
mismatch the audit reports in some sheets without naming an element. The Review rows'
symbols, read by their raw names on 26, are named in 89.

## Verification

- **The new UI test passes** locally (it takes over the screen while it runs). Each fix is checked by the audit passing where it failed
  before.
- **App unit tests:** the launch mode's defaults suite is cleared at launch, and nothing
  is written to `.standard`.
- **No engine change,** so `swift test` and Linux run only as the usual guard.
- **Hand-test:** after the run, your own recents, restored windows and sample are as
  they were. Then look at each fix in the window, since a label the audit accepts can
  still read badly. That part carries into 89b.
