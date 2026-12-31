# 103 — CI skips docs, and an import test stops racing

Specced 2026-12-31 from [#81](https://github.com/GeneaLogic/GeneaLogic/issues/81) and
[#147](https://github.com/GeneaLogic/GeneaLogic/issues/147). Before the rest of distribution,
whose PRs all go through CI.

**Problem.** A PR that only changes docs waits for every build. And a test that passes can fail on
a slow runner, which blocks a PR that did nothing wrong.

**Layer.** CI, a script, and the app's tests, with one small hook in the app for them. No format,
engine or CLI change, and nothing a user sees.

**Measured:**

- **#147's cause.** The test watches from the main actor for the first file to land, then has
  another process take the archive. The import runs on a background thread. With the main actor
  stalled for 8 seconds after that first file, all 200 land and the test fails just as it did in CI.
- **Two quit tests have the same race,** and fail the same way:
  `stoppingAnImportStillWritesTheEditBehindIt` and `aStoppedImportIsReportedIfTheAppStays`.
- **`README.md` can't be skipped,** though #81 suggests it: `ReadmeExampleTests` and
  `url-dependency-test.sh` read it.
- **A file moved from code into `docs/`** is listed only at its new path, unless git is told not to
  detect renames.
- **GitHub counts a job as passed when it is skipped because an earlier job failed**
  ([its docs](https://docs.github.com/en/pull-requests/collaborating-with-pull-requests/collaborating-on-repositories-with-code-quality-features/troubleshooting-required-status-checks)).
  Written the obvious way, a broken first job would let an untested PR merge.

## Design forks

1. **Only an explicit "docs only" skips the builds.** A first job, `Changes`, decides; the three
   required jobs run unless it said so. If it fails or says nothing, they run. *The alternative:*
   run them only if it says there is code, which has the hole above.
2. **Only PRs skip. A push to `main` always builds.** Runs on `main` cancel the one before, so a
   docs merge right after a code merge could otherwise leave the code untested there. *The
   alternative:* skip on both, which saves scarce macOS runners on each docs merge.
3. **What may skip:** `docs/`, `CLAUDE.md`, `CONTRIBUTING.md`, `SECURITY.md` and `TRADEMARKS.md`.
   Everything else builds, `README.md` and `.github/` included.
4. **The tests hold the import at a known file** until the other process has the archive, or the
   quit has stopped it. That needs a hook the import calls after each file, `nil` outside tests,
   beside `batchWait`. *The alternatives:* more files, which only makes the failure rarer; or no
   change to the app, which leaves the order to timing.

Agreed 2026-12-31, all four as recommended.

## Details

- **`scripts/docs-only.sh <base> <head>`** makes the decision, so it can be tested and run by hand.
  No changed files, or a path it can't read, means build.
- **`Changes`** checks out the PR's merge commit and its parents, and compares it with the first. It
  runs on Linux. It isn't a required check, so the ruleset doesn't change.
- **The hook runs between files,** with the archive's lock free, on the write queue. The tests
  always let go of it, also when they fail, or the import would hang.
- **The quit tests then need 5 files,** not 300. #147's keeps its 200, because it also checks that
  the files left aren't waited for one by one, but now only 2 are imported. It took 97 seconds in CI.
- **`aStoppedImportIsReportedIfTheAppStays`** also needs an edit still waiting when the second panel
  comes up. It queues 20 and hopes; instead another process holds the archive.
- **ROADMAP** gets the order: this, then the embedded CLI (104, #65), the updater (#68), and signing
  and the DMG (#67).

## Out of scope

- **Runs cancelled for want of a macOS runner.** The red runs looked at (four of the last eight)
  each had a macOS job cancelled at 15 minutes. Skipping docs PRs asks for fewer runners, but
  doesn't fix it.
- **Other tests with real time limits.** Two more failed under the stalls, which held the main actor
  past the 5 seconds an edit waits for the archive. CI hasn't shown that, and it is a different
  cause.
- **The accessibility audit in CI** (#102).

## The Mac surface

None.

## Verification

- **`scripts/docs-only-test.sh`,** in throwaway repos: docs only, code only, both, `README.md`, a file
  moved from code into docs, one deleted, an accented file name, and no changes. CI runs it on
  Linux.
- **The three tests, with the stall that broke them,** pass; then again without it. The rest of the
  app's tests pass.
- **On this slice's PR** every job runs, since it changes `.github/`. The skip itself can only be seen
  on the first docs-only PR after the merge.
- **Hand-test (the user's):** nothing in the app. A look at the PR's checks, and later at that first
  docs-only PR.
