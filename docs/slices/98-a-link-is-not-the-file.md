# 98 — A link is not the file

Specced 2026-12-22 from [#122](https://github.com/GeneaLogic/GeneaLogic/issues/122) (split
from slice 91) and [#83](https://github.com/GeneaLogic/GeneaLogic/issues/83) (84b's
hand-test). Two of the milestone's bugs: step 3 of ROADMAP's order for the rest of `0.1`.
**A link** here is a symbolic link or a Finder alias; aliases were added at the user's request.

**Problem.** An archive can hold a link where a file's contents should be, and the obvious
repair for a file that isn't there doesn't work.

- **GeneaLogic stores links itself** *(not in the issue)*. `genea attach` on either kind
  copies the link and says it worked, and `genea verify` says OK. The archive holds only a
  pointer: move or delete the original and the contents are lost.
- **A symbolic link is followed out of the archive** by the preview, thumbnails, Save a Copy,
  the metadata scan and transcript search. An alias isn't, so it previews as nothing.
- **The checks miss them.** An alias is an ordinary small file whose size and checksum match
  its record. For a symbolic link, the check on open looks at the target and Verify looks at
  the link's own length, so the two can disagree.
- **Replace… fails on a missing file** with a raw error, because it first sets the old bytes
  aside for undo. It fails the same way on a symbolic link whose target is gone, and Move to
  Trash leaves such a link behind as a stray file.

They are one slice because Replace… is the repair a reported link needs.

**Layer.** Engine, app and CLI. **The format spec gains a rule** (fork 1) in both copies;
`schemaVersion` stays `1.0`.

- **The engine holds every rule:** telling contents from a link, following one when adding,
  refusing one it can't follow (a typed error), never reading through one in the archive, and
  the finding. All of it runs on Linux, except following an alias, which is refused there.
- **The app and `genea` only word it.** The app also asks the engine about a dropped file
  before it creates the artifact. It has no link rules of its own: a dropped link is refused
  because the sandbox stops the engine reading the original.

**Measured** with `genea`, and with a small sandboxed app reading files from a pasteboard,
which stands in for a drop:

- Every alias tried starts with the same 16 bytes (`book`, four zeros, `mark`, four zeros),
  even after losing its Finder flag. Linux can check that too; following an alias needs macOS.
- **The sandbox doesn't let the app read a dropped link's original,** of either kind. It can
  read an alias itself, and see where it points. `genea` isn't sandboxed, so it can follow both.

## Design forks

1. **The spec says a payload file holds the contents** *(agreed)*. §6.1.1 gains: a
   writer MUST store the file's contents, never a symbolic link or an alias to them; a reader
   MUST NOT read through one and SHOULD report it. The record still loads, unlike slice 91's
   rule, since only one file is affected. *The alternative:* engine behaviour only, which
   leaves another implementation free to write links.
2. **Adding a link stores its original, under the original's name** *(agreed)*. Finder
   calls an alias `letter.tif alias`, whose extension no longer says what the file is.
   *The alternative:* the link's name, which suits symbolic links only.
3. **When the app isn't allowed to read the original, it refuses and says what to do**
   *(agreed)*, and adds nothing, not even an empty artifact:

   > “letter.tif alias” is an alias, and GeneaLogic doesn't have permission to open the
   > original, “letter.tif”. Drag in the original instead, or choose the alias with
   > Add Artifact….

   A file panel should follow an alias and grant access to its original; the hand-test checks
   it. *The alternative:* open a file panel on the original so one click allows it. That is
   smoother for one alias, but a drop of ten from different folders means ten panels. It can
   come later if this grates.
4. **A link in the archive is its own finding** *(agreed)*: "Link, not a file"
   (`linked-file` in `genea verify`), with where it points if that can be told, so the user
   knows which file to give Replace…. *The alternative:* report it as missing, though Finder
   shows something there.
5. **The banner on open counts symbolic links only** *(agreed)*, as missing files. That
   check never reads a file's contents, which could download it from iCloud, so an alias is
   found by Verify. *The alternative:* read 16 bytes of every downloaded file on each open.
6. **Everywhere else, a link counts as no file** *(agreed)*. The engine gives out no URL
   for one, live or trashed, so the app shows what it shows for missing contents. For an
   alias this also stops Open in Default App, whose copy would still be an alias to the
   original. *The alternative:* a specific message at each place, as slice 90's copy has.
7. **Undoing a Replace brings back the entry without contents** *(agreed)* when there
   were none: the file is missing again, and Redo puts the new one back. A replaced link
   isn't recreated. *The alternative:* recreate it, which would have GeneaLogic write a link.

## Details

- One helper says what is at a path: contents, a link, or nothing. The checks, the reads,
  Attach, Replace, Detach, Restore and the crash recovery in `.trash/` all use it. It never
  reads a file that isn't downloaded, and Verify lists those as not checked, as now.
- A link to a folder is refused, and so is one whose original can't be found: moved, deleted
  or on a disk that isn't connected, which macOS doesn't tell apart. On Linux an alias is refused, since it can't be followed.
- `FileChange.replaced`'s `stagedPriorContent` becomes optional. Only a missing file or a
  link skips the staging; any other failure to read the old bytes still refuses the Replace.
- Move to Trash moves the link itself, never its original, and Restore puts it back.
- A delivery or an interrupted write explains a symbolic link just as it explains a missing
  file.
- **Verify reports a link at any tracked path,** records included. A symbolic link to a record
  is still read, and the next edit replaces it with a real file. One with no target stays a
  missing record, which already offers Restore.
- Verify's path for a stray link with no target is relative. Today it can be absolute.
- The index isn't rebuilt: text already read through a link stays searchable on this Mac
  until that artifact is next edited or the index is rebuilt.

## Out of scope

- **A linked folder** (`artifacts/<slug>`). It loads only if its target holds a valid
  `record.json`, so it can't expose arbitrary files, and repair already treats one as a folder.
- **Fetching a link's original in one step.** Replace… does it, and the user picks the file.
- **An option to refuse every link when adding,** for files unpacked from someone else's
  upload. The server (Phase 4) will need it: following a link there would copy the server's
  own files into an archive. Links already in an archive are never read, there as here.
- **Web links** (`.webloc`): a file in its own right, not a pointer to one.
- **Replace keeping the old bytes after a quit:** [#10](https://github.com/GeneaLogic/GeneaLogic/issues/10).

## The Mac surface

- **Commands, keyboard, restored state:** unchanged. Replace… now works on a missing file.
- **VoiceOver** reads the new finding and the refusal as it reads the others.
- **Undo:** still *Undo Replace File*, now also for a file that was missing.

## Verification

- **Engine tests,** for each kind of link, with an outside file that must be unchanged after:
  attach and replace store the contents and the original's name; a link that can't be
  followed adds nothing; Verify reports it with and without its original, and an alias
  without its Finder flag; the check on open reports a symbolic link; no read returns the
  original's contents, live or trashed; detach, restore, undo; replace, undo and redo for a
  missing file and for a link. Following an alias is tested on macOS, refusing it on Linux.
- **App and CLI tests:** the finding's wording, the banner's count, and that a refused drop
  leaves no artifact.
- **Linux:** `scripts/linux-test.sh` for both packages.
- **The accessibility audit** isn't needed: no new controls.
- **Hand-test.** Claude runs the `genea` half and opens the real archive read-only (it holds
  no links). The user's, on a throwaway archive:
  1. Drop a Finder alias, then a symbolic link, on the window: each is refused clearly.
  2. Choose the same two with Add Artifact…: the originals are added. Move the originals;
     the artifacts still show.
  3. Delete a file's contents in Finder, use Replace…, then ⌘Z and ⇧⌘Z.
  4. Put each kind of link in a file's place, reopen, and read the banner and Verify.
