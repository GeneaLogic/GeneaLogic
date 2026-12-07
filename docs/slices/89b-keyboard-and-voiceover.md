# 89b — Keyboard and VoiceOver

Specced 2026-12-05 from the [second UI audit](workstream-5-ui-audit.md) (G18):
[#45](https://github.com/GeneaLogic/GeneaLogic/issues/45), the half
[89](89-the-automated-accessibility-audit.md) left. The last slice of workstream 5.
*Forks agreed 2026-12-05, all six as recommended.*

**Problem.** 89's audit checks what each element *is*. Nothing yet checks how someone
gets *through* the app without a mouse: whether every control is reachable from the
keyboard, where focus goes after an action, and whether VoiceOver hears what the screen
shows. A read of the code finds gaps in all three.

**Layer.** App only. No format change. The engine and CLI are untouched. The tree's
relation wording is computed in the app from the `TreeLayout` it already has.

## What the read found

From the code, before the live walk (below), which confirms these and adds to them:

1. **The person pickers need Full Keyboard Access.** Every picker sheet (Resolve, Add
   Relationship, Choose Partner, Replace Person) and the tree's Choose Focus popover is a
   search field over a stack of `.plain` buttons. With FKA off (the Mac's default) Tab
   never reaches a result, and ↓ from the field does nothing. With FKA on, picking the
   fortieth match is forty Tabs.
2. **The tree reads as a flat list of names.** A card's label is the name alone. Its date
   is dropped, so is which card is the focus, and so is everything the connectors draw:
   VoiceOver can't tell a parent from a grandchild. The cards are read in the builder's
   order, not row by row.
3. **The tree can't be zoomed from the keyboard**, and a card reached by Tab may be off
   screen inside the `NSScrollView` (to confirm in the walk).
4. **A row's commands reach VoiceOver only as "Show Menu".** 83b made each row's verbs
   `ArchiveCommand`s, drawn as buttons and a context menu. VoiceOver's Actions (VO-⌘-Space)
   lists none of them by name.
5. **Nothing is announced.** No `AccessibilityNotification` anywhere. A Review decision
   removes the row and moves the selection, a delete moves an item to the Trash, the
   damage banner appears, a tree rebuild ends: VoiceOver hears none of it.
6. **Focus after an action is unmanaged** where the action removes what had focus: a
   Review decision, a deleted row, a closed sheet. `defaultFocus` is used nowhere.
7. **Handed over by 89:** whether VoiceOver opens a form's menu-style pickers (the audit
   says they have no action), and the parent/child mismatch it reported in some sheets
   without naming an element. Also the damaged-record row, which the sample can't show.

## Design forks

1. **The bar** *(recommended: FKA on reaches everything; FKA off reaches every command)*.
   With Full Keyboard Access on, every control is reachable by Tab and acts on Space. With
   it off, everything is still *doable*: every command is on the menu bar (true since 83,
   except row verbs, which have no selection to act on), and text fields and lists take
   Tab as macOS defines it. *The alternative:* make every control Tab-reachable with FKA
   off, which fights the platform's own rule.
2. **Pickers work like Open Quickly** *(recommended)*. Focus stays in the search field;
   ↑/↓ move a highlighted result, Return picks it, the first match is highlighted as you
   type. VoiceOver hears the highlighted row as selected. One shared `PersonPickList`
   serves the sheets and the popover, which today repeat the stack. *The alternative:* a
   `List(selection:)` under the field, which works but takes a Tab into the list and back.
3. **A tree card says who it is to the focus** *(recommended)*. Label: name, then
   dates, then the relation — *parent*, *grandparent*, *great-grandparent*, *child*,
   *grandchild*, *partner*, *sibling*, *partner of* a named descendant — or *focus*.
   Neutral terms, since the hourglass knows lines, not sexes. The relation follows from
   the layout's edges and generations, so it's a pure function with tests. Cards are read
   by generation, then left to right. *Considered and not recommended now:* ↑/↓/←/→
   moving between relatives. It's the richer model, but the hourglass already puts
   relatives in rows, so read order does most of it; a later issue if the hand-test wants
   more.
4. **Row commands become named VoiceOver actions** *(recommended)*. Every row that draws
   its verbs from `ArchiveCommand` also offers them as `accessibilityAction(named:)`, from
   the same source, so the Actions menu lists Resolve…, Unlink, Record Fact and the rest.
   *The alternative:* leave them in the context menu, one more step and no names.
5. **Announce what changes away from focus** *(recommended)*. An announcement where the
   result of an action isn't where VoiceOver is: a Review decision ("Confirmed. Next:
   …"), a move to the Trash, a merge, the damage banner appearing, and an external change
   arriving. Not every write: an edit in a field speaks for itself. *The alternative:*
   announce every mutation, which turns VoiceOver into a log.
6. **Focus lands on the next thing** *(recommended)*. After a decision or a delete, focus
   follows the selection to the next row (Review already moves the selection; focus
   should follow it). A sheet's first field has focus when it opens; when it closes,
   focus returns to what opened it.

## The walk

With the forks settled, the build starts with a live read: the app in its UI-test launch
mode (89's, so your recents and sample are untouched), each of 89's states visited with
FKA on, and its accessibility tree read with VoiceOver's eye: reading order, labels, and
whether each control can be reached and pressed. **Your own GeneaLogic needs to be quit
for this**, since both share a bundle id. What it finds is fixed in this slice when it is
the kind listed above; anything else is raised in a sentence first.

## Found in the walk

The live read (26 states, `debugDescription` from 89's walk) confirmed 2 (the cards were
read Marcus, Irving, Rose, Fay, Isaac, Esther: build order) and added labels the audit
passes but VoiceOver reads badly:

- **Decorative symbols are read by their raw names.** "Arrow Up Circle", "Love",
  "Sparkle", "Person Silhouette", "Calendar", "Plain Text Document" ahead of each row's
  text. Hidden where the text beside them says it; named where it doesn't (a suggested
  relationship's *stated* or *inferred*).
- **A menu's chevron is a second menu**, "Go Down", beside Add… and a relationship's
  nature, which read as its value alone ("Unspecified"). Now one menu, *Nature*.
- **Unnamed controls:** the tree's depth steppers ("3, stepper"), Add Relationship's
  Nature pop-up, New Person's two fields, and the tree's focus button, which read as a
  bare name.
- **Every name, fact and event ends in "Remove".** Now "Remove Birth".
- **Review's reasoning reads cell by cell:** "Name", "Phonetic", "98", "via Daitch
  Mokotoff", then "72", "confidence". A dimension is one element now, the confidence
  another, and a candidate card is a group named for its candidate, so its Confirm says
  whose.

## From `/code-review`

- **Return before a search picks no one.** The first match is highlighted once you type
  or press an arrow, not on open: a habitual Return in Resolve… linked whoever sorted
  first.
- **Fork 6, the rest:** a deleted selection moves to the next row (else the one before),
  and the list keeps the focus, as in Mail. A sheet's first field already has focus and
  closing it gives focus back; both are AppKit's, now pinned by a UI test. A Review
  decision hands focus on when its row leaves even if none follows, and a duplicate's
  merge from Review is a decision like the keys'.
- **⌘= zooms in too**: AppKit matches it to the `+` shortcut. Pinned by a UI test, which
  reads the zoom from the canvas's accessibility value ("125%"): a card's frame reaches
  accessibility at its unzoomed size.
- **A rebuilt canvas doesn't replay the last zoom**, and the Choose Focus list is lazy.
- **Siblings are told apart by their parent edges**, which survive pedigree collapse;
  the collapse, a marriage of two children and a cycle are tested.

## Out of scope

- **Arrow-key navigation between relatives** in the tree (fork 3's alternative).
- **Multiple selection** (#47) and **undo** (#46): `0.2`, unchanged.
- **Localization** of the new strings (#51, parked).
- **Running the audit in CI** (#102).
- **System UI:** open and save panels, alerts, Quick Look.

## Verification

- **Unit tests:** the tree relation for each kind of node (ancestors at each depth,
  descendants, partners, siblings, repeats, the focus), and the card's read order; the
  announcement wording for each case; the picker's highlight across a changing result
  set (stays on the same person, clamps when it drops out).
- **UI tests,** added to 89's walk: the picker by keyboard alone (type, ↓, Return), with
  FKA left as the machine has it; the audit still passes in every state.
- **`swift test`** and Linux as the usual guard; no engine change.
- **Hand-test (yours):** VoiceOver on, then FKA on, through the sample: open a person,
  resolve a mention by keyboard only, work Review's four lanes, read the tree from the
  focus outward, move something to the Trash and restore it. 89's fixes are read aloud
  here too, since a label the audit accepts can still read badly.
