# 95 — The poll stays off the write lock

Specced 2026-12-21 from [#115](https://github.com/GeneaLogic/GeneaLogic/issues/115) (the
workstream 5 exit review). Step 3 of ROADMAP's order for the rest of `0.1`.

**Problem.** Every open window checks once a second, on the main thread, for another
process's changes.

- **It decodes the manifest to count the trash.** `trashedItemCount()` needs one directory
  listing but goes through `withReadState`, which re-reads `manifest.json`. Release build,
  1,000 artifacts: 2.4 ms, of which the listing is 0.06 ms. The other trash reads do the
  same.
- **It waits behind this window's own write.** A write holds `Archive`'s lock while it
  works, and the check takes that lock. During a 1 GB attach one read waited 425 ms. That
  was `externalChangeToken()`, so fixing the trash count alone wouldn't remove it.
- **Opening the Trash lists it twice**, from `TrashView.onAppear` and from `activeTab`'s
  `didSet`.

**Layer.** Engine and app. No format, CLI or visible UI change.

## Design forks

1. **The trash reads skip the manifest and keep the lock** *(agreed)*: the count, the two
   listings and the two content reads use `withIndex`. *The alternative:* a count that
   takes no lock. It gains little, since the same check takes the lock for its token.
2. **The check reads off the main thread** *(changed from what was agreed, after
   `/code-review`)*. It waits there for the lock as long as it needs, then compares on the
   main thread. As agreed, the check was to skip while this window was writing. But a long
   import is one write that frees the lock between files, so the window would have stopped
   showing another process's changes until the import ended. Trying the lock once has the
   same fault: during a 300-file import it was free on about 1% of checks, though a wait
   got it within 30 ms.
3. **`TrashView.onAppear` is the one trigger on the way in** *(agreed)*. It runs before the
   first frame, which `activeTab` doesn't, so it sets `activeTab` itself: a write landing
   in between would otherwise update the count and not the rows (`/code-review`). While the Trash shows, `refresh()`, the purges
   and the poll reload it as before.

## Out of scope

- **One engine read for both listings.** Each reads every entry's `deletion.json`, about
  60 ms per thousand entries for the two (86), and only while the Trash shows.
- **Other main-thread reads that wait on a write,** such as selecting a row during a large
  attach, or reloading the lists once a check has found a change.

## The Mac surface

Unchanged: no command, shortcut, label or restored state moves.

## Verification

- **Engine tests** (macOS and Linux): the trash reads leave the cached manifest alone, and
  still agree with each other.
- **App tests:**
  - a check made while a write holds the lock leaves the main thread free, and shows
    another process's change once the lock is free;
  - that change appears while a long mutation that isn't holding the lock is still going;
  - entering the Trash area alone lists nothing; its view's request does, and a write
    landing straight after it is listed.
- No accessibility audit: no control changes.
- **Hand-test (the user's),** on a throwaway archive: attach a very large file and scroll
  the sidebar meanwhile, with no hitch. (Another process's change during a
  long import is left to the app test: the import takes the archive's lock again so quickly
  after each file that `genea` mostly times out waiting, an older fault, `flock`'s
  unfairness, noted in 52.) With the Trash open, run `genea trash empty` in
  Terminal: the rows and the count go within a second or two. Open and leave the Trash a
  few times; it never shows an old list first.
