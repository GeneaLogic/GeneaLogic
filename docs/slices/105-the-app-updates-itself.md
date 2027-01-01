# 105 — The app updates itself

Specced 2026-12-31 from [#68](https://github.com/GeneaLogic/GeneaLogic/issues/68). The last
distribution piece before signing and the DMG
([#67](https://github.com/GeneaLogic/GeneaLogic/issues/67)).

**Problem.** Someone who installs `0.1` never hears about `0.2`. An updater only helps the builds
that already have it, so it has to be in the first one.

**Layer.** The app: a dependency, a menu item, a Settings window, `Info.plist` and the
entitlements. And a script that rehearses an update. No format, engine or CLI change; `genea`
updates with the app it is in (104).

**Read** in Sparkle's docs and its 2.11.2 source:

- **It fits what we have.** It compares `CFBundleVersion`, which is 102's commit count. It supports
  a sandboxed app, through an installer service and two entitlement exceptions, and needs the
  outgoing connections the app already has (87).
- **It ends the app with an ordinary quit event,** which the app may delay or refuse. That is the
  quit slice 97 holds until edits are saved.
- **Every update is checked against a public key inside the installed app.** The private half signs
  releases.
- **If the user declines automatic checks, its own windows offer no way to turn them on later.**
  An app is expected to have a setting for it.

## Design forks

1. **Sparkle** (2.11.2, MIT). *The alternatives:*
   - *Our own check that links to the download page:* much less code to trust, but every update is
     a manual download, and we would own the checking code.
   - *A Homebrew cask:* only for people who use Homebrew. It can still come later.
   - Sparkle's cost is that it is security-sensitive: its December releases fixed a root exploit
     (for apps without a real signature) and a sandbox escape. So we have to keep up with it, and
     [#145](https://github.com/GeneaLogic/GeneaLogic/issues/145) comes next, before the first
     release. Dependabot can read the Xcode project's `Package.resolved`.
   - It comes through SwiftPM, to the app's project alone.
2. **The app asks before it checks by itself,** on its second launch, which is Sparkle's default.
   Until then GeneaLogic contacts nobody. A check sends the app's version and, as any web
   request does, the Mac's languages. *The alternative:* on
   from the start, which reaches more people but makes a connection nobody agreed to.
3. **The feed is at `https://genealogic.app/appcast.xml`.** Every copy ever shipped keeps asking
   this address, so it should be one we can point anywhere. The DMGs can still live on GitHub
   Releases. *The alternative:* GitHub's own "latest release" address, which needs no site, but
   ties every installed copy to GitHub and to the repo's name.
4. **The feed is signed too, not only the updates.** Otherwise someone who took over the site could
   hide an update or rewrite its notes, though never install anything. It uses the same key.
   After 20 days of a feed that fails its signature, Sparkle reads it anyway, without the notes
   and links, so that a lost key doesn't strand every copy.
   *The alternative:* sign only the updates.
5. **A Settings window (⌘,), with the two update settings:** *Automatically check for updates* and
   *Automatically download and install updates*. It is the app's first, and
   [#2](https://github.com/GeneaLogic/GeneaLogic/issues/2) needs one in `0.2` anyway. *The
   alternative:* a checkmark item in the GeneaLogic menu, which is smaller but not where Mac users
   look.
6. **No beta setting yet.** Sparkle can offer betas to those who opt in, and a later version can
   add that setting. Someone given a beta by hand still gets the next final release. *The
   alternative:* a third setting now, for betas that don't exist.

Agreed 2026-12-31: all six, as recommended.

## Details

- **The updater runs only in a stamped build** (`BuildVersion.current`), and never under the UI
  tests. In a development build it isn't created: the menu item is disabled, and so are the
  settings, with a line that says why. Otherwise `0.0.0 (0)` would offer to replace itself with
  the release.
- **Updates are verified before they are unpacked** (`SUVerifyUpdateBeforeExtraction`), which the
  signed feed requires. Changing the key later then needs a notarized DMG, which #67 makes.
- **The key is the user's to make,** with Sparkle's `generate_keys --account genealogic`, once. The private half stays in
  their Keychain, with a backup outside the Mac. Only the public half is checked in. A lost key can
  be replaced, as long as the Developer ID doesn't change in the same update.
- **Before the first release the feed doesn't exist,** so a check says it failed. Only stamped
  builds can see that, and none has shipped.
- **The docs that change:** the entitlements comment that says the app opens no connections,
  `NOTICE` (Sparkle and what it bundles), ARCHITECTURE, and the README, which says what a check
  sends.

## Out of scope

- **Making and publishing the feed,** the release notes in it, the signing secret in CI, and
  pointing `genealogic.app/appcast.xml` at it (#67). So is the hardened runtime on the app.
- **Betas** (fork 6), filed as its own issue.
- **The Mac App Store,** which doesn't allow Sparkle. A build for it would leave the updater out.
- **Smaller downloads that carry only what changed.** Sparkle makes them from past releases, so
  there is nothing to make them from yet.

## The Mac surface

- **Commands:** *Check for Updates…* in the GeneaLogic menu, under About, a plain item like
  *Install Command Line Tool…*. *Settings…* (⌘,) in its standard place. No context menu or toolbar
  item. Both work with no window open.
- **Keyboard:** the settings are two switches in the Tab order, and Esc or ⌘W closes the window.
  The update windows are Sparkle's own.
- **VoiceOver** reads each switch with its label, and the development-build line. Sparkle's
  windows aren't in the accessibility audit, so the hand-test listens to them once.
- **Undo:** nothing to undo.
- **Restoration:** an update relaunches the app, and the archive windows come back as after any
  quit (85).

## Verification

- **First, before the rest is built:** the sandboxed app installs an update with only those two
  exceptions, and an ad-hoc build, which is what CI makes, loads Sparkle. If either fails, the
  slice stops there and comes back to you.
- **`scripts/update-test.sh`** rehearses an update: it makes two versions of one build, signs the newer
  with a throwaway key, and serves it from this Mac, so the older one finds it. It never touches the
  real key or feed.
- **App tests:** no updater in an unstamped build or under the UI tests; the settings in both
  states; and the built app has the feed address, a public key, and both exceptions.
- **The accessibility audit** gains the Settings window, and runs at the hand-off.
- **Hand-test (the user's),** with the script: the question on the second launch; an update with an
  edit still in a field, which must be saved; an update during an import, once letting it finish
  and once choosing not to quit; the archive window back afterwards; `genea --version` in
  Terminal, now the new one; and Settings.
- **No Linux run:** neither package changes.
