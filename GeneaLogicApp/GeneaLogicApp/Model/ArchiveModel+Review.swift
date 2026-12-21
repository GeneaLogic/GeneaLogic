import Foundation
import GeneaLogicArchive
import GeneaLogicExtract
import GeneaLogicMatch
import GeneaLogicModel

extension ArchiveModel {
    // MARK: - Suggested facts (slices 42c/44i; hoisted for the cross-person lane, 45i)

    /// One person's Sources rows and promotable evidence — the person pane's half of the
    /// pair. Takes `recordedFacts` from the caller (which has already loaded the person and
    /// their relationships for other sections) rather than re-fetching both, but that list
    /// must be built by `SuggestedFacts.recordedFacts(of:relationships:)` so the person pane
    /// and the cross-person lane dedupe against the same thing.
    func linkedEvidence(for id: PersonID, recordedFacts: [PersonFact]) -> (
        sources: [PersonSource], suggestions: [FactSuggestion]
    ) {
        var records: [ArtifactID: Artifact?] = [:]
        return SuggestedFacts.assemble(
            links: personLinks(for: id),
            recordedFacts: recordedFacts,
            artifactTitle: { artifactID in artifacts.first { $0.uid == artifactID }?.title },
            artifactRecord: { artifactID in
                if let cached = records[artifactID] { return cached }
                let loaded = fullArtifact(artifactID)
                records[artifactID] = loaded
                return loaded
            })
    }

    /// Records a suggestion **as-recorded** in one click — the un-edited counterpart of the
    /// "Record Fact from Evidence" sheet's person-fact save (slice 44i). Builds the
    /// `PersonFact` from the suggestion's prefills (date shorthand normalized exactly as the
    /// sheet does), cites the supporting link, and appends via the undoable `updatePerson`
    /// (⌘Z removes it).
    ///
    /// **Guarded, not merely documented.** Only a directly-recordable suggestion may take
    /// this path — a couple fact belongs on the `Relationship` (§4.5), not in
    /// `Person.facts`, and a recorded age has no year until a human derives one (§2.3).
    /// While this was private next to its one caller the button's own condition was the
    /// guarantee; as model API with two callers and more to come, the invariant has to be
    /// enforced where it is stated. `assertionFailure` so a future miswiring is loud in
    /// debug rather than quietly writing a marriage onto a person.
    ///
    /// `SuggestedFacts.isAlreadyRecorded` matches what this writes, so the recorded fact
    /// deduplicates the suggestion out on the next reload, in both surfaces that show it.
    func recordSuggestedFact(_ suggestion: FactSuggestion, for id: PersonID) {
        guard suggestion.isDirectlyRecordable else {
            assertionFailure("recordSuggestedFact called for a suggestion needing the editor")
            return
        }
        let fact = FactForm.build(
            type: suggestion.suggestedType,
            date: suggestion.prefillDate ?? "",
            place: suggestion.prefillPlace ?? "",
            value: suggestion.prefillValue ?? "",
            supportedByLinks: [suggestion.link])
        updatePerson(of: id, actionName: "Record Fact from Evidence") {
            $0.facts.append(fact)
        }
    }

    // MARK: - Matching (slice 45e)

    /// Brings the worklist up to date: its rows now, and the names lane's matching in the
    /// background.
    ///
    /// Runs when the window opens (slice 84: Review's count is in the sidebar on every
    /// area), from Refresh, and from `refresh()`, so a decision, an undo, or an edit made
    /// in another section is reflected. **A recompute cannot reorder the queue**, which is
    /// what makes wiring it to every mutation safe rather than disorienting: the engine
    /// returns document order (artifact `uid`, then the record's own mention order), and a
    /// decision on one pair moves nothing else.
    ///
    /// **The matching is off the main actor** (slice 94, #63). It grows with unresolved
    /// names × people, 300 ms for 100 × 413, and every edit paid it. The facts and
    /// relationships lanes are linear, a few milliseconds, and stay here.
    ///
    /// While it runs, a name's verdicts wait (`isMatchingNames`): after an undo or an edit
    /// its row may lack the candidate that belongs on top.
    func refreshReviewWorklist(rematchingNames: Bool = true) {
        hasLoadedReviewWorklist = true
        guard let archive else {
            nameScan.cancel()
            nameAnswer = []
            reviewItems = []
            factItems = []
            relationshipItems = []
            return
        }
        // Read once for both lanes: each read decodes the whole link table.
        let links = archive.links(includeRejected: true)
        showNames(archive, links: links)
        refreshFactSuggestions(archive, links: links.filter { !$0.isRejection })
        refreshRelationshipSuggestions(archive)
        if rematchingNames { nameScan.request() }
    }

    /// Takes the matcher's answer, which may predate edits made while it ran.
    ///
    /// An `overtaken` one is added to the last rather than replacing it: a name confirmed
    /// when the scan read the archive, and unconfirmed since, would otherwise leave the
    /// list until the next answer, and take the selection off its row (94's
    /// `/code-review`). What has truly gone goes with the first answer not overtaken.
    func receiveNames(_ answer: [MentionSuggestions], overtaken: Bool) {
        nameAnswer = overtaken ? Self.adding(nameAnswer, to: answer) : answer
        guard let archive else { return }
        showNames(archive, links: nameAnswer.isEmpty ? [] : archive.links(includeRejected: true))
    }

    /// `answer`, with the mentions and candidates only `previous` has. `showNames` orders
    /// the mentions; the candidates are ranked here, as the matcher ranks them.
    private static func adding(
        _ previous: [MentionSuggestions], to answer: [MentionSuggestions]
    ) -> [MentionSuggestions] {
        var missing = Dictionary(
            previous.map { ($0.mention, $0.candidates) }, uniquingKeysWith: { first, _ in first })
        let merged = answer.map { group in
            guard let old = missing.removeValue(forKey: group.mention) else { return group }
            let known = Set(group.candidates.map(\.personID))
            let extra = old.filter { !known.contains($0.personID) }
            guard !extra.isEmpty else { return group }
            return MentionSuggestions(
                mention: group.mention,
                candidates: (group.candidates + extra).sorted {
                    ($1.match.aggregateConfidence, $0.personID.raw)
                        < ($0.match.aggregateConfidence, $1.personID.raw)
                })
        }
        return merged + previous.filter { missing[$0.mention] != nil }
    }

    /// Reads and scores the names lane, off the main actor.
    ///
    /// The read is here too, not on the main actor as the duplicates scan's is: it decodes
    /// every artifact. It holds `Archive`'s lock only while it reads, so a main-actor read
    /// waits for that at most, and never for the scoring. `@concurrent`: see
    /// `scoreDuplicates`.
    @concurrent
    private nonisolated static func matchNames(_ archive: Archive) async -> [MentionSuggestions] {
        Archive.suggestLinks(in: archive.linkSuggestionInput())
    }

    /// The names lane's scan, which `nameScan` runs.
    func scanNames() async -> [MentionSuggestions]? {
        guard let archive else { return nil }
        return await Self.matchNames(archive)
    }

    /// The names lane: the matcher's last answer, **less whatever no longer holds** (slice
    /// 94) — a mention resolved or gone from its record, a pair rejected, a person gone.
    ///
    /// Run on every `refresh()`, so a decided row leaves in the turn its write lands
    /// though the next answer is still being computed, and Review's keys need not wait for
    /// it; and on every answer, so one computed before a decision can't bring its row back.
    /// What an edit *adds* (a row ⌘Z returns, a new score) comes with the next answer, and
    /// until then the verdicts wait (`isMatchingNames`).
    private func showNames(_ archive: Archive, links: [EvidenceLink]) {
        guard !nameAnswer.isEmpty else {
            reviewItems = []
            return
        }
        // The matcher's own skip rules (`MatchCorpus.forSuggestion`).
        var resolved: Set<MentionRef> = []
        var rejections: [MentionRef: [EvidenceLink]] = [:]
        for link in links {
            let mention = MentionRef(artifact: link.artifactUid, localRef: link.personMentionRef)
            if link.reviewStatus == .humanConfirmed { resolved.insert(mention) }
            if link.isRejection { rejections[mention, default: []].append(link) }
        }
        let people = Dictionary(
            persons.map { ($0.uid, $0) }, uniquingKeysWith: { first, _ in first })
        // Cached per artifact: a record carrying five mentions is one decode, not five.
        var records: [ArtifactID: Artifact?] = [:]

        // Document order, the matcher's own: imposed here too, since an overtaken answer's
        // mentions and the last one's are drawn together.
        let rows = nameAnswer.compactMap { group -> (position: Int, item: ReviewItem)? in
            guard !resolved.contains(group.mention) else { return nil }
            let artifactID = group.mention.artifact
            let record = records[artifactID] ?? archive.artifact(withID: artifactID)
            records[artifactID] = .some(record)
            guard let record,
                let position = record.personsMentioned.firstIndex(
                    where: { $0.localRef == group.mention.localRef })
            else { return nil }

            let tombstones = rejections[group.mention] ?? []
            let rejected = Set(tombstones.map(\.personUid))
            let candidates = group.candidates.compactMap { candidate -> ReviewCandidate? in
                guard !rejected.contains(candidate.personID),
                    let person = people[candidate.personID]
                else { return nil }
                return ReviewCandidate(suggestion: candidate, person: person)
            }
            let item = ReviewItem(
                mention: group.mention,
                artifactTitle: record.title,
                recordedMention: record.personsMentioned[position],
                candidates: candidates,
                rejectedLinks: candidates.isEmpty ? tombstones : [])
            return (position, item)
        }
        reviewItems = rows.sorted {
            ($0.item.mention.artifact.raw, $0.position)
                < ($1.item.mention.artifact.raw, $1.position)
        }.map(\.item)
    }

    // MARK: - Review's commands (slice 83)

    /// Redraws `reviewRows` from the sidebar's rows, so the two orders are one
    /// (`ReviewSidebarRow.rows`). Called as each lane is assigned.
    func updateReviewRows() {
        let rows = reviewSidebarRows(showingScan: false).compactMap(\.target)
        if rows != reviewRows { reviewRows = rows }
    }

    /// The sidebar's Review rows: every lane, and the duplicates scan's place while its
    /// first run is under way if `showingScan`.
    func reviewSidebarRows(showingScan: Bool = true) -> [ReviewSidebarRow] {
        ReviewSidebarRow.rows(
            names: reviewItems, facts: factItems, relationships: relationshipItems,
            duplicates: duplicateItems,
            isScanningDuplicates: showingScan && isScanningDuplicates)
    }

    /// The selected row, if it is still on the worklist.
    var selectedReviewRow: ReviewTarget? {
        guard let id = selectedReviewID else { return nil }
        return reviewRows.first { $0.id == id }
    }

    /// Runs one Review verb, counting the write it starts as a Review decision, which the
    /// two commands wait for (`CommandContext.isDecidingReview`). A row's verdict on a
    /// suggestion or a candidate counts too (slice 83b): its row is Review's as well.
    ///
    /// `outcome` is what VoiceOver hears when the write lands (slice 89b): "Confirmed",
    /// then the row the selection moves on to. A verb that writes nothing (a suggestion
    /// that opens its editor) announces nothing.
    func decide(_ outcome: String, _ verb: () -> Void) {
        marksNextMutationAsReviewDecision = true
        pendingDecisionAnnouncement = ReviewDecisionAnnouncement(
            outcome: outcome, before: reviewRows, selected: selectedReviewID)
        verb()
        marksNextMutationAsReviewDecision = false
        pendingDecisionAnnouncement = nil
    }

    /// Tells VoiceOver a Review decision landed, and on Review where the selection goes.
    ///
    /// When the decided row was the selected one and has left, the list takes the focus
    /// whether or not a row follows it: the card or row that had it is gone either way.
    func announce(_ decision: ReviewDecisionAnnouncement) {
        guard activeTab == .review, let selected = decision.selected else {
            Announcement.post(decision.text(next: nil))
            return
        }
        let moved = ReviewTarget.selection(
            selected, before: decision.before, after: reviewRows)
        let rowLeft = moved != selected
        let next =
            rowLeft
            ? moved.flatMap { id in
                reviewSidebarRows().first { $0.id == id }?.spokenTitle
            } : nil
        Announcement.post(decision.text(next: next))
        if rowLeft { reviewFocusRequests += 1 }
    }

    /// A Review duplicate's merge, from the pane's Keep buttons or Review ▸ Merge People…:
    /// a Review decision like the keys', so it waits as they do, is announced with the
    /// person kept, and hands focus on (89b's `/code-review`).
    func mergeDuplicate(_ absorbed: PersonID, into survivor: PersonID) {
        let kept = persons.first { $0.uid == survivor }?.displayName ?? "the person kept"
        decide("Merged into \(kept)") { mergePersons(absorbed, into: survivor) }
    }

    /// ⌘↩ on `target`: the top row's yes. A suggestion that can only be applied (a couple
    /// fact, an age) opens its editor, so nothing writes unseen and no row is skipped.
    ///
    /// **One decision at a time.** The write is asynchronous and the row stays until it
    /// lands, so a quick second press would otherwise decide the same row again. The
    /// commands are off until it lands (`isDecidingReview`), and the menu beeps.
    func acceptReviewRow(_ target: ReviewTarget) {
        decide(Self.acceptOutcome(target.lane)) { accept(target) }
    }

    /// ⌘⌫ on `target`: the top row's no. See `acceptReviewRow`.
    func declineReviewRow(_ target: ReviewTarget) {
        decide(Self.declineOutcome(target.lane)) { decline(target) }
    }

    /// A candidate card's Confirm or Reject (slice 83b), on that card's candidate rather
    /// than the top one. Counted as a Review decision, so the keys wait for it.
    func decideCandidate(_ target: CandidateTarget, confirming: Bool) {
        guard let item = reviewItems.first(where: { $0.id == target.row.id }),
            let candidate = item.candidates.first(where: { $0.suggestion.personID == target.person }
            )
        else { return }
        decide(confirming ? "Confirmed" : "Rejected") {
            if confirming {
                confirmSuggestion(candidate.suggestion)
            } else {
                rejectSuggestion(candidate.suggestion)
            }
        }
    }

    /// What ⌘↩ did, by lane, for VoiceOver (slice 89b): the verbs' own words.
    nonisolated static func acceptOutcome(_ lane: ReviewLane) -> String {
        switch lane {
        case .name: "Confirmed"
        case .facts, .relationship: "Recorded"
        case .duplicate: "Merged"
        }
    }

    /// What ⌘⌫ did, by lane. See `acceptOutcome`.
    nonisolated static func declineOutcome(_ lane: ReviewLane) -> String {
        switch lane {
        case .name: "Rejected"
        case .relationship: "Dismissed"
        case .duplicate: "Marked not a duplicate"
        case .facts: "Declined"
        }
    }

    /// On a name row, decides the candidate `target` was drawn with, whose name its menu
    /// item shows, and nothing if they are no longer offered: an answer landing while the
    /// menu is open can put someone else on top.
    private func accept(_ target: ReviewTarget) {
        switch target.lane {
        case .name:
            guard let item = reviewItems.first(where: { $0.id == target.id }),
                let top = item.candidates.first(where: {
                    $0.suggestion.personID == target.topPerson
                })
            else { return }
            confirmSuggestion(top.suggestion)
        case .facts:
            guard let item = factItems.first(where: { $0.id == target.id }),
                let top = item.suggestions.first
            else { return }
            if top.isDirectlyRecordable {
                recordSuggestedFact(top, for: item.person.uid)
            } else {
                pendingCommand = PendingCommand(
                    command: .acceptSuggestion, subject: .review(target))
            }
        case .relationship:
            guard let item = relationshipItems.first(where: { $0.id == target.id }) else {
                return
            }
            confirmSuggestedRelationship(item)
        case .duplicate:
            break
        }
    }

    private func decline(_ target: ReviewTarget) {
        switch target.lane {
        case .name:
            guard let item = reviewItems.first(where: { $0.id == target.id }),
                let top = item.candidates.first(where: {
                    $0.suggestion.personID == target.topPerson
                })
            else { return }
            rejectSuggestion(top.suggestion)
        case .relationship:
            guard let item = relationshipItems.first(where: { $0.id == target.id }) else {
                return
            }
            dismissSuggestedRelationship(item)
        case .duplicate:
            guard let item = duplicateItems.first(where: { $0.id == target.id }) else { return }
            dismissDuplicate(item)
        case .facts:
            break
        }
    }

    /// The Review section's **second lane**: every person with promotable evidence still
    /// un-promoted, ordered as the People sidebar orders them (slice 45i).
    ///
    /// Same governing rule as the links lane — recomputed, never stored. A suggestion is
    /// a reading of the current records, so the moment one is recorded (or the fact is
    /// undone) the answer changes, and there is nothing on disk to go stale.
    ///
    /// **One decode pass, not one per person.** `links(for:)` decodes the whole link table
    /// per call, so asking it person by person would be O(persons × all-links) main-actor
    /// decodes on every mutation; the archive-wide `links()` added by this slice answers it
    /// once, and `relationships()` likewise. The artifact-record cache spans the whole
    /// sweep rather than one person, since a census cited by six people is one decode.
    ///
    /// What a suggestion *is*, and when it counts as already recorded, is decided entirely
    /// by `SuggestedFacts` — the same code the person pane calls — because a lane that
    /// disagreed with the person pane about the same person would be a silent
    /// contradiction with no way for the user to tell which surface was right.
    ///
    /// `links` is every link but the rejections, read by the caller for the names lane too.
    private func refreshFactSuggestions(_ archive: Archive, links: [EvidenceLink]) {
        let linksByPerson = Dictionary(grouping: links, by: \.personUid)
        // Both endpoints, so a couple fact is seen from either partner — the same set
        // `relationships(of:)` would return, without a query per person.
        var relationshipsByPerson: [PersonID: [Relationship]] = [:]
        for relationship in archive.relationships() {
            relationshipsByPerson[relationship.person1Uid, default: []].append(relationship)
            if relationship.person2Uid != relationship.person1Uid {
                relationshipsByPerson[relationship.person2Uid, default: []].append(relationship)
            }
        }

        var records: [ArtifactID: Artifact?] = [:]
        func record(_ id: ArtifactID) -> Artifact? {
            if let cached = records[id] { return cached }
            let loaded = archive.artifact(withID: id)
            records[id] = loaded
            return loaded
        }

        factItems = persons.compactMap { summary in
            guard let links = linksByPerson[summary.uid], !links.isEmpty else { return nil }
            let recorded = SuggestedFacts.recordedFacts(
                of: archive.person(withID: summary.uid),
                relationships: relationshipsByPerson[summary.uid] ?? [])
            let (_, suggestions) = SuggestedFacts.assemble(
                links: links,
                recordedFacts: recorded,
                artifactTitle: { id in artifacts.first { $0.uid == id }?.title },
                artifactRecord: record)
            guard !suggestions.isEmpty else { return nil }
            return FactReviewItem(person: summary, suggestions: suggestions)
        }
    }

    // MARK: - Suggested relationships (slice 45l)

    /// Assembles the lane from the engine's derivation.
    ///
    /// The engine owns *what is suggested and what has already been settled*; this owns only
    /// the names and titles, which are resolved here rather than carried across the boundary
    /// because they go stale the moment either record is renamed (the same reason
    /// `SuggestedLink` has no display fields).
    private func refreshRelationshipSuggestions(_ archive: Archive) {
        relationshipItems = assemble(archive.suggestedRelationships())
    }

    /// The same lane, narrowed to the record the user is standing on — the artifact
    /// inspector's half of 45l (fork (a)).
    ///
    /// It goes through the engine's *filter* over the whole-archive derivation rather than a
    /// per-record scan, so this surface and the lane can never disagree about whether an
    /// edge is still owed. Read on demand by `ArtifactDetailView` (with the record and its
    /// links) rather than held here: it is a property of one artifact, not of the window.
    func suggestedRelationships(forArtifact id: ArtifactID) -> [RelationshipReviewItem] {
        guard let archive else { return [] }
        return assemble(archive.suggestedRelationships(forArtifact: id))
    }

    /// The same lane narrowed to one person — the person pane's Suggested Relationships
    /// section, beside its Relationships one.
    ///
    /// Read on demand like the artifact direction, for the same reason: it is a property of
    /// one person rather than of the window, and the pane already reloads on
    /// `mutationVersion`.
    func suggestedRelationships(for id: PersonID) -> [RelationshipReviewItem] {
        guard let archive else { return [] }
        return assemble(archive.suggestedRelationships(for: id))
    }

    private func assemble(_ suggestions: [SuggestedRelationship]) -> [RelationshipReviewItem] {
        let titles = Dictionary(
            artifacts.map { ($0.uid, $0.title) }, uniquingKeysWith: { first, _ in first })
        return suggestions.map { suggestion in
            RelationshipReviewItem(
                suggestion: suggestion,
                first: persons.first { $0.uid == suggestion.person1 },
                second: persons.first { $0.uid == suggestion.person2 },
                // A record deleted between the sweep and now is a normal state (§2.3), and
                // an untitled row is better than a dropped citation.
                sourceTitles: suggestion.evidence.map {
                    titles[$0.artifact] ?? "Unknown document"
                })
        }
    }

    /// Promotes a suggested relationship into `conclusions/`.
    ///
    /// The record it writes is `human-verified` over `createdBy: .machine` (45c's rule,
    /// 45l's fork (d)) and cites every link behind it — all of that is the engine's, so this
    /// only has to make it undoable and refresh the lane the row leaves.
    func confirmSuggestedRelationship(_ item: RelationshipReviewItem) {
        mutate(unopened: "Open an archive before recording a relationship.") { archive in
            // **Only register an undo for a record this click created.** `confirm` is
            // idempotent and returns the existing relationship when the archive already
            // asserts the claim — from another window, or the CLI — and undoing *that*
            // would delete a conclusion this action never made. Checked before writing
            // rather than inferred after, since the returned record looks identical
            // either way. The same trap 45m's review found on the dismissal side.
            //
            // The check runs here, inside the work closure, so it is on the same side of
            // the actor hop as the write it guards (52) — reading it on the main actor
            // first would leave a window in which another process asserts the claim.
            let alreadyAsserted = archive.asserts(
                item.suggestion.type,
                between: item.suggestion.person1, and: item.suggestion.person2)
            return (try archive.confirm(item.suggestion), alreadyAsserted)
        } commit: { [self] relationship, alreadyAsserted in
            if !alreadyAsserted {
                registerRelationshipRedelete(of: relationship.uid, actionName: "Add Relationship")
            }
            // A full refresh, not a local row removal: promoting an edge changes what the
            // *matcher* sees too (a person's parents and partners feed the relational
            // dimensions), so the names lane's scores are no longer what they were.
            bumpAndRefresh()
        }
    }

    /// Records that the archive's records do **not** support this relationship, and drops it
    /// from the lane (45m's dismissal, under the matching subject).
    ///
    /// Same shape as `dismissDuplicate`, deliberately: one mechanism, two lanes. No
    /// breakdown is stored, because this suggestion was read off a record rather than
    /// scored, and inventing a number for it would be a lie.
    func dismissSuggestedRelationship(_ item: RelationshipReviewItem) {
        mutate(unopened: "Open an archive before dismissing a suggestion.") { archive in
            // Only register an undo for a record *this* click created — see
            // `dismissDuplicate` for why an idempotent write must not be undone blind.
            let alreadyDeclined = archive.isDismissed(
                item.suggestion.dismissalSubject,
                between: item.suggestion.person1, and: item.suggestion.person2)
            return (try archive.dismiss(item.suggestion), alreadyDeclined)
        } commit: { [self] dismissal, alreadyDeclined in
            if !alreadyDeclined {
                registerDismissalRemoval(dismissal, actionName: "Not This Relationship")
            }
            relationshipItems.removeAll { $0.id == item.id }
            bump()
        }
    }

    /// Re-derives whichever lane a dismissal belongs to, after one is written back or
    /// removed by undo.
    ///
    /// Two lanes now share the dismissal record, and they are refreshed by different means:
    /// the duplicates sweep is quadratic and has its own off-actor path, while the
    /// relationships lane rides the ordinary worklist refresh. Routing on the subject keeps
    /// undo from re-running the expensive one to restore a row in the cheap one.
    private func refreshLane(for subject: DismissalSubject) {
        switch subject {
        case .samePerson:
            showDuplicates()
            refreshDuplicateCandidates()
        default: if hasLoadedReviewWorklist { refreshReviewWorklist() }
        }
    }

    // MARK: - The duplicates lane (slice 45m)

    /// Re-scans the duplicates lane **off the main actor**, sharing a scan already asked
    /// for (`CoalescedScan`).
    ///
    /// Every other Review sweep is linear, or bounded by the names left to resolve. This
    /// one is `n(n−1)/2` scored pairs (45j's review raised it), so it does **not** run on
    /// every `refresh()`: an ordinary edit doesn't change its answer. It runs when the
    /// window opens, on entering Review, from Refresh, and from `refresh()` only when the
    /// people changed. A decision on one of its own rows drops the row without a scan.
    func refreshDuplicateCandidates() {
        guard archive != nil else {
            duplicateScan.cancel()
            duplicateAnswer = []
            duplicateItems = []
            return
        }
        duplicateScan.request()
    }

    /// Re-scans **only if the lane has been shown**, for a change that invalidates it
    /// structurally — a person ceasing to exist, which every merge and every delete does.
    ///
    /// A full re-scan rather than only dropping the rows that name them (`showDuplicates`),
    /// because a merge genuinely changes the answer for *other* pairs too: the survivor
    /// absorbed the other record's names and facts, so it now scores differently against
    /// everyone.
    func refreshDuplicateCandidatesIfShown() {
        guard hasScannedDuplicates || isScanningDuplicates else { return }
        refreshDuplicateCandidates()
    }

    /// Takes the sweep's answer, which may predate edits made while it ran. An `overtaken`
    /// one keeps the pairs only the last answer has, as `receiveNames` does.
    func receiveDuplicates(_ answer: [DuplicateCandidate], overtaken: Bool) {
        if overtaken {
            let known = Set(answer.map { [$0.person1, $0.person2] })
            let extra = duplicateAnswer.filter { !known.contains([$0.person1, $0.person2]) }
            // The sweep's own ranking.
            duplicateAnswer = (answer + extra).sorted {
                ($1.match.aggregateConfidence, $0.person1.raw, $0.person2.raw)
                    < ($0.match.aggregateConfidence, $1.person1.raw, $1.person2.raw)
            }
        } else {
            duplicateAnswer = answer
        }
        showDuplicates()
    }

    /// The duplicates lane: the sweep's last answer, **less whatever no longer holds**
    /// (slice 94) — a person gone, a pair dismissed. Run on every `refresh()` and every
    /// answer, as `showNames` is.
    ///
    /// A row naming a person who has gone is not merely out of date: it **offers an
    /// operation that cannot succeed**. The first hand-test of this lane found it, merging
    /// from the same row twice.
    func showDuplicates() {
        guard let archive, !duplicateAnswer.isEmpty else {
            duplicateItems = []
            return
        }
        let people = Dictionary(
            persons.map { ($0.uid, $0) }, uniquingKeysWith: { first, _ in first })
        // Both sides hold the pair in canonical order: the record by `Dismissal`'s rule,
        // the candidate by the sweep's.
        let dismissed = Set(
            archive.dismissals().filter { $0.subject == .samePerson }
                .map { [$0.person1Uid, $0.person2Uid] })
        duplicateItems = duplicateAnswer.compactMap { candidate in
            guard let first = people[candidate.person1], let second = people[candidate.person2],
                !dismissed.contains([candidate.person1, candidate.person2])
            else { return nil }
            return DuplicateReviewItem(candidate: candidate, first: first, second: second)
        }
    }

    /// The duplicates lane's scan, which `duplicateScan` runs.
    ///
    /// **The read is here, on the main actor, and it is linear** — one pass over the
    /// conclusions to build the snapshot, about 3 ms for 400 people. Only the quadratic
    /// scoring goes off-actor, and it takes no lock, so an archive read from anywhere else
    /// does not queue behind it (45m's `/code-review`).
    func scanDuplicates() async -> [DuplicateCandidate]? {
        guard let archive else { return nil }
        return await Self.scoreDuplicates(archive.duplicateScanInput())
    }

    /// The quadratic half, off the main actor.
    ///
    /// `@concurrent` rather than `Task.detached`: a detached task is unstructured and
    /// outlives the cancellation of whatever started it, so rapid Refresh clicks would
    /// pile up sweeps nobody is waiting for. This one is part of the task that awaits it.
    ///
    /// **`@concurrent`, not just `nonisolated`.** The app builds with Approachable
    /// Concurrency, under which a `nonisolated async` function runs on its caller's actor:
    /// here, the main one. Until slice 84 that is how this was written, and it ran on the
    /// main thread; 84 scanned at open and on entering Review, and the window stalled for
    /// a second or two on a 400-person archive. `OffMainActorTests` pins the rule.
    @concurrent
    private nonisolated static func scoreDuplicates(
        _ input: DuplicateScanInput
    ) async -> [DuplicateCandidate] {
        Archive.duplicateCandidates(in: input)
    }

    /// Records that a pair is **not** a duplicate, and drops it from the lane.
    ///
    /// The record is what makes the answer stick past this launch (§6.6): without it the
    /// next scan re-derives the same score and re-offers the same pair, in the one section
    /// whose meaning depends on being able to reach empty.
    ///
    /// **Undoable by deleting it** — there is no fourth verb (45c). ⌘Z removes the
    /// dismissal, ⌘⇧Z writes it again, and the row comes back with the row's own local
    /// removal reversed alongside.
    func dismissDuplicate(_ item: DuplicateReviewItem) {
        mutate(unopened: "Open an archive before dismissing a suggestion.") { archive in
            // **Only register an undo for a record this click created.** `dismiss` is
            // idempotent and returns the existing record when the pair was already
            // declined — from the CLI, or another window on the same archive — and undoing
            // *that* would delete a judgement this action never made, which is the one
            // thing an undo must never do. Checked before writing rather than inferred
            // after, since the returned record looks identical either way.
            let alreadyDeclined = archive.isDismissed(
                .samePerson, between: item.candidate.person1, and: item.candidate.person2)
            return (try archive.dismiss(item.candidate), alreadyDeclined)
        } commit: { [self] dismissal, alreadyDeclined in
            if !alreadyDeclined {
                registerDismissalRemoval(dismissal, actionName: "Not a Duplicate")
            }
            // Dropped without re-scanning: the sweep is quadratic, and its answer for every
            // *other* pair is unchanged by this decision.
            showDuplicates()
            bump()
        }
    }

    /// Undo for a dismissal: remove the record, which returns the pair to the queue.
    private func registerDismissalRemoval(_ dismissal: Dismissal, actionName: String) {
        registerUndoStep(actionName: actionName) { model in
            // Counterpart first — see *Undo across the actor hop* in `ArchiveModel.swift`.
            model.registerDismissalRestore(dismissal, actionName: actionName)
            model.mutate(unopened: "Open an archive before undoing.") { archive in
                try archive.removeDismissal(dismissal.uid)
            } commit: { _ in
                model.refreshLane(for: dismissal.subject)
                model.bump()
            } failure: { error in
                // Already gone (another window, or `genea person undismiss`) — the state
                // the undo was reaching for, so there is nothing to report.
                guard case ArchiveError.dismissalNotFound = error else { return false }
                model.refreshLane(for: dismissal.subject)
                return true
            }
        }
    }

    func registerDismissalRestore(_ dismissal: Dismissal, actionName: String) {
        registerUndoStep(actionName: actionName) { model in
            // Counterpart first — see *Undo across the actor hop* in `ArchiveModel.swift`.
            model.registerDismissalRemoval(dismissal, actionName: actionName)
            model.mutate(unopened: "Open an archive before undoing.") { archive in
                try archive.restoreDismissal(dismissal)
            } commit: { _ in
                // Redo drops the row it declined, without re-deriving either lane: the
                // record is back, so the sweep would return the same list minus this row.
                model.showDuplicates()
                model.relationshipItems.removeAll {
                    $0.suggestion.dismissalSubject == dismissal.subject
                        && $0.suggestion.person1 == dismissal.person1Uid
                        && $0.suggestion.person2 == dismissal.person2Uid
                }
                model.bump()
            }
        }
    }

    /// Un-rejects a pair: deletes the tombstone, so the candidate returns to the queue.
    ///
    /// **There is no fourth verb** — a rejection *is* an `EvidenceLink`, so removing it is
    /// precisely un-rejecting it (45c), which is why this delegates to `unlinkMention` with
    /// its own undo label rather than adding an engine call. 45e specced this as CLI-only
    /// (`genea match unreject`) on the grounds that ⌘Z covers the immediate mistake; it
    /// doesn't cover the one made in an earlier session, and the queue is exactly where that
    /// is discovered — the row says a candidate was rejected and then offered no way back.
    func restoreRejectedPair(_ link: EvidenceLink) {
        unlinkMention(link.uid, actionName: "Restore Rejected Candidate")
    }

    /// Mints a person from an unresolved mention's recorded name and links it — the
    /// **somebody new** outcome, and the reason the worklist reports mentions nothing
    /// matched at all.
    ///
    /// Nothing new happens here: `createPersonAndLink` is slice 42's path, already one
    /// undoable step. What 45e adds is what the *caller* must show first — see
    /// `closestCandidates(to:)` — because an empty candidate list is not evidence that a
    /// person is new.
    func createPersonForReviewItem(_ item: ReviewItem) {
        createPersonAndLink(from: item.recordedMention, in: item.mention.artifact)
    }
}
