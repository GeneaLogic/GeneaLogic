# GeneaLogic — Roadmap

> **Direction only:** where the project is going, in what order, and what each stage
> must achieve. It describes the platform in [ARCHITECTURE.md](ARCHITECTURE.md).
>
> - **Slice specs** live in [`slices/`](slices/), one file per slice. A future slice's
>   spec is written there before it is built; a shipped one stays as the record.
> - **Decisions and gotchas** per slice are in [`SLICE-LOG.md`](SLICE-LOG.md); the
>   invariants are in [`../CLAUDE.md`](../CLAUDE.md).
> - **Status per piece of work** is in [issues](https://github.com/GeneaLogic/GeneaLogic/issues) and
>   [milestones](https://github.com/GeneaLogic/GeneaLogic/milestones). *Now* below says which workstream is current and
>   what it is for.

## How work is tracked

- **Milestones say when; labels say what.** A milestone is a release, named by version:
  `0.1` is the first public build; `0.2` is app development that needs no format change;
  `0.3` is format additions, landed before `1.0` locks the format; and `1.0` is reserved
  for a format and CLI stability promise. Labels name the layer (`engine`,
  `app`, `cli`, `format`) and the kind (`bug`, `decision`, `feature-request`,
  `enhancement`). `parked` marks a deliberate deferral, and the issue says what un-parks
  it. Issues are not tagged by slice; a slice's PR links the issues it closes.
- **Capture: every idea is an issue, filed when it comes up.** However rough, it goes in
  as a `feature-request` with no milestone; a defect goes in as a `bug`. Issues are the
  one searchable, linkable place for work. This document doesn't hold ideas of its own:
  it gives direction and order, and links to the issues.
- **Triage: each issue gets a milestone, or `parked` with what un-parks it.** An accepted
  `feature-request` becomes an `enhancement`. A `decision` issue can be milestoned before
  it is settled; the decision is part of the milestone's work.
- **Cadence: at every slice boundary**, before the next slice starts. The queue is the
  open issues with neither a milestone nor `parked`:
  `gh issue list --search "no:milestone -label:parked"`. The SQLite freshness workflow
  files its issue against the earliest open milestone, so it doesn't wait in the queue.
- **The app version is independent of the archive format version**
  (`genealogic-archive-1.0`). App `1.0` and format `1.0` are different promises.

## Sequencing principle

```
   format spec + model              ← locked first; round-trip tested
        │
   engine (CRUD + index + integrity + sync)
        │
   Mac app: archive → conclusions → matching
        │
   share-readiness (Phase 3.5)      ← now: safe for strangers, public, releasable
        │
   app development, by milestone (0.1, 0.2, … 1.0)
        │
   Vapor publishing (Phase 4)
```

**Lock the archive format and the package contract first**, because they are the most
expensive things to change later and everything else depends on them. The Mac app and
Vapor are both thin front-ends over the package, so neither can get ahead of its
contract. App development comes before Vapor because Vapor has no audience until the
app is worth using.

## How a slice is specified

**Write the whole slice down before building any of it.** A slice ladder entry that
says only "add X" gets designed mid-implementation, which is where scope creep, missed
format questions, and half-answered design forks come from — 43b was reshaped in flight
because the UX question hadn't been settled on paper, and 44i grew a format change once
real data hit it. Both worked out, but only because the fork was put to the user
explicitly rather than decided quietly.

A slice spec is written to **`docs/slices/<n>-<kebab-title>.md`**, linked from its
issue, and agreed before implementation starts. It names:

1. **The problem** — what a user can't do today, in one or two sentences.
2. **The layer** — engine / model / CLI / app, and whether it touches the **format**.
   A format change is its own slice, or at minimum its own explicit sub-decision, and
   it must be settled *first*: it is the most expensive thing to get wrong.
3. **The design forks** — the choices with more than one defensible answer, each with
   a recommendation. **Settle these with the user up front**, not at the point in the
   code where they block progress. (44h's "reuse `PersonFact` or add `RecordedFact`"
   is the model: asked and answered before a line was written.)
4. **What's explicitly out of scope**, and which slice it belongs to instead.
5. **How it will be verified** — which tests, whether it needs Linux verification,
   and what the user should hand-test.
6. **The Mac surface**, for anything a user sees or does — settled with the forks, so it
   is designed rather than retrofitted (most of the second UI audit was retrofit):
   - **Commands:** each new verb is an `ArchiveCommand`, and the spec says where it
     appears: the menu bar, a shortcut, a context menu, the toolbar.
   - **The keyboard path,** with Full Keyboard Access on and off, and where focus lands
     after the action.
   - **What VoiceOver hears:** labels, the row's actions, and an announcement when the
     result lands away from focus.
   - **Undo,** and the name the Edit menu gives it.
   - **What a window restores** after a quit.

   The list grows as the platform work does. **Automation** joins it with App Intents
   ([#71](https://github.com/GeneaLogic/GeneaLogic/issues/71)): whether the feature is exposed to Shortcuts, Siri and
   Spotlight.

Then implement the whole spec in one pass. Mid-slice questions that the spec already
answers should not be re-litigated; genuinely new ones — a fork the spec missed, or
data that contradicts it — get raised in a sentence and answered before proceeding,
the same rule as §*How work is scoped* in [`../CLAUDE.md`](../CLAUDE.md).

Slice size follows from this: **if the spec can't be written in a screenful, or the
log entry for it won't fit in ~20 lines, it's two slices.**

## Done

| Phase | What it delivered | Record |
| --- | --- | --- |
| 0, 1a, 1b | Format spec and model; the archive engine; the SQLite index and `genea` CLI | [phase-0-1](slices/phase-0-1.md) |
| 2 | The Mac app manages an archive end to end (slices 1–39, UI audit F1–F14) | [phase-2](slices/phase-2.md) |
| 3 | Conclusions, the derived tree (40–44h) and the matcher (45–45p, 46, 46b) | [phase-3](slices/phase-3.md), [matcher](slices/phase-3-matcher.md) |
| 3.5 (1) | Multi-writer and sync: one machine (47, 51, 52), two machines (48–50e, 60–61); language and build debt (53, 54) | [phase-3-5](slices/phase-3-5.md), [48–50](slices/48-50-cross-machine-sync.md) |
| 3.5 (2) | Format stress testing: *it either works or it reports* (55–59, 62–71) | [62–66](slices/62-66-format-stress-testing.md), [exit review](slices/workstream-2-exit-review.md) |

Every shipped slice has its own file in [`slices/`](slices/README.md).

## Now — Phase 3.5: share-readiness

**Goal:** the project is safe to hand to strangers — no data-loss footgun, no personal
data in the repo, and an archive that survives two writers. "Share" means
**open-sourcing the project**, not sharing one archive.

**Exit criterion:** the public repo exists under the GeneaLogic organization with no
family data reachable from any ref; a stranger can build and test it from the README;
and the release pipeline produces a signed, notarized, versioned build.

| # | Workstream | State |
| --- | --- | --- |
| 1 | Multi-writer / sync | ✅ done |
| 2 | Format stress testing | ✅ done (2026-10-09) |
| 3 | Go public — slices 72–76 (with 74b) | ✅ done (2026-10-12) |
| 4 | Triage | ✅ done (2026-10-12) |
| 5 | Mac-likeness, second pass — slices 77–89b | ✅ done (2026-12-07) |
| 6 | **Distribution** | **now** |

### Workstream 3 — go public

Worked in this repo on slice branches as usual. The public repo starts from the result.

| Slice | Contents |
| --- | --- |
| [**72**](slices/72-roadmap-is-direction.md) | ROADMAP becomes direction only; shipped specs move to `docs/slices/` |
| [**73**](slices/73-a-stranger-can-build-it-from-the-readme.md) | License, `NOTICE`, trademark policy, README (with a short GeneaLogicKit example and *no API stability promise while `0.x`*), CONTRIBUTING (absorbing `TESTING.md`), housekeeping |
| [**74**](slices/74-the-family-is-fictional.md) | One fictional family; the family-data scrub of code, fixtures, comments and docs onto it, and a guard against it coming back |
| [**74b**](slices/74b-a-stranger-has-something-to-open.md) | One sample archive built from that family: `make-demo-archive.sh`, README screenshots, a first-run sample on the welcome screen |
| [**75**](slices/75-the-app-is-called-genealogic.md) | Identity: `PRODUCT_NAME` `GeneaLogic`; bundle IDs `app.genealogic.GeneaLogic` / `app.genealogic.GeneaLogicTests`; document type `app.genealogic.archive`. Not a format change. Resets the sandbox container (known archives, preferences) once |
| [**76**](slices/76-the-project-is-public.md) | Snapshot into `GeneaLogic/GeneaLogic`; labels and milestones there; the scrubbed open issues re-filed; tracking moves to issues |

**Settled 2026-10-10:**

- **A new repo from a scrubbed snapshot**, not a rewritten history. GitHub keeps old
  commits reachable through closed PRs, so a force-push cannot unpublish them. This repo
  stays private as the full record.
- **Apache-2.0** for the code: permissive, contributions are licensed under it by default
  (§5), and it grants no trademark rights (§6). **The spec is CC-BY-4.0** (settled in 73):
  it is copied into every new archive, and its header carries the attribution. The header
  also says GeneaLogic claims no rights in an archive's contents.
- **Issues are re-filed, not transferred.** GitHub can't move an issue from a private repo
  to a public one. Only the open issues moved, as #1–#13; references to closed ones became
  short inline descriptions in 76.
- **The bundle ID contains a family name**, so 75 is part of the scrub, not separate
  from it.

### Workstream 4 — triage

Every open issue now has a milestone, or is parked with the trigger that un-parks it. The
ROADMAP's refactors and contributor-docs work were filed as issues. Two calls worth keeping:

- **The trash's format question is `0.3`'s:** [#10](https://github.com/GeneaLogic/GeneaLogic/issues/10) and [#11](https://github.com/GeneaLogic/GeneaLogic/issues/11), un-parked to be decided together.
  Widening `TrashEntry.kind` is what they settle. [#2](https://github.com/GeneaLogic/GeneaLogic/issues/2) (a Trash button and auto-delete)
  needs no format change and stays in `0.2`. *Re-triaged 2026-11-21; it was one `0.2` slice.*
- **The gazetteer and the name-variant table became one `0.3` decision ([#23](https://github.com/GeneaLogic/GeneaLogic/issues/23))**, ahead of
  [#15](https://github.com/GeneaLogic/GeneaLogic/issues/15). The tables may live in the archive (a format change), and "nearby" may need a new
  match `kind` (a closed vocabulary). Both have to be settled before `1.0`, even if a real
  gazetteer comes later. It depends on workstream 6, which settles bundling and the App Group
  container.

### Workstream 5 — Mac-likeness, second pass

**The app's floor stays at macOS 26.** [77](slices/77-does-documentgroup-fit-the-engine.md)
tested whether an archive could be a read-only `DocumentGroup` document, the one
macOS 27 feature that justified a move. It can't: Save and ⌘S replace the whole package
even for a viewer, and nothing supported removes them. So the window behaviour stays
hand-built, and the pass improves it by hand. A later reason to move to 27 can still be
weighed on its own.

| Slice | Contents |
| --- | --- |
| [**77**](slices/77-does-documentgroup-fit-the-engine.md) | Prototype: no-go on `DocumentGroup` |
| [**78**](slices/78-split-archivemodel-by-domain.md) | Split `ArchiveModel.swift` by domain ([#19](https://github.com/GeneaLogic/GeneaLogic/issues/19)). Code moves into files, and model logic is separated from macOS-only UI. No new observable sub-models unless the scale slice's measurements call for them |
| [**79**](slices/79-split-artifactdetailview.md) | Split `ArtifactDetailView.swift` ([#20](https://github.com/GeneaLogic/GeneaLogic/issues/20)) into `View` types that each take only the data they read, not computed `some View` sections |
| [**79b**](slices/79b-row-identity.md) | Row identity: editable lists were identified by `\.offset`, so a mid-list delete handed state to the wrong row. A row is now identified by its value (a mention by `localRef`), a write finds its element by value, and focus comes back to an edited row. Not a format change |
| [**80**](slices/80-inspector-toolbar-layering.md) | Works around [#9](https://github.com/GeneaLogic/GeneaLogic/issues/9) (inspector and toolbar layering), a SwiftUI bug reported as FB25320177 |
| [**81–89**](slices/workstream-5-ui-audit.md) | **The audit:** a second UI audit (G1–G24) from the user's notes, a run-through of the sample archive, Apple's HIG and SwiftUI guidance. Its ladder: small ones (81); the menu bar as the command map (82–83); the window's structure (84) and artifact thumbnails (84b); window and document lifecycle (85); a visible trash (86); copy and Quick Look (87); the document icon (88); accessibility: the automated audit (89), then keyboard and VoiceOver (89b) |

**What keeps it Mac-shaped:** the spec's Mac surface (§ *How a slice is specified*),
the one command source (`ArchiveCommand`), the accessibility audit at each UI slice's
hand-off, and a UI audit at each milestone's close, the next at `0.2`'s
([#104](https://github.com/GeneaLogic/GeneaLogic/issues/104)).

**The rest of `0.1`** runs alongside workstream 6, in the order given there.

### Workstream 6 — distribution

**Developer ID, notarization and a DMG, with `genea` inside the app** — one download,
and the app and CLI are always the same version. The Mac App Store stays possible (the
app is already sandboxed), but a sandboxed `genea` cannot open user paths from
Terminal, which breaks the agent-drives-the-CLI case 47 was built for.

**The order, for the rest of `0.1`.** Most of distribution is waiting on enrollment,
so the rest of `0.1` fills the wait. *Settled 2026-12-07.*

1. **[#113](https://github.com/GeneaLogic/GeneaLogic/issues/113) first:** a file's name can take its temporary copy outside the preview
   folder, which can reach the open archive. Then [#120](https://github.com/GeneaLogic/GeneaLogic/issues/120), the engine's side of it: a
   record's file `path` or `uid` can point outside its folder.
2. **Enrollment ([#66](https://github.com/GeneaLogic/GeneaLogic/issues/66)): individual.** *Settled 2026-12-12.* Showing "GeneaLogic" as
   the developer would need a legal entity and a D-U-N-S number, and a DMG barely shows
   the name anyway: it is in the signature, not the first-launch dialog. CI signs and
   notarizes with an App Store Connect API key and the exported Developer ID
   certificate, never an Apple Account password, so a leaked secret can be revoked on
   its own and reaches no account. **Revisit** if a second maintainer needs to sign releases, or if
   GeneaLogic runs a hosted service that holds other people's data. Then convert the
   membership to an organization rather than moving the app to a new team: the Team
   ID is in every signature and App Group identifier, and converting keeps it.
3. **While enrollment is pending,** the work that needs no certificate:
   - **The bugs, by consequence:** [#109](https://github.com/GeneaLogic/GeneaLogic/issues/109) (⌘⌫ in a text field), [#110](https://github.com/GeneaLogic/GeneaLogic/issues/110) (Review's
     decision guard), [#114](https://github.com/GeneaLogic/GeneaLogic/issues/114) (archive access), [#111](https://github.com/GeneaLogic/GeneaLogic/issues/111) then [#63](https://github.com/GeneaLogic/GeneaLogic/issues/63) (Review's cost;
     [#63](https://github.com/GeneaLogic/GeneaLogic/issues/63)'s fix copies [#111](https://github.com/GeneaLogic/GeneaLogic/issues/111)'s pattern), [#115](https://github.com/GeneaLogic/GeneaLogic/issues/115) (Trash reads), and the rest of
     the milestone's.
   - **GeneaLogicKit as a SwiftPM URL dependency, with a quiet cold build**
     ([#17](https://github.com/GeneaLogic/GeneaLogic/issues/17), [#18](https://github.com/GeneaLogic/GeneaLogic/issues/18), one slice).
   - **The build pieces that need no certificate:** versioning from the tag
     ([#64](https://github.com/GeneaLogic/GeneaLogic/issues/64)), the embedded CLI ([#65](https://github.com/GeneaLogic/GeneaLogic/issues/65)), and the updater decision ([#68](https://github.com/GeneaLogic/GeneaLogic/issues/68)): it
     ships in the first build, or that build can't update itself.
   - **The order for what is left of these** *(settled 2026-12-31)*: CI's own two issues first
     ([#81](https://github.com/GeneaLogic/GeneaLogic/issues/81), [#147](https://github.com/GeneaLogic/GeneaLogic/issues/147), slice 103), since every later PR goes through it; then the
     embedded CLI (slice 104), then the updater (slice 105). **Dependency alerts
     ([#145](https://github.com/GeneaLogic/GeneaLogic/issues/145)) come straight after it,** before the first release:
     Sparkle had nine security advisories in 2026.
4. **Then** signing, notarization and the DMG in CI ([#67](https://github.com/GeneaLogic/GeneaLogic/issues/67)). *Membership landed
   2026-12-31.* It produces `0.1`'s exit criterion (a stranger downloads the DMG, opens an
   archive, and `genea` works in Terminal), so it is the last step of distribution.
5. **The accessibility audit in CI ([#102](https://github.com/GeneaLogic/GeneaLogic/issues/102)) after that.** *Moved 2026-12-31:* it adds about 46
   minutes a PR on GitHub's macOS runners, and those are scarce enough that jobs on the merges
   of slices 98–101 were cancelled waiting for one. Until then it runs at a UI slice's hand-off.

**Application Support differs between the sandboxed app and the unsandboxed CLI.** That
is fine today, because everything they share lives in the package. Future shared
user-level state (a gazetteer, the name-variant table, a default archive) goes in an App
Group container.

### Alongside 5 and 6 — contributor docs

Not a gate for `0.1`, so milestoned `0.2`: a DocC catalog ([#21](https://github.com/GeneaLogic/GeneaLogic/issues/21)), the comment convention on
the public API ([#22](https://github.com/GeneaLogic/GeneaLogic/issues/22)), CONTRIBUTING guides for adding a record type and a phonetic keyer
([#25](https://github.com/GeneaLogic/GeneaLogic/issues/25)), and moving reconciliation out of `Archive.open` with an ordered account of opening
in ARCHITECTURE ([#26](https://github.com/GeneaLogic/GeneaLogic/issues/26)).

## Next — app development, by milestone

The work is in the [milestones](https://github.com/GeneaLogic/GeneaLogic/milestones); this section gives the order where it
matters. It absorbs the former Phase 5 (GEDCOM) and Phase 6's AI enrichment.

**`0.1`'s exit criterion:** *a stranger downloads the DMG, opens or creates an archive,
and `genea` works in Terminal.*

- **Scale before GEDCOM.** Import ([#75](https://github.com/GeneaLogic/GeneaLogic/issues/75)) is the first time persons arrive in thousands, so
  the scale slice ([#74](https://github.com/GeneaLogic/GeneaLogic/issues/74)) goes first; export ([#76](https://github.com/GeneaLogic/GeneaLogic/issues/76)) follows import. All three are `0.3`: marking
  facts as imported may widen a closed vocabulary, and GEDCOM sources land on citations ([#7](https://github.com/GeneaLogic/GeneaLogic/issues/7)).
- **`genea --json` ([#69](https://github.com/GeneaLogic/GeneaLogic/issues/69)) before `1.0`**, which makes it a stability surface. The agent skill
  ([#70](https://github.com/GeneaLogic/GeneaLogic/issues/70)) needs it and the CLI on the PATH ([#65](https://github.com/GeneaLogic/GeneaLogic/issues/65)).
- **AI suggestions ([#72](https://github.com/GeneaLogic/GeneaLogic/issues/72)) settle their format question first**, as a `0.3` decision.
- **From the UI audit, early in `0.2`:** the archive's own undo stack ([#46](https://github.com/GeneaLogic/GeneaLogic/issues/46)), then multiple
  selection in the sidebars ([#47](https://github.com/GeneaLogic/GeneaLogic/issues/47)), then drag and drop ([#16](https://github.com/GeneaLogic/GeneaLogic/issues/16)), which builds on it.

## Later

### Phase 4 — Vapor publishing target

**Goal:** publish a snapshot of an archive to the Web, read-mostly.

- Mac-side publish pipeline: **redaction first** (filter living/private records so
  they never leave the device), produce a published bundle, upload.
- Vapor server (reusing GeneaLogicKit on Linux): ingest snapshot, serve from its
  index read-only; rebuild the index if missing.
- Web surface: browse artifacts, view a person with the evidence behind each fact,
  public tree view.

**Exit criteria:** publish a redacted archive from the Mac app and browse it on the
web with no living-person data present.

### Federation and the cross-platform extractor (the rest of former Phase 6)

- **Federation**: OAI-PMH harvesting, IIIF image pulls, a candidate/staging layer for
  unconfirmed external matches; eventually an OAI-PMH provider endpoint and
  URI-resolvable person identifiers.
- **Cross-platform extractor**: a Linux-capable `MetadataExtractor` in
  `GeneaLogicExtract`, only if a non-Apple consumer ever needs to ingest raw files. No
  change to the core API.

### Other platforms

An iOS app once the Mac app is successful — a new target or its own project. Web/WASM,
Android and Windows are possible later; none is near-term. What keeps them possible is
the core contract (Foundation-only, Linux-tested) and a platform-neutral model layer
(workstream 5). Known obstacle: the engine's cross-process lock is POSIX `flock`, which
Windows does not have.

## Parked

Parked work is [labelled `parked`](https://github.com/GeneaLogic/GeneaLogic/issues?q=is%3Aopen+label%3Aparked), and each issue says what un-parks it. One deserves a
watch: [#12](https://github.com/GeneaLogic/GeneaLogic/issues/12) (a re-run and backup contract for migration steps) lands with the first real
migration step, and until then it's the one deferral that can break workstream 2's exit
criterion.

## Cross-cutting, from day one

- **CI on macOS + Linux** (`.github/workflows/ci.yml`): every push and PR to `main`
  builds and tests both packages on a macOS runner and in the `swift:6.3` Linux
  container, plus a `macos-26` job that tests the Mac app. `scripts/linux-test.sh` is the
  local equivalent.
- **Round-trip and migration tests** travel with the format forever.
- **Provenance and review status** on every write.
- **The schema spec is versioned and ships inside each archive**, kept honest by
  `SchemaSpecTests`: its two checked-in copies must stay byte-identical, and every
  persisted record field must be documented in its own spec section.
