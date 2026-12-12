# 91 — A record's paths stay in the archive

Specced 2026-12-12 from slice 90's `/code-review`:
[#120](https://github.com/GeneaLogic/GeneaLogic/issues/120).

**Problem.** The engine joins values from records into paths and never checks that a
value is one path component. Three of them reach writes that move or delete:

- **An artifact's or file's `uid`** names its trash folder. Deleting an artifact resets
  `.trash/<uid>/` first, so `ART-../../x` removes a folder outside the archive.
- **A file entry's `path`** is joined to the artifact folder. Detach moves what it names
  into `.trash/`, so `../other-artifact/record.json` trashes another artifact's record.
  Copy, Quick Look and Open in Default App read through the same join.
- **A trash entry's `originalSlug`** is where Restore moves the payload back to.

The manifest's entry paths are joined to the root too, but only for reads (a size, a
hash); repair writes only where it holds a copy the engine wrote itself. A conclusion
record's `uid` is already safe: spec §2 loads it only from a file named `<uid>.json`,
and a name can't hold `/`. The trigger is an archive written elsewhere (synced,
delivered, crafted or corrupt), as for slice 90.

**Layer.** Model and engine. **A format change, reader side only:** the spec gains a
rule that a reader refuses these values (§4, §5, §6.1.1, and the trash entry in §2), in
both copies. Nothing GeneaLogic has written breaks, no writer changes, and
`schemaVersion` stays `1.0`. The app and CLI get it for free; neither changes.

## Design forks

1. **Refuse at decode, not at each join** *(agreed)*. One rule, at decode, covers
   every consumer: the app, `genea`, and the server later. A refused artifact record is
   an unreadable record, the channel slice 55 built: the rest of the archive opens, the
   banner and the placeholder row say which record, and slice 59's repair restores the
   last copy GeneaLogic wrote. *The alternative:* check at each of the ~40 joins. Each
   then needs its own answer for "refused", and a join added later without one reopens
   the hole. *#120's open question; spec §7 doesn't cover it.* **Agreed: at decode.**
2. **The rule is one path component, not the id's full shape** *(agreed)*. A value
   passes if it is non-empty, holds no `/` or NUL, and isn't `.` or `..`. It applies to
   **every `uid` and id reference** (in `RecordID`'s decoder, so one place), to a file
   entry's **`path`**, which also may not be the reserved `record.json` under case-fold +
   NFC, and to a trash entry's **`originalSlug`**. *The alternative:* require spec §4's
   `PREFIX-UUIDv7` shape. That is a much larger promise (the tests, and anything
   hand-made, use ids like `PER-1`) with no further safety, so it stays a writer rule.
   Leading dots, `:` and `\` are left alone: each stays inside the folder, and refusing
   one would refuse a name some earlier writer may have used. **Agreed: one component.**
3. **A manifest entry with such a path refuses the open** *(agreed)*. Its `path` is
   relative to the root and may have several components, each held to fork 2's rule, and
   it may not start with `/`. The manifest is one file, so a refused entry is a manifest
   that doesn't decode, and `open` fails as it does for any corrupt manifest, saying
   which entry (slice 63). Only the engine writes these entries, so a `..` has no
   legitimate origin. *The alternative:* skip the entry and report it as a finding. The
   archive then opens, but that is a new kind of finding and a manifest the next write
   rewrites without it, for a case that is read-only today. **Agreed: refuse the open.**
4. **A containment check behind the decoder, at the joins that move or delete**
   *(agreed)*, as slice 90's fork 4. `ArchiveLayout` builds the trash folder from a
   `uid`, the artifact folder from a slug, and a file's URL from its `path` through one
   check that the result is the folder plus exactly those components; otherwise it
   throws (`ArchiveError.pathOutsideFolder`) and nothing moves. The decoder makes it
   unreachable; it is there so a later change to decoding can't quietly reopen it. Read
   joins rely on the decoder alone.
5. **The index is rebuilt once** *(agreed)*. `ArchiveIndex.schemaVersion` goes from
   7 to 8, so a cache built before the rule is rebuilt from records read under it. The
   cost is one rebuild per archive on first open.

## Out of scope

- **A payload file that is a symbolic link** is followed by reads and hashing. #120 lists
  it as separate and smaller; it is a sweep finding, not a decode rule:
  [#122](https://github.com/GeneaLogic/GeneaLogic/issues/122).
- **Two file entries naming one `path`.** Detaching one trashes the other's bytes. It
  stays inside the folder, and the writer already refuses it; a reader rule is its own
  question.
- **How a file's names are shown** ([#121](https://github.com/GeneaLogic/GeneaLogic/issues/121)).

## The Mac surface

Nothing changes for a well-formed archive. A record refused by the rule shows as any
unreadable record does today, with the existing banner, placeholder row and repair
offer. No commands, keyboard path or VoiceOver change, so the accessibility audit isn't
needed at hand-off.

## Verification

- **Model tests:** the rule on a table (`..`, `.`, empty, `a/b`, a NUL, `record.json`,
  `Record.JSON`; `1:2.jpg`, `.hidden`, `PER-1` pass) for `RecordID`, `FileEntry.path`,
  `originalSlug` and a manifest entry path (`artifacts/a/b.jpg` passes, `/abs`,
  `artifacts/../x` and `artifacts//x` don't). Round-trips unchanged.
- **Engine tests,** each with a sentinel outside the archive that must survive:
  - an artifact whose `uid`, a file's `uid` or a file's `path` breaks the rule opens as
    unreadable, the rest of the archive opens, and repair restores the preserved copy;
  - a trash entry with a hostile `originalSlug` doesn't decode, so it isn't listed, and
    a restore by `uid` brings the artifact back under a slug from its title;
  - a manifest with a `../` entry refuses `open`, and the message names the entry;
  - the containment check throws on each moving join when handed a hostile value
    directly.
- **Linux:** `scripts/linux-test.sh`.
- **Hand-test** (Claude can run it): `genea` against a throwaway archive staged with
  each hostile value, plus the real archive opened read-only to confirm nothing it holds
  is refused and the index rebuilds.
