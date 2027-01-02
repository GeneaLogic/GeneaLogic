# 106 — A dependency's advisories reach us

Specced 2027-01-02 from [#145](https://github.com/GeneaLogic/GeneaLogic/issues/145). It comes before
the first release ([#67](https://github.com/GeneaLogic/GeneaLogic/issues/67)), because Sparkle had
nine security advisories in 2026.

**Problem.** Nothing tells us when a Swift dependency has a security advisory or falls behind. We
stayed on swift-crypto 3.15.1 for over a year, past two major versions and three advisories.

**Layer.** Scripts, a scheduled workflow, one engine test and the lockfiles. No format, engine, CLI
or app code changes.

**Measured 2027-01-02.** The issue proposed GitHub's alerts and Dependabot. Neither covers the case
that was missed:

- **GitHub's alerts would have said nothing.** They read GitHub's advisory database, which lists 1
  of swift-crypto's 5 advisories and 3 of Sparkle's 9. None of the three that covered 3.15.1 is in
  it. All of them are on the projects' own pages, which a script can read without a login.
- **Dependabot would leave the app behind.** It does offer new major versions, and it reads Xcode
  projects. But by default it updates only what a manifest names, and the app and `genea` get
  swift-crypto through GeneaLogicKit. In the app it can bump swift-crypto, but without reading
  GeneaLogicKit's limits, so it can pick a version they refuse. (From its docs and source, not a run.)
- **The three lockfiles have already drifted:** swift-asn1 is 1.7.0 in GeneaLogicKit and 1.7.1 in
  the CLI and the app. The newest is 1.8.1. The other three packages are current.
- **One pass can update all three.** Tried on a copy: `swift package update` twice, and for the app,
  deleting its lockfile and letting `xcodebuild` resolve again. All three agreed afterwards.

## Design forks

1. **Our own check, like the SQLite one, and not Dependabot.** `scripts/dependencies.sh --check`
   compares every pin with its project's tags and advisories, and a workflow files issues.
   *The alternative:* Dependabot's pull requests arrive already tested, but each would still need
   the app's and the CLI's lockfiles updated by hand.
2. **Advisories daily, one issue each; versions monthly, one issue for all.** An advisory's issue is
   filed once, so closing it is how we say it doesn't affect us. The monthly issue is refreshed in
   place, as SQLite's is. *The alternative:* versions daily too, which in December would have meant
   an issue most weeks.
3. **`scripts/dependencies.sh --update` updates all three lockfiles together,** on a Mac. It stays
   within the manifests' limits. A new major version is reported but left to us, since it changes
   two manifests (101) and maybe code.
4. **GitHub's alerts go on as well,** as a second source that costs nothing, without its automatic
   pull requests. It is a repository setting, so it is yours to turn on, or to tell me to.
5. **The vendored SQLite update ([#36](https://github.com/GeneaLogic/GeneaLogic/issues/36), 3.53.4 →
   3.55.0) joins this slice,** as its own commit. It has a script already, and needs the same test
   runs as swift-asn1. *The alternative:* a slice of its own.

Agreed 2027-01-02: all five, as recommended. *Changed the same day, after `/code-review`:* an
advisory is filed again if the version that fixes it changes, because a first fix can turn out
incomplete.

## Details

- **An advisory counts unless our version is at or above every version it names as fixed.** The
  affected ranges are free text ("All", "4.0.0 - 4.3.0", "<=5.1.1"), so they aren't parsed. This can
  report one that doesn't affect us, never the reverse as long as the fixed versions are right. One
  that names no fixed version is always reported.
- **Only an issue carrying our label counts as already filed,** open or closed. Anyone can open an
  issue here, but not label it.
- **An issue gives the advisory's ID, severity and link,** and our version. It doesn't copy the
  advisory's text. It gets the earliest open milestone, as SQLite's does.
- **The newest version is the highest final tag,** not the latest release: swift-argument-parser
  released 1.7.2 after 1.8.2.
- **A check that can't read a project fails,** and GitHub emails about it. It never passes as "nothing
  found". The packages come from the lockfiles, so a new one is covered without a list to maintain.
- **`DependencyPinsTests`:** a package pinned in more than one lockfile is at one version in all.
- **CONTRIBUTING** gains a short section on updating dependencies.

## Out of scope

- **Advisories for the vendored SQLite.** Its monthly check stays as it is.
- **The GitHub Actions our workflows use.** They matter more once CI holds signing secrets, so they
  belong with #67.
- **Updating without us.** Nothing merges or opens a pull request by itself.

## The Mac surface

None: nothing a user sees changes.

## Verification

- **`scripts/dependencies-test.sh`, in CI,** runs the rules on saved data: each odd range above, an
  advisory with no fix, a pre-release fix, an older release published later, a new major version, and
  an unreadable project. Pinned to swift-crypto 3.15.1, it must report the three that were missed.
- **Both packages on macOS and Linux, and the app's tests,** for swift-asn1 and SQLite.
- **No accessibility audit:** the UI doesn't change.
- **After the merge,** since GitHub runs a scheduled workflow only from `main`: start it by hand once.
  It should find nothing and file nothing.
- **Hand-test (the user's):** open an archive in the app and search it, which exercises the new SQLite.
