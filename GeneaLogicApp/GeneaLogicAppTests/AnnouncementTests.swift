import Testing

@testable import GeneaLogicApp

/// Slice 89b — what VoiceOver is told when a Review decision lands away from where it is.
@Suite struct AnnouncementTests {
    private func decision(_ outcome: String) -> ReviewDecisionAnnouncement {
        ReviewDecisionAnnouncement(outcome: outcome, before: [], selected: nil)
    }

    @Test func aDecisionThatMovesTheSelectionSaysWhereTo() {
        #expect(
            decision("Confirmed").text(next: "Marcus Honner")
                == "Confirmed. Next: Marcus Honner.")
    }

    @Test func aDecisionThatLeavesTheSelectionSaysOnlyWhatItDid() {
        #expect(decision("Recorded").text(next: nil) == "Recorded.")
    }

    @Test func eachLaneSaysItsOwnVerbs() {
        #expect(ArchiveModel.acceptOutcome(.name(hasCandidates: true)) == "Confirmed")
        #expect(ArchiveModel.declineOutcome(.name(hasCandidates: true)) == "Rejected")
        #expect(ArchiveModel.acceptOutcome(.facts) == "Recorded")
        #expect(ArchiveModel.acceptOutcome(.relationship) == "Recorded")
        #expect(ArchiveModel.declineOutcome(.relationship) == "Dismissed")
        #expect(ArchiveModel.declineOutcome(.duplicate) == "Marked not a duplicate")
    }
}
