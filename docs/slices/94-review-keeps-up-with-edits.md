# 94 — Review keeps up with edits

Specced 2026-12-18 from [#111](https://github.com/GeneaLogic/GeneaLogic/issues/111) and
[#63](https://github.com/GeneaLogic/GeneaLogic/issues/63), with #63's two comments (the
workstream 5 exit review). Step 3 of ROADMAP's order for the rest of `0.1`.

**Problem.** Review's count is in the sidebar on every area, so every edit pays for it:

- **The names lane is matched on the main thread, after every write.** On a synthetic
  archive of 413 people and 313 artifacts (Release): 45 ms with 11 unresolved names,
  300 ms with 100. Reading the records is 14 ms of either; the rest is scoring, and all of
  it holds `Archive`'s lock.
- **The duplicates scan runs twice per person write,** and a run of edits faster than one
  sweep starves it: every finished answer is discarded, so the lane stays stale and the
  count keeps its "…".
- **A dismissal made during a scan can come back.** Found while speccing, by reading: the
  scan's snapshot predates the dismissal, and its answer is applied as it stands.
- **The sidebar builds every row to show a count,** and `ReviewCommandHost` rebuilds them
  on every evaluation of its body.

**Layer.** App, and an engine addition (fork 2). No format or CLI change.

## Design forks

1. **One slice for both issues** *(agreed)*. #63 copies #111's pattern, so the two
   lanes share one small type: one scan at a time, and a request during one runs it once
   more. *The alternative:* #111 alone, then #63.
2. **The engine splits matching into a read and a scoring** *(agreed)*, as 45m split
   the duplicates scan: `linkSuggestionInput()` reads under the lock, and a pure
   `suggestLinks(in:)` scores without it. The archive-wide `suggestLinks()` becomes the two
   in a row, with the same results. *The alternative:* call `suggestLinks()` off the main
   thread as it is. The next read on the main thread then waits for the lock until the
   scoring ends, so the stall moves rather than goes.
3. **An answer is applied through the archive as it is now** *(agreed)*. Each lane
   keeps the matcher's last answer, and its rows are that answer minus whatever no longer
   holds: a mention resolved or gone, a pair rejected or dismissed, a person gone.
   `refresh()` re-filters in the same turn as the write, and so does a landing answer.
   - A decided row leaves at once, as today, so **Review's keys don't wait for a rebuild**,
     and the selection and VoiceOver's announcement move on as they do now.
   - An answer overtaken by an edit is safe to show, so it is shown, and the scan runs once
     more. A steady run of edits sees answers at most a sweep old.
   - It replaces the four `dropDuplicateRows(naming:)` calls, and fixes the dismissal that
     comes back.

   *The alternative (#63's proposal):* discard overtaken answers, and have the keys and
   verdict buttons wait for the rebuild too. Every verdict on a large archive would then
   wait out a full match, and a quick second ⌘↩ would beep.
4. **The facts and relationships lanes stay on the main thread** *(agreed)*. They take
   about 6 ms together, and staying synchronous keeps their rows exact after a write.
5. **Which changes re-scan the duplicates.** A scan takes its snapshot when its task
   starts, so requests made in one turn share it. The explicit requests after
   `bumpAndRefresh()` go where the people always change (create, delete, merge, restore).
   An external change keeps its own, since it can change a name or a relationship that no
   person's summary shows.

**Also:** `reviewRows` becomes stored, updated when a lane is assigned, and the count reads
it. `refresh()`'s and `fileSweepCoalesced`'s comments are corrected (#111).

**Added from `/code-review`** (fork 3 held for a decision, not for what can add or
re-rank a row):

- **A name's verdicts wait for a match that is running**, which after a decision is none.
  A verdict only takes candidates away, so it asks for no rescan. An undo, an un-reject or
  an edit does, and until it lands the row may lack the candidate that belongs on top, so
  ⌘Z then ⌘↩ could confirm the one below. An undo's own write holds the verdicts off too.
- **An overtaken answer adds to the last one** rather than replacing it, so a row ⌘Z has
  returned doesn't leave again, taking the selection, until the next answer.
- **Confirm and Reject decide the person their item names** (`ReviewTarget.topPerson`), or
  nobody: an answer can land while a context menu is open.

## Out of scope

- **The file sweep's coalescing** works and has the poll to drain it; it keeps its own.
- **Blocking or other matcher speedups** ([#73](https://github.com/GeneaLogic/GeneaLogic/issues/73), parked),
  and scale in the thousands ([#74](https://github.com/GeneaLogic/GeneaLogic/issues/74)).
- **Trash reads** ([#115](https://github.com/GeneaLogic/GeneaLogic/issues/115)): the next slice.

## The Mac surface

- **Commands, shortcuts, undo:** unchanged. After ⌘Z, a decided name returns when the
  rebuild lands, not in the same turn.
- **On opening a window,** the count shows "…" until the names lane's first answer as well
  as the duplicates', and *Nothing to review* waits for both. Later rebuilds show nothing.
- **Keyboard and VoiceOver:** unchanged after a decision, by fork 3. After an undo or an
  edit, a name's verdicts are dimmed until the match lands.
- **Restore:** a restored selection on a name waits for its row, as a duplicate's does now.

## Verification

- **Engine tests:** `suggestLinks(in:)` over a snapshot equals `suggestLinks()`, including
  resolved and rejected pairs; a write after the snapshot doesn't change its answer. Run on
  Linux.
- **App unit tests:**
  - The shared type, with a scoring step the test holds open: requests in one turn run one
    scan; requests during a scan run one more; an overtaken answer is applied.
  - A create, delete, merge and restore each start one duplicates scan.
  - A name confirmed, rejected, or left without its person while a match runs doesn't come
    back when it lands; nor does a dismissed duplicate.
  - A confirmed row is gone, and the selection has moved, in the turn the write lands.
  - `settle()` waits for a names rebuild.
- **Timing:** main-thread cost per edit before and after, on the synthetic archive above.
- No accessibility audit: no control changes.
- **Hand-test (the user's):** on a large throwaway archive, walk the names and facts lanes
  with ⌘↩ quickly, and each press decides the next row; the count settles after a pause.
  Merge a duplicate and undo it. Edit a person and type at once in another field, with no
  hitch.
