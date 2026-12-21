# 96 — Writers take turns

Specced 2026-12-21 from [#135](https://github.com/GeneaLogic/GeneaLogic/issues/135) (slice
95's hand-test). One of the milestone's bugs: step 3 of ROADMAP's order for the rest of `0.1`.

**Problem.** While the app imports many files, `genea` can't write to the archive. During a
400-file import, `genea person add` timed out four times in a row and got in only as the
last file landed. The import frees the archive lock after each write and takes it again
almost at once; a waiter looks every 10 ms, so it nearly always misses the gap. Any tight
loop of writes does this (52 measured it and left it until a real workload hit it).

**Layer.** Engine (`ArchiveLock`), and the app's import and attach. No format change:
`.index/` is a machine-local cache.

## Design forks

1. **A second lock decides who is next** *(agreed; the issue's proposal)*.
   `.index/<machine-key>/next`, beside `lock`. A writer takes `next`, holds it while it waits
   for `lock`, and frees it once it has `lock`. A writer coming back for its next write
   queues behind whoever is waiting. `lock` is still the only permission to write, nothing
   that holds it ever waits for `next`, and an older build that ignores `next` is still
   safe. *Not:* a pause between files, a longer wait in `genea`, or one lock for the whole
   import (the issue says why).
2. **A stuck waiter loses its turn** *(agreed; not in the issue)*. The kernel frees
   `next` when a process dies, but not when it is suspended. Press ⌃Z on a waiting `genea`
   and every other writer would time out, though nobody is writing. So a writer waiting for
   `next` also looks at `lock`, and goes ahead once `lock` has been free for 250 ms: a live
   waiter would have taken it within 10. It also deletes `next`, so the others line up on a
   new file and the stuck process costs that delay once, not at every write *(added after
   `/code-review`)*. *Not:* a plain 250 ms limit on waiting for `next`,
   which brings the starvation back when writes are long.
3. **An import waits up to 60 s for each file, then stops** *(agreed)*. Turns let other
   processes in during an import, and one that then holds the archive for more than 5 s (a
   large reindex) would fail every file whose wait ran out. The alert shows only the last
   failure, so the rest would go unnoticed. Instead:
   - Imports and attaches wait up to 60 s, with the "Waiting for another process" bar
     showing. Every other write, and `genea`, keeps 5 s.
   - The app asks for it per call: `addArtifact` and `attachFile` gain `waitingUpTo:`, 5 s
     unless given. *Not* a public property on `Archive`, which would change every write in
     the window.
   - If that runs out, the files left aren't tried: at 60 s each, a stuck process would hold
     up a 400-file import for hours.
   - The alert says how many files weren't added.

   *The alternative:* keep 5 s and accept the failures. That leaves the app alone, but this
   slice would make them more likely.

**Prototyped** with real processes (Python, the same polling intervals), one looping over
writes while others try to get in:

| | Waiters | Got in | Longest wait |
| --- | --- | --- | --- |
| Today, 25 ms writes | 1 | 5 of 5 | 1.7 s |
| Turns (forks 1 and 2), 25 ms writes | 1 | 40 of 40 | 43 ms |
| Turns, 400 ms writes | 3 | 108 of 108 | 1.2 s |
| Turns with the plain 250 ms limit, 400 ms writes | 3 | 16 of 18 | timed out |

The issue has the real import's figures, which are worse than the prototype's "today".
With a waiter suspended, the next writer got in after 0.26 s; without fork 2, it timed out.

## Details

- The timeout covers both waits together.
- `isContended` counts a wait on either lock, once, so the bar is right in both.
- With three or more processes the order isn't strictly first come, first served, but no
  writer can keep jumping back in.
- Uncontended, a write costs two more system calls.
- `ArchiveLock`'s comments, and ARCHITECTURE's archive tree and § 10.5, describe both locks.

## Out of scope

- **Making an import's two writes one.** Each file is `addArtifact`, then `attachFile`, and
  another process can now easily land between them and see an artifact with no file yet. Only
  removing that artifact in that moment does harm: the attach fails and says so, and the
  source file is untouched. It needs a new engine call, so it would be its own slice.
- **A single write longer than 5 s** (a huge file onto a slow disk) still times `genea` out.
- **A process suspended while writing** still blocks everyone, as today.
- **Cancelling an import.**

## The Mac surface

- No new command, shortcut or restored state. Undo is unchanged: files that landed undo as now.
- The "Waiting for another process" bar can stay up longer during an import.
- The import and attach alert gives the number of files not added. It is the existing alert,
  so focus and VoiceOver behave as now.

## Verification

- **Engine tests** (macOS and Linux):
  - with a waiter known to hold `next`, a writer that frees `lock` and asks again at once goes
    second. The order is forced, so it isn't the flaky test 52 deleted;
  - with `next` held and `lock` free, a writer gets in after the 250 ms, well before its timeout;
  - the timeout covers both waits, and `isContended` is true during either.
- **CLI tests,** with real processes: `genea person add` succeeds during a tight write loop; a
  `genea` killed while next in line blocks nobody. The existing multi-writer tests and
  `scripts/kill-test.sh` still pass.
- **App tests:** an import outlasts a competitor that holds the lock past the ordinary
  timeout; when its own wait runs out, it stops, keeps what landed, and reports the count.
- No accessibility audit: no control changes.
- **Hand-test (the user's),** on a throwaway archive: import about 400 files of 5 MB, and run
  `genea person add` in Terminal meanwhile. It succeeds in about a second, and the person shows
  in the window before the import ends (left over from 95). Repeat, pressing ⌃Z on a `genea`
  while it waits: the import carries on. (`kill %1` clears it.)
