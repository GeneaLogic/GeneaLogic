# 90 — A file's name stays in the preview folder

Specced 2026-12-07 from the workstream 5 exit review:
[#113](https://github.com/GeneaLogic/GeneaLogic/issues/113).

**Problem.** `ArchiveModel.temporaryCopy(of:id:originalName:)` builds
`tmp/GeneaLogicPreview/<id.raw>/<originalName>`, removes whatever is there, and copies
the file in. Neither value is checked. A record or a trashed item whose `originalName`
or file `uid` holds `/` or `..` sends the remove and the copy outside the preview
folder, as far as the sandbox reaches, which includes the open archive. Quick Look,
Copy, Open in Default App and the pop-out preview all go through it, for live and
trashed files. An archive written elsewhere (synced, delivered, crafted or corrupt) is
enough.

**Layer.** Engine and app. A small pure helper in `GeneaLogicArchive` (fork 5), and
`temporaryCopy` in the app calls it. No format change, and the CLI is untouched. Nothing
in the engine or CLI uses `originalName` as a path today: the engine names files with
`Slug.sanitize`, and the CLI only prints it.

## Design forks

1. **What `/` becomes: `:`** *(recommended)*. A POSIX name can't hold `/`, but it can
   hold `:`, and Finder shows `:` as `/`. So writing the copy with `/` → `:` makes
   Finder, Mail and the pop-out show exactly the name the record holds. `:` itself is
   left alone: it is how a legitimate Finder name such as `1/2 scan.jpg` arrives as
   `originalName` (`1:2 scan.jpg`), and replacing it would rename the user's file.
   *This departs from #113*, which says to strip `:` too. *The alternative:* `/` → `-`
   (and leave `:`), which is plainer but shows a different name from the record's.
   **Agreed: `/` → `:`.**
2. **What else the reduction does.** NUL is dropped (a path can't hold it), and so are
   leading dots, which also takes care of `.` and `..`. An empty result falls back to
   `source.lastPathComponent`, and if that is empty too, to `file`. Nothing else
   changes: spaces and non-ASCII names are legitimate. *Changed at the hand-test
   (2026-12-09):* the spec kept a leading dot, but `../../escape-check.txt` became
   `..:..:escape-check.txt`, which Finder treats as invisible and refuses to paste. A
   copy the user can't see is broken for every consumer, and a real file in an archive
   is unlikely to start with a dot (`Slug` already strips them). A name too long for the file system isn't truncated: the copy
   fails and says so through `actionError`, as any failed copy does today. A real
   `originalName` came from a file-system name, so only a hostile one can be too long.
3. **The id directory gets the same reduction** *(agreed)*. Two hostile ids that
   reduce alike share a directory, and the later copy replaces the earlier: harmless,
   and only a hostile archive can do it. *The alternative:* name the directory by a
   hash of the raw id, which never collides but makes the temp folder unreadable when
   debugging. **Agreed: the same reduction.**
4. **A containment check behind the reduction** *(agreed)*. The destination is built
   by a helper that returns it only if its standardized path is exactly the
   standardized folder plus the given components; otherwise nothing is removed or
   copied and `actionError` says the copy couldn't be made. The reduction should make
   this unreachable; it is there so a later change to the reduction can't reopen the
   hole quietly. **Agreed: include it.**
5. **The helper lives in the engine** *(agreed, after discussion)*. `LocalFileName`, in
   `GeneaLogicArchive` beside `Slug`, holds the reduction and the containment check;
   `temporaryCopy` stays in the app and calls them. Filed work will write files out
   under the user's names: drag-out ([#16](https://github.com/GeneaLogic/GeneaLogic/issues/16), `0.2`), export to Finder
   ([#93](https://github.com/GeneaLogic/GeneaLogic/issues/93)), a GEDCOM bundle's media ([#76](https://github.com/GeneaLogic/GeneaLogic/issues/76)), and an iOS app's own
   temporary copies, which can't reuse the Mac app's code. Left in the app, each would
   likely rebuild it without the check. The two rules differ by purpose and are
   documented side by side: `Slug.sanitize` makes a **portable** in-archive name (it
   replaces `/`, `\` and `:`, strips leading dots); `LocalFileName` keeps the user's
   name **faithful** on this machine. An export picks by destination: a zip or GEDCOM
   bundle wants the portable one, a drag to Finder the faithful one. The cost is a small
   public API (no stability promise while `0.x`) and a Linux run. *The alternative:*
   the app, with a note on #16 and #93.

## Out of scope

- Whether the engine should reject or normalise such names on load: #113's open
  question. Spec §7's open/closed rules don't cover it, and with no engine consumer of
  `originalName` as a path there's nothing to protect there yet. Filed as its own
  `decision` issue if wanted.
- Save a Copy…: it proposes `originalName` in the save panel, which the user sees and
  confirms, and the panel builds the path. Left as is.
- The Continuity Camera scan folder: its name is the app's own timestamp.

## The Mac surface

Nothing a user sees changes for a well-formed archive, so no commands, keyboard path,
VoiceOver, undo or restoration change. For a hostile name the copy now opens under the
reduced name. The accessibility audit isn't needed at hand-off: no view changes.

## Verification

- **Engine tests** (`swift test`, and Linux):
  - the reduction, on a table: `../../escape.txt`, `a/b.jpg` → `a:b.jpg`, `1:2.jpg`
    unchanged, `.`, `..`, empty, a NUL, `.hidden` → `hidden`, and a fallback that is
    itself `..`;
  - the containment check accepts reduced components and refuses `..`, `a/b` and an
    empty component.
- **App tests:**
  - `temporaryCopy(of:id:originalName:)` with a hostile name **and** a hostile id
    (`../../x`) writes inside `GeneaLogicPreview/<reduced id>/`, and a sentinel file
    where the unreduced path would land is untouched;
  - the existing same-name test still passes (#87's copies keep the user's name).
- **Hand-test:** Quick Look, Copy (paste into Finder) and Open in Default App on a
  normal file and on one named `1/2 scan.jpg` in Finder; each keeps its name. Claude
  can stage a throwaway archive with a hostile `originalName` for the same three, if
  wanted.
