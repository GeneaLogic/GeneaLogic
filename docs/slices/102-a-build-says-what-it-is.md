# 102 — A build says what it is

Specced 2026-12-31 from [#64](https://github.com/GeneaLogic/GeneaLogic/issues/64). First of the
distribution pieces: the embedded CLI ([#65](https://github.com/GeneaLogic/GeneaLogic/issues/65)),
the updater ([#68](https://github.com/GeneaLogic/GeneaLogic/issues/68)) and the DMG
([#67](https://github.com/GeneaLogic/GeneaLogic/issues/67)) all need a real version.

**Problem.** Every build of the app says `1.0 (1)`, and `genea` has no `--version`. Nobody can
say which build they have, and an updater couldn't tell an old one from a new one.

**Layer.** A script, the app's build settings and About window, and `genea`. No format or engine
change.

**Measured** in scratch repos:

- **The commit count has to be the full one.** Counting merges only goes backwards: slice 101's
  branch was at 46, and `main` was at 44 after the merge. In full they were 235 and 236.
- **SwiftPM's own git information goes stale** (`Context.gitInformation`, Swift 6.4). It kept the
  old commit after a new one, and never saw a tag. A value passed in the environment was right
  each time, set and unset.
- **A shallow clone counts 1,** and CI's checkout is shallow by default.

## Design forks

1. **The build number is the full commit count** (`git rev-list --count HEAD`). *The
   alternative:* first-parent, which falls at a merge.
2. **One script, `scripts/version.sh`, works out the version and passes it to `xcodebuild`** as
   build settings. *The alternative:* a build phase in Xcode, whose script sandbox gets in the
   way of reading git.
3. **`genea` gets the same values from the same script,** through the environment. *The
   alternatives:* `Context.gitInformation`, which goes stale; or reading the `Info.plist` of the
   app around it, which leaves a `genea` built on its own with nothing to say.
4. **A build that skips the script says so, permanently:** `0.0.0 (0)` in the app, "development
   build" from `genea`. Nobody bumps a number after a release, and a development build ranks below
   every release. *The alternative:* check in the next version after each release, which needs the
   bump and ranks development builds above the installed app.

Agreed 2026-12-31, all four as recommended.

## Details

- **Tags** are plain versions, `0.1.0` or `1.1.0-beta.1`, with no `v`. The same tag is
  GeneaLogicKit's version for a package that depends on it by URL.
- **The script prints** `0.1.0 (236, 183b864)`, or the same values as build settings or
  environment variables. The version is the highest tag `HEAD` contains, and a final release is
  higher than its betas; with no tag yet it is `0.0.0`. Uncommitted changes mark the commit
  `183b864-modified`.
- **It runs the build itself** (`version.sh --xcode -- xcodebuild …`), so a refusal stops the build.
  Used as `$(…)` among a command's arguments, a refusal is ignored and the build goes out
  unstamped (found in `/code-review`).
- **It refuses a shallow clone.** With `--release` it also refuses unless `HEAD` is tagged and
  nothing is uncommitted. #67 uses that.
- **The app's version is numbers only,** as Apple expects, so a beta carries `1.1.0` and its build
  number. The full version and the hash go in two `Info.plist` keys of our own.
- **The About window** reads `Version 1.1.0-beta.1 (236, 183b864)`, and `Development build` when
  unstamped. It stays the standard panel, credits included.
- **`genea --version`** prints the script's line. Swift has no build-time string values, so
  the value reaches it through a small C target in `GeneaLogicCLI`.
- **The placeholder lives once,** at the project level. Today `1.0` and `1` are set in six places.
- **ROADMAP:** enrollment is done, so #67 follows #65 and #68. The audit in CI (#102) moves after
  distribution: it would add about 46 minutes a PR on macOS runners that are already scarce.
  Jobs on the merges of 98–101 were cancelled because none was free within 15 minutes.

## Out of scope

- **Creating the `0.1.0` tag,** and the README's move from `branch: "main"` to a version. Both
  come with the release.
- **Signing, notarizing and the DMG** (#67), and **putting `genea` in the app** (#65).
- **Offering betas to those who opt in,** and keeping the updater off in development builds (#68).
- **A separate bundle ID for development builds.** Today they share the release's preferences,
  known archives and sandbox container. Worth its own decision if the check below fails.

## The Mac surface

- **Commands:** none new. *About GeneaLogic* keeps its place and has no shortcut, as now.
- **Keyboard, undo, restoration:** nothing changes.
- **VoiceOver** reads the version line as the panel's text.

## Verification

- **`scripts/version-test.sh`** runs the script in throwaway repos: no tag, on a tag, past one, a
  beta, a beta and a final on one commit, uncommitted changes, a shallow clone, and each
  `--release` refusal. CI runs it on Linux.
- **CLI tests** on macOS and Linux: `--version`, unstamped. By hand, a stamped build, then an
  unstamped one, to show the stamp doesn't linger.
- **App tests:** the About text for a release, a beta and an unstamped build; and the test host
  itself is `0.0.0 (0)`.
- **Which build opens an archive.** Measured on macOS 27.3 with toy apps that share a bundle ID:
  the higher **build number** wins, whatever the version says and whichever was registered last,
  **among the copies that have been launched**. One nobody has opened yet loses to one that has.
  So a release wins from its first launch, over a development build made later too. The hand-test
  confirms it with GeneaLogic itself.
- **Hand-test (the user's):** the About window of both builds, and that check. The accessibility
  audit isn't run: it doesn't open the About window, and no other UI changes.
