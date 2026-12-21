import Foundation
import GeneaLogicArchive
import GeneaLogicModel
import Testing

@testable import GeneaLogicApp

/// Slice 94 — Review's background answers, shown through the archive as it is now. Each
/// stale answer is taken before a change and handed back after it, as a scan the change
/// overtook would.
@MainActor
@Suite struct ReviewFreshnessTests {
    /// One unresolved name and two look-alikes for it, who are also a duplicate pair.
    private func makeReview() async throws -> (
        model: ArchiveModel, root: URL, archive: Archive, row: ReviewItem
    ) {
        let (model, root) = try AppTestSupport.makeModel()
        await model.act { model.createPerson(given: "Ann", surname: "Roe") }
        await model.act { model.createPerson(given: "Ann", surname: "Roe") }
        let archive = try #require(model.archive)
        _ = try archive.addArtifact(
            ArtifactDraft(
                title: "Census", mediaType: .image,
                personsMentioned: [
                    PersonMention(
                        localRef: "p1", nameAsRecorded: "Ann Roe", role: .subject,
                        informationQuality: .primary)
                ]))
        model.activeTab = .review
        await model.reviewWorklistRefreshed()
        model.refreshDuplicateCandidates()
        await model.duplicateScanSettled()
        return (model, root, archive, try #require(model.reviewItems.first))
    }

    /// The row leaves in the turn the write lands, before any new answer, so Review's keys
    /// and the selection don't wait for one. No `await` between the write and the check.
    @Test func aDecidedNameLeavesBeforeTheNextAnswer() async throws {
        let (model, root, archive, row) = try await makeReview()
        defer { AppTestSupport.remove(root) }
        let top = try #require(row.candidates.first)

        try archive.reject(top.suggestion)
        model.refreshReviewWorklist()
        #expect(model.nameScan.isRunning)
        #expect(model.reviewItems.first?.candidates.map(\.id) == [row.candidates[1].id])

        try archive.confirm(row.candidates[1].suggestion)
        model.refreshReviewWorklist()
        #expect(model.reviewItems.isEmpty)
        #expect(!model.reviewRows.contains { $0.id == row.id })
    }

    @Test func aConfirmedNameStaysGoneWhenAnOlderAnswerLands() async throws {
        let (model, root, archive, row) = try await makeReview()
        defer { AppTestSupport.remove(root) }
        let stale = archive.suggestLinks()

        await model.act { model.perform(.acceptSuggestion, on: .review(row.target)) }
        model.receiveNames(stale, overtaken: true)

        #expect(model.reviewItems.isEmpty)
    }

    /// With every candidate rejected the row stays, saying so, and offers none of them.
    @Test func rejectedCandidatesStayGoneWhenAnOlderAnswerLands() async throws {
        let (model, root, archive, row) = try await makeReview()
        defer { AppTestSupport.remove(root) }
        let stale = archive.suggestLinks()

        for _ in row.candidates {
            let target = try #require(model.reviewItems.first).target
            await model.act { model.perform(.declineSuggestion, on: .review(target)) }
        }
        model.receiveNames(stale, overtaken: true)

        let after = try #require(model.reviewItems.first)
        #expect(after.candidates.isEmpty)
        #expect(after.rejectedCount == 2)
    }

    @Test func aDeletedPersonIsNoCandidateWhenOlderAnswersLand() async throws {
        let (model, root, archive, row) = try await makeReview()
        defer { AppTestSupport.remove(root) }
        let staleNames = archive.suggestLinks()
        let staleDuplicates = archive.duplicateCandidates()
        #expect(staleDuplicates.count == 1)
        let gone = try #require(row.candidates.first).suggestion.personID

        await model.act { model.deletePerson(gone) }
        model.receiveNames(staleNames, overtaken: true)
        model.receiveDuplicates(staleDuplicates, overtaken: true)

        #expect(
            model.reviewItems.first?.candidates.map(\.suggestion.personID).contains(gone) == false)
        #expect(model.duplicateItems.isEmpty)
    }

    // MARK: - An undo, while the answer that will show it is on its way

    /// A verdict only takes candidates away, so it asks for no match, and the next press
    /// goes straight on.
    @Test func aVerdictStartsNoMatch() async throws {
        let (model, root, _, row) = try await makeReview()
        defer { AppTestSupport.remove(root) }
        let before = model.nameScan.started

        await model.act { model.perform(.declineSuggestion, on: .review(row.target)) }

        #expect(model.nameScan.started == before)
        let next = try #require(model.reviewItems.first).target
        #expect(next.topPerson == row.candidates[1].suggestion.personID)
        #expect(model.canOffer(.acceptSuggestion, on: .review(next)))
    }

    /// ⌘⌫ by mistake, ⌘Z, ⌘↩: the keys wait from the undo until its candidate is back on
    /// top, so ⌘↩ can't confirm the one below.
    @Test func afterAnUndoTheKeysWaitForTheRestoredCandidate() async throws {
        let (model, root, archive, row) = try await makeReview()
        defer { AppTestSupport.remove(root) }
        let top = try #require(row.candidates.first).suggestion.personID
        await model.act { model.perform(.declineSuggestion, on: .review(row.target)) }
        // An answer without the rejected candidate.
        await model.reviewWorklistRefreshed()
        let below = try #require(model.reviewItems.first).target
        #expect(below.topPerson != top)

        // While the undo is being written, and while the names are matched after it.
        model.undoManager?.undo()
        #expect(!model.canOffer(.acceptSuggestion, on: .review(below)))
        await model.settle()
        model.refreshReviewWorklist()
        #expect(!model.canOffer(.acceptSuggestion, on: .review(below)))
        #expect(!model.canOffer(.declineSuggestion, on: .review(below)))
        await model.settle()

        let restored = try #require(model.reviewItems.first).target
        #expect(restored.topPerson == top)
        await model.act { model.perform(.acceptSuggestion, on: .review(restored)) }
        #expect(archive.links().map(\.personUid) == [top])
    }

    /// An answer read while the name was confirmed lands after the undo: its row stays, so
    /// the selection does, until an answer that has seen the undo says otherwise.
    @Test func anOvertakenAnswerDoesNotTakeBackAnUndoneRow() async throws {
        let (model, root, archive, row) = try await makeReview()
        defer { AppTestSupport.remove(root) }
        await model.act { model.perform(.acceptSuggestion, on: .review(row.target)) }
        let overtaken = archive.suggestLinks()
        #expect(overtaken.isEmpty)
        await model.undoAndSettle()
        #expect(model.reviewItems.map(\.id) == [row.id])

        model.receiveNames(overtaken, overtaken: true)
        #expect(model.reviewItems.map(\.id) == [row.id])
        #expect(model.reviewItems.first?.candidates.map(\.id) == row.candidates.map(\.id))

        model.receiveNames([], overtaken: false)
        #expect(model.reviewItems.isEmpty)
    }

    /// The same for one candidate of a row that stays, which returns in its place.
    @Test func anOvertakenAnswerKeepsARestoredCandidateInItsPlace() async throws {
        let (model, root, archive, row) = try await makeReview()
        defer { AppTestSupport.remove(root) }
        await model.act { model.perform(.declineSuggestion, on: .review(row.target)) }
        let overtaken = archive.suggestLinks()
        #expect(overtaken.first?.candidates.count == 1)
        await model.undoAndSettle()

        model.receiveNames(overtaken, overtaken: true)
        #expect(model.reviewItems.first?.candidates.map(\.id) == row.candidates.map(\.id))
    }

    @Test func anOvertakenSweepDoesNotTakeBackAnUndismissedPair() async throws {
        let (model, root, archive, _) = try await makeReview()
        defer { AppTestSupport.remove(root) }
        let pair = try #require(model.duplicateItems.first)
        await model.act { model.perform(.declineSuggestion, on: .review(pair.target)) }
        let overtaken = archive.duplicateCandidates()
        #expect(overtaken.isEmpty)
        await model.undoAndSettle()
        await model.duplicateScanSettled()

        model.receiveDuplicates(overtaken, overtaken: true)
        #expect(model.duplicateItems.map(\.id) == [pair.id])
        model.receiveDuplicates([], overtaken: false)
        #expect(model.duplicateItems.isEmpty)
    }

    /// A context menu that says "Confirm Ann Roe" confirms Ann Roe, or nobody: the order
    /// can change while it is open.
    @Test func aMenuItemDecidesOnlyThePersonItNames() async throws {
        let (model, root, archive, row) = try await makeReview()
        defer { AppTestSupport.remove(root) }
        let top = try #require(row.candidates.first).suggestion
        let second = try #require(row.candidates.last).suggestion

        // Someone else on top, with the named person still offered.
        model.receiveNames(
            [MentionSuggestions(mention: row.mention, candidates: [second, top])], overtaken: false)
        await model.act { model.perform(.declineSuggestion, on: .review(row.target)) }
        #expect(archive.links(includeRejected: true).map(\.personUid) == [top.personID])

        // The named person no longer offered.
        await model.act { model.perform(.acceptSuggestion, on: .review(row.target)) }
        #expect(archive.links().isEmpty)
    }

    /// The scan's snapshot predates the dismissal, and used to bring the pair back.
    @Test func aDismissedPairStaysGoneWhenAnOlderAnswerLands() async throws {
        let (model, root, archive, _) = try await makeReview()
        defer { AppTestSupport.remove(root) }
        let stale = archive.duplicateCandidates()
        let pair = try #require(model.duplicateItems.first)

        await model.act { model.perform(.declineSuggestion, on: .review(pair.target)) }
        model.receiveDuplicates(stale, overtaken: true)
        #expect(model.duplicateItems.isEmpty)

        await model.undoAndSettle()
        await model.duplicateScanSettled()
        #expect(model.duplicateItems.map(\.id) == [pair.id])

        await model.redoAndSettle()
        #expect(model.duplicateItems.isEmpty)
    }

    /// Each write that adds, removes or merges a person sweeps once, not twice (#111).
    @Test func aPersonWriteScansTheDuplicatesOnce() async throws {
        let (model, root, _, _) = try await makeReview()
        defer { AppTestSupport.remove(root) }
        let ids = model.persons.map(\.uid)

        func scans(_ body: () async -> Void) async -> Int {
            let before = model.duplicateScan.started
            await body()
            await model.duplicateScanSettled()
            return model.duplicateScan.started - before
        }

        #expect(
            await scans { await model.act { model.createPerson(given: "Sam", surname: "Roe") } }
                == 1)
        #expect(await scans { await model.act { model.mergePersons(ids[1], into: ids[0]) } } == 1)
        #expect(await scans { await model.undoAndSettle() } == 1)
        #expect(await scans { await model.redoAndSettle() } == 1)
        #expect(await scans { await model.act { model.deletePerson(ids[0]) } } == 1)
        #expect(await scans { await model.undoAndSettle() } == 1)
    }
}
