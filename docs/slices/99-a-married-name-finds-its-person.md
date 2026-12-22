# 99 — A married name finds its person

Specced 2026-12-22 from [#8](https://github.com/GeneaLogic/GeneaLogic/issues/8). One of the
milestone's bugs: step 3 of ROADMAP's order for the rest of `0.1`.

**Problem.** Gussie Haskel marries Solomon Feldberg, and the archive records the couple. A
later record names "Gussie Feldberg", and the matcher suggests nobody: it compares a
recorded name only with the names stored on a person. The user is left to link her by hand,
or to add her a second time as somebody new.

**The rule.** When two people are recorded as a couple, the matcher also tries each one's
given name with the other's surname. It works this out while scoring and stores nothing on
the person. Recording the married name by hand still works, and still scores higher.

**Layer.** Engine only: `GeneaLogicArchive` works the names out and `GeneaLogicMatch` scores
them. **No field changes.** The spec's §6.3 gains a sentence, in both copies (fork 2).
`Matcher.toolIdentifier` goes to `/7`.

**Measured** with a prototype, on a small invented family and a copy of the real archive:

| Record | Compared with Gussie Haskel or her family | Now | With the rule |
| --- | --- | --- | --- |
| "Gussie Feldberg", nothing else | Gussie | not suggested | 82 |
| Solomon's death record, naming her as his wife | Gussie | not suggested | 87 |
| The same record | Solomon | 86 | 89 (fork 3) |
| Any "Gussie Feldberg" | a different woman stored under that name | 86 | 86 |
| "Solomon Haskel", her brother | Solomon Feldberg, **wrongly** | not suggested | 82 |

On the real archive no score of 40 or more moved, including all 23 confirmed links. It has
only 12 people, so that shows nothing broke, not how often a wrong suggestion turns up.

## Design forks

1. **Either partner may take the other's surname, until the archive shows which did**
   *(agreed)*. A person's record has no sex, and who takes whose name varies by culture, so
   "only wives" can't be the rule. Once either one has the other's surname on record,
   nothing more is worked out for that couple, which removes the "Solomon Haskel" row above. *The alternative:* always try both, which
   keeps that wrong suggestion after the user has recorded her married name.
2. **It scores 5% below a stored name, and says why** *(agreed)*. The row reads
   "Known variant, via Partner Surname": `kind` is `known-variant`, and `nameAlgo` is
   `partner-surname`, a new value in a field that is already free text. The 5% puts her
   below someone stored under that exact name when the name is all there is, and above them
   when the record also names her husband. *The alternatives:* no deduction, where the two
   tie; or 15%, where she ranks below the other woman even beside her own husband.
3. **Spouse and parent names use it too** *(agreed; wider than the issue's triage
   note, which covered the name alone)*. Otherwise one death record would match Gussie by
   her married name, and on Solomon's row say his wife's name doesn't match. These two only
   ever raise a score. *The alternative:* the name alone, leaving that contradiction.
4. **Possible duplicates don't use it** *(agreed)*. Gussie Haskel and Solomon's sister
   Gussie Feldberg would be offered for merging at 71 on their names alone, and a merge is
   the costlier mistake. A Gussie added twice because of this bug is still found: once her
   married name is on her record, the pair is offered at 75, as today. *The alternative:* use
   it when something else agrees too.
5. **A record from before the wedding still matches** *(agreed)*. The issue's example
   is a later record, but an artifact has no single date to compare: only its events, which
   may be decades older than the document. The reviewer sees the record. *The alternative:*
   compare its latest event with the marriage date when both exist.

## Details

- It needs a given name and a surname stored as separate parts. A name stored only in full
  isn't split by guesswork.
- A partner's own `married` names aren't used, so a first husband's surname doesn't pass to
  the second. Their other names all are.
- A given name and a surname are combined only when their scripts agree; untagged counts as
  Latin, as it does for the phonetic keys.
- The worked-out name is compared as a stored one is, so "Gussie Feldbers" matches too.
- A stored name wins a tie.
- Whether a surname is already on record is judged as the matcher judges names, so Anna
  Kowalska has Jan Kowalski's. One recorded only in another script isn't recognized.
- Links already confirmed keep the breakdown they were stored with.

## Out of scope

- **Changes no couple explains** (Zelig to Sidney, a surname respelled at immigration): the
  variant tables, [#23](https://github.com/GeneaLogic/GeneaLogic/issues/23).
- **Offering to save the married name** when such a link is confirmed. The person's Sources
  section already offers to add the name a record uses.
- **A parent's or step-parent's surname** passing to a child.

## The Mac surface

No new commands, controls, shortcuts or undo. Review and the inspectors show the new
suggestions in the rows they have, and VoiceOver reads the reason as part of the row.

## Verification

- **Matcher tests:** each row of the table; the ranking in fork 2; a misspelt married name;
  a birth-year conflict still sinks a namesake granddaughter.
- **Archive tests:** both directions; nothing worked out once the surname is on record;
  names stored only in full, a former husband's surname, mixed scripts, a couple of one
  person, and a partner whose record is missing; the queue and `genea match explain` agree;
  possible duplicates are unchanged.
- **App and CLI tests:** the row's wording in each.
- **Linux:** `scripts/linux-test.sh` for both packages.
- **The accessibility audit** isn't needed: no new controls.
- **Hand-test.** Claude runs the `genea` half and rechecks a copy of the real archive. The
  user's, on a throwaway sample with Fay's married name removed and Sidney's 1938 death
  record unlinked from her: Review suggests Fay Feldberg for "Fay Hanner" and says why;
  confirm it, use Add as Name… on that source, then ⌘Z twice. (Not her census line: its birthplace, "Russia", conflicts with
  "Kutno, Poland", and that alone keeps it out of Review today.)
