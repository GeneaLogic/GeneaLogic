# 104 — `genea` comes with the app

Specced 2026-12-31 from [#65](https://github.com/GeneaLogic/GeneaLogic/issues/65). The second
distribution piece, after the version (102). Signing and the DMG
([#67](https://github.com/GeneaLogic/GeneaLogic/issues/67)) need it.

**Problem.** Someone who downloads the app has no `genea`. The only way to get it is to clone
the repo and build it.

**Layer.** The app's Xcode project, with a small helper as a new target; one menu item and its
alerts; and where `genea --version` reads from. No format or engine change.

**Measured** in scratch clones and a toy app, on macOS 27.3 with Xcode 27.3:

- **Xcode can embed it by itself.** With `GeneaLogicCLI` as a second local package, a target
  dependency and a Copy Files phase put a signed `genea` in `Contents/Helpers`. An archive build
  has the hardened runtime on it, and the whole app verifies.
- **It shares the app's resources** (the spec, the sample's pages), also when run through a
  symlink. **A copy of it doesn't:** outside the app, `genea create` crashes. So it is linked,
  never copied.
- **Its version stamp goes stale.** Xcode caches the package's manifest: after a build stamped
  9.9.1, builds stamped 9.9.2 and not at all still said 9.9.1. 102 measured SwiftPM, which
  notices.
- **The sandboxed app can't write to `/usr/local/bin` or ask for admin rights,** but it can read
  where a link there points. **A helper inside it can do both:** an XPC service without the
  sandbox, which Apple
  [suggests](https://developer.apple.com/forums/thread/776609) for apps distributed directly.
- **A plain `xcodebuild build` instruments for coverage,** so that `genea` leaves a
  `default.profraw` in the folder it is run from. An archive build isn't instrumented.

## Design forks

1. **Xcode embeds it,** as above, so every build of the app has it, from Xcode's Run button to the
   release. *The alternative:* a script that builds `genea` and copies it in afterwards, which
   has to re-sign the app and leaves ordinary builds without it.
2. **An embedded `genea` reports the version of the app it is in,** read from the app's
   `Info.plist`, so the two can't disagree. On its own, it reports 102's compiled stamp, as now.
   *The alternative:* only the compiled stamp, which is right only in a clean build folder.
3. **The menu item makes the link in `/usr/local/bin`, after an admin prompt,** through the helper.
   VS Code, Zed, Obsidian and Tailscale all do it this way. *The alternatives:*
   - *A folder in the user's home, added to `PATH` in `~/.zshrc`,* needs no password, but only an
     interactive zsh reads it. Measured: `zsh -c`, `zsh -lc` and `bash -lc` don't, so scripts and
     some agents wouldn't find `genea`.
   - *Apple's API for a sandboxed app* needs an entitlement it grants on request.
   - *Showing the command to run in Terminal.* It is what the app falls back to.
4. **It goes in the GeneaLogic menu, under About.** It is about the app, not an archive, so it is
   a plain item like *New Archive…*, not an `ArchiveCommand`. *The alternative:* Help.

Agreed 2026-12-31: all four, with 3 changed from the draft, which only showed the command.

## Details

- **The helper takes no input.** It works out the app and the link itself, so nothing that
  reaches it can have it link, or run, anything else.
- **It creates `/usr/local/bin` if it is missing,** as on a new Mac, with permissions that let
  everyone use it. One that exists keeps its own (Homebrew's, on an Intel Mac). The folder is on
  the `PATH` either way.
- **The alert says what is there now:**
  - *Nothing:* what will be installed, and that macOS asks for an administrator's password.
  - *This app's `genea`:* it is installed, and updates with the app. Nothing to do.
  - *Something else* (another copy of the app, one that has moved, or a file): what it is, and
    that installing replaces it. A folder is never replaced.
- **The app looks again afterwards** and says it is installed only if it is. A cancelled password
  prompt says nothing. Any other failure says why, and gives the `sudo` command for Terminal,
  with a Copy Command button.
- **From a disk image, or a download macOS runs from a temporary place,** the link would break. The
  alert says to move GeneaLogic to Applications first. Both are read-only volumes, which is the
  check.
- **Coverage goes off in both schemes,** which share a build folder. Nothing reads it. Their
  auto-created test plans have to go too, because they turn coverage back on.
- **Docs:** `GeneaLogicCLI/README.md` gets the install steps, and *link, don't copy*.

## Out of scope

- **Signing with the real certificate, notarizing, the DMG,** and the main README's download
  instructions (#67). So is a check on a Mac that has no `/usr/local/bin`.
- **The Mac App Store.** Neither the helper nor an unsandboxed `genea` could go there.
- **A Homebrew cask,** which would make the link itself. It needs a release to point at.
- **`--json`** ([#69](https://github.com/GeneaLogic/GeneaLogic/issues/69)) and **the agent skill**
  ([#70](https://github.com/GeneaLogic/GeneaLogic/issues/70)), both `0.2`.
- **Uninstalling from the menu.** The README gives the `rm`.

## The Mac surface

- **Commands:** *Install Command Line Tool…*, in the GeneaLogic menu. No shortcut, context menu or
  toolbar item. It works with no window open.
- **Keyboard:** Return installs and Esc cancels. Replacing a file has no Return key, since it
  can't be undone. Focus goes back where it was. The fallback command is selectable text.
- **VoiceOver** reads each alert's title and text, then the command, labelled as such. The result
  is an alert too, so it needs no announcement.
- **Undo, restoration:** nothing to undo or restore.

## Verification

- **`scripts/embedded-cli-test.sh <app>`:** through a symlink, from another folder, `genea` reports
  the app's version, builds the sample and verifies it; the app's signature is valid; and the
  app is sandboxed where the helper is not. CI's app job runs it on the build it just tested,
  which also proves the embedding on Xcode 26.5.
- **App tests:** each state of the alert; the command itself, run on a stand-in folder that is
  missing or already there, with a space and an apostrophe in the app's path; and a read-only
  volume. **CLI tests** (macOS and Linux): inside an app, stamped and not, and on its own.
- **By hand (Claude):** two builds in one build folder with different stamps.
- **The accessibility audit** runs at the hand-off, since the UI changes.
- **Hand-test (the user's):** the menu item, the password prompt, once cancelled and once not,
  `genea --version` in a new Terminal window against About, and the menu item again, now saying
  it is installed.
