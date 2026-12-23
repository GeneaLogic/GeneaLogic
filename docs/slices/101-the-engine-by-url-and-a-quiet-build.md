# 101 — The engine by URL, and a quiet build

Specced 2026-12-23 from [#17](https://github.com/GeneaLogic/GeneaLogic/issues/17) and
[#18](https://github.com/GeneaLogic/GeneaLogic/issues/18), both found in slice 73. Step 3 of
ROADMAP's order for the rest of `0.1`, which pairs them.
The forks were agreed the same day, all as recommended.

**Problem.** Two things a stranger meets first.

- **GeneaLogicKit can't be added by URL.** SwiftPM needs a manifest at the repository's root,
  and ours is in `GeneaLogicKit/`. The README can only offer a path beside a clone.
- **A cold build is noisy.** `swift build --build-tests` on the engine prints 225 warning lines
  (Swift 6.4): 183 from the vendored `sqlite3.c`, the rest from one deprecated call in
  `MachineKey.swift` and from the tests. The CLI's tests add about 115 places of their own.

**Layer.** Package manifests, test code, CI and docs, and one line of engine code. No format,
CLI or app change.

**Measured** in scratch clones:

- With a root manifest, a package that depends on the repo by `file://` URL builds, creates an
  archive, and finds the spec copy inside it, so resources work too.
- `.disableWarning("everything")` in the C target's settings takes SQLite from 183 warnings to
  0, on macOS, on Linux (6.3) and in Xcode's build. It is SwiftPM's own setting since 6.2, and
  a URL dependency accepts it. The issue's wrapper `.c` isn't needed.
  **It covers that one target**, which holds only SQLite's own code: with it on, the warnings in
  our code and tests were all still reported.
- **`swift-crypto` is capped below 4.0**, and a consumer that needs 4 or later can't resolve.
  Vapor's main branch needs 5.0, so our own Phase 4 server would hit this. With 5.4.0 the engine
  tests pass on macOS and Linux.
- Another package with a target called `CSQLite` fails to resolve beside ours, and the consumer
  can't fix that. Vapor's sqlite-nio calls its own `VaporCSQLite`, and builds beside ours.

## Design forks

1. **A second manifest at the root, for consumers** *(recommended)*. It lists the products and
   their targets, no tests, with paths into `GeneaLogicKit/`. Everything we run today keeps
   working. The cost is two copies, so a test compares them.
   *The alternatives:* **move the manifest to the root**, which keeps one copy and does build,
   but changes every documented command, the CI steps, the scripts and the app project's
   package reference; or **a symlink**, which SwiftPM refuses for a URL dependency.
2. **Require `swift-crypto` 5** (`from: "5.1.2"`), **and build with 5.4.0** in all three
   `Package.resolved` files *(recommended; not in either issue)*. 5.1.2 is the first version with
   every published advisory fixed. Three of them, two critical, cover the 3.15.1 we build with, and
   none is fixed in 3.x. We use only SHA-256, which none of them touches. Vapor 4 and the Vapor 5
   beta, jwt-kit and swift-certificates all accept 5.x. *The alternative:* a range from 3 to 5, which
   suits more packages but lets one hold a consumer on a vulnerable version.
3. **Rename the C target to `GeneaLogicCSQLite`** *(recommended; not in either issue)*. The
   folder keeps its name, so the update script and the freshness workflow don't change.
   *The alternative:* leave it until someone hits the clash.
4. **Quiet the tests as well** *(recommended)*. The README's first command is `swift test`, so
   their warnings are part of what a stranger sees. *The alternative:* only what
   `swift build` prints.

## Details

- **Root `Package.swift`:** named `GeneaLogicKit`, same tools version, platforms, products and
  settings. `/Package.resolved` is git-ignored: consumers never read it.
- **The drift test** (engine, runs on Linux too) compares the two manifests' products,
  dependencies and shared targets, after removing the path prefix and the test targets.
- **`scripts/url-dependency-test.sh`** builds the README's own manifest and example in a temp
  folder, with the URL pointed at a local snapshot of `HEAD`, and runs it. CI runs it on macOS
  and Linux. It covers what the drift test can't: that SwiftPM accepts the package by URL.
- **README:** the example depends on `https://github.com/GeneaLogic/GeneaLogic.git`, with
  `package: "GeneaLogic"` (SwiftPM takes that name from the URL). It uses `branch: "main"`
  until `0.1.0` is tagged. The paragraph saying it can't be done goes.
- **`MachineKey.hostName()`** decodes up to the first NUL, as now. On a machine with no
  volume UUID or machine ID, the index folder's key comes from it, so its value must not change.
- **Tests:** `@discardableResult` on the CLI's helpers, and the redundant `#require` and `try`
  removed where the check stays as strong.
- **Docs:** CLAUDE.md, CONTRIBUTING, ARCHITECTURE §6.2 and the CSQLite README say there are two
  manifests, and that a change to one is a change to both.

## Out of scope

- **The first tag and the version number** ([#64](https://github.com/GeneaLogic/GeneaLogic/issues/64)).
  The README moves to a version requirement then.
- **Being told when a dependency falls behind.** `from:` stops below the next major version, and
  nothing here says when there is one; the freshness workflow covers only SQLite. Filed as
  [#145](https://github.com/GeneaLogic/GeneaLogic/issues/145).
- **Updating SQLite** ([#36](https://github.com/GeneaLogic/GeneaLogic/issues/36)).
- **Failing CI on a new warning.** Each compiler release adds some, so it would break builds
  nobody changed.
- **The app's own warnings:** not measured here.
- **`genea` by URL.** It stays a package of its own.

## The Mac surface

None.

## Verification

- Engine and CLI tests on macOS and Linux, and the app's tests, since it builds the engine with
  a newer `swift-crypto`.
- A cold `swift build --build-tests` of each package prints no warnings, on macOS and Linux.
- `scripts/url-dependency-test.sh` on both platforms. It is also run once with a package that
  depends on Vapor's main branch, by hand.
- **Hand-test (the user's), after the merge,** because the URL serves `main`: follow the
  README's *Use GeneaLogicKit* in an empty folder with no clone beside it. Before the merge, the
  same with `branch:` set to this slice's branch.
