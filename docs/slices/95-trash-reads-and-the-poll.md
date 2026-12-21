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
2. **The check skips its main-thread reads while this window is writing** *(agreed)*. That
   means a mutation in flight, or the poll's own reconcile, whose index rebuild holds the
   lock just as long. Nothing is missed: both reads compare against what the window last
   saw, so the next check finds whatever another process did meanwhile.
   *The alternative:* only drop the manifest read, and keep the stall.
3. **`TrashView.onAppear` is the one trigger on the way in** *(agreed)*. It runs before the
   first frame, which `activeTab` doesn't. While the Trash shows, `refresh()`, the purges
   and the poll reload it as before.

## Out of scope

- **One engine read for both listings.** Each reads every entry's `deletion.json`, about
  60 ms per thousand entries for the two (86), and only while the Trash shows.
- **Other main-thread reads that wait on a write,** such as selecting a row during a large
  attach.

## The Mac surface

Unchanged: no command, shortcut, label or restored state moves.

## Verification

- **Engine tests** (macOS and Linux): the trash reads leave the cached manifest alone, and
  still agree with each other.
- **App tests:**
  - a check made while a write, or a reconcile, holds the lock returns without waiting;
  - a change another process makes meanwhile appears at the next check;
  - entering the Trash area alone lists nothing; its view's request does.
- No accessibility audit: no control changes.
- **Hand-test (the user's),** on a throwaway archive: attach a very large file and scroll
  the sidebar meanwhile, with no hitch. With the Trash open, run `genea trash empty` in
  Terminal: the rows and the count go within a second or two. Open and leave the Trash a
  few times; it never shows an old list first.
