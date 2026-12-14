# 92 — ⌘⌫ edits text, and Review decides once

Specced 2026-12-14 from the workstream 5 exit review:
[#109](https://github.com/GeneaLogic/GeneaLogic/issues/109) and
[#110](https://github.com/GeneaLogic/GeneaLogic/issues/110). Step 3 of ROADMAP's order for
the rest of `0.1`.

**Problem.** Two ways in skip what a command is meant to do first.

- **⌘⌫ typed in a text field runs the tab's delete.** Slice 82 hands it back to the
  field as `deleteToBeginningOfLine:`, but the check never matches:
  `isTypingShortcut(of:)` compares the event's `charactersIgnoringModifiers` (U+007F,
  `NSDeleteCharacter`) with SwiftUI's `KeyEquivalent.delete` (U+0008). With the caret in
  the sidebar search or an inspector field, ⌘⌫ trashes the selected artifact, asks to
  delete the selected person, or declines the selected Review row. All undoable; the
  edit the user meant is lost.
- **Three Review pane buttons write without the one-decision guard.** Record and Not
  This (relationships lane) and Not a Duplicate (duplicates lane) call the model
  directly, so they aren't counted in `reviewDecisionsInFlight` and aren't disabled by
  it. With a write waiting on the archive lock, Record then ⌘↩ records the relationship
  twice.

**Layer.** App only. No format, engine or CLI change.

## Design forks

1. **One slice for both** *(agreed)*. Same review, same layer, the same rule (a
   way into a verb goes through its command), and together they fit a screenful.
   *The alternative:* two slices, one per issue, for a smaller PR each.
2. **Match the key by its AppKit character** *(agreed)*. A small map from a
   `KeyEquivalent` to the character AppKit reports for it, where the two differ:
   `.delete` U+0008 → U+007F. Every other key SwiftUI names (Return, Escape, Tab,
   Forward Delete, the arrows, letters) already reports the same character. *(Specced
   with Forward Delete differing too; it doesn't: SwiftUI names it U+F728, as AppKit
   does.)* The comparison moves into a
   pure `matches(_ event:, _ shortcut:)` so a test can hand it an event. *The
   alternative:* compare the event's `keyCode` (51 for Delete). Unambiguous for Delete,
   but it is a physical key, so a letter shortcut would need a second path by
   character; and the map keeps one path for every key.
3. **The pane buttons run the commands, keeping their own titles and symbols**
   *(agreed, as #110 says)*. Each calls `model.perform(.acceptSuggestion /
   .declineSuggestion, on: .review(item.target))` and is disabled on
   `!model.canOffer(…)`. So they also do what ⌘↩ / ⌘⌫ already do: VoiceOver hears the
   outcome ("Recorded", "Dismissed", "Marked not a duplicate"), and focus moves on when
   the row leaves. *The alternative:* wrap the direct calls in `decide` and gate them
   by hand: the same effect today, and the drift CLAUDE.md's command rule exists to
   prevent.

**In the same change (routine):** the empty artifact pane's Attach File…
(`ArtifactDocumentPane`) asks `canOffer`, as every other in-pane surface does, instead
of `canPerform`, which greys it while a sheet is up.

**Added from `/code-review`:** the duplicates lane's Keep “…”… buttons, and Review ▸
Merge People…, wait for a decision in flight too. The spec had them out of scope because
a merge already *counts* as a decision (89b), but nothing *waited* for one: Not a
Duplicate then Keep would record the pair as different and merge it. And a surface whose
action runs in place of `perform` (Attach File…, an affordance's or toolbar item's
`action`) asks `canPerform` before it runs, as `perform` does.

## Out of scope

- **The rest of step 3** ([#114](https://github.com/GeneaLogic/GeneaLogic/issues/114),
  [#111](https://github.com/GeneaLogic/GeneaLogic/issues/111),
  [#63](https://github.com/GeneaLogic/GeneaLogic/issues/63),
  [#115](https://github.com/GeneaLogic/GeneaLogic/issues/115)): their own slices, in that order.

## The Mac surface

- **Commands:** no new verb. Three pane buttons now run `acceptSuggestion` /
  `declineSuggestion`; their titles and symbols are unchanged.
- **Keyboard:** ⌘⌫ in an editable text field deletes to the start of the line and runs
  nothing else, on every tab. Outside a field it runs the tab's delete, as now. In a
  sheet the menu item is already off, so the field gets the key as it does today.
- **VoiceOver:** the three pane buttons announce their outcome and hand focus on, as
  the keys do. A pane button greyed while a decision lands reads as dimmed.
- **Undo:** unchanged. The writes and their undo names are the same; ⌘⌫'s text edit
  is the field's own undo.
- **Restore:** nothing new.

## Verification

- **App unit tests:**
  - `matches` on a synthesized Delete key-down (`keyCode` 51, characters U+007F) with
    ⌘ matches ⌘⌫; with ⇧⌘, or without ⌘, it doesn't. ⌘↩ still matches Return. The
    existing `typedDeleteGoesBackToAField` only checked the declaration, which is how
    the bug passed.
  - On a relationship row and a duplicate row, `perform(.acceptSuggestion /
    .declineSuggestion, on: .review(…))` counts as a decision while it is in flight,
    and both commands are refused until it lands.
- **UI test** (`TextFieldKeyTests`, the audit's scheme): text typed in the sidebar search,
  ⌘⌫ clears it, and the selected artifact is still in the sidebar with the Trash count
  unchanged. Runs at hand-off (until [#102](https://github.com/GeneaLogic/GeneaLogic/issues/102)
  puts it in CI).
- **The accessibility audit** at hand-off: the slice changes pane buttons and a key.
- No Linux run needed: app only.
- **Hand-test (the user's):** ⌘⌫ in the sidebar search and in an inspector field on
  Artifacts, People and Review; Record, Not This and Not a Duplicate on the sample
  archive, each announced, and ⌘Z undoing each.
