import GeneaLogicModel
import Testing

@testable import GeneaLogicApp

/// Slice 89b — the person pickers' keyboard highlight: where ↑ and ↓ land, and what
/// happens to it as typing changes the results.
@Suite struct PersonPickListTests {
    private let ann = PersonID("PER-ann")
    private let bea = PersonID("PER-bea")
    private let cy = PersonID("PER-cy")

    @Test func theFirstResultIsHighlightedAsTheResultsArrive() {
        var highlight = PickHighlight()
        highlight.follow([ann, bea, cy])
        #expect(highlight.person == ann)
    }

    @Test func nothingIsHighlightedWithNoResults() {
        var highlight = PickHighlight()
        highlight.follow([])
        #expect(highlight.person == nil)
        highlight.move(by: 1, in: [])
        #expect(highlight.person == nil)
    }

    @Test func arrowsMoveAndStopAtEitherEnd() {
        var highlight = PickHighlight()
        let results = [ann, bea, cy]
        highlight.follow(results)
        highlight.move(by: 1, in: results)
        #expect(highlight.person == bea)
        highlight.move(by: 1, in: results)
        highlight.move(by: 1, in: results)
        #expect(highlight.person == cy)
        highlight.move(by: -1, in: results)
        highlight.move(by: -1, in: results)
        highlight.move(by: -1, in: results)
        #expect(highlight.person == ann)
    }

    @Test func theHighlightStaysOnItsPersonWhileTheyAreStillOffered() {
        var highlight = PickHighlight()
        highlight.follow([ann, bea, cy])
        highlight.move(by: 2, in: [ann, bea, cy])
        // Typing narrows the results, and the person is still among them.
        highlight.follow([bea, cy])
        #expect(highlight.person == cy)
    }

    @Test func theHighlightFallsBackToTheFirstWhenItsPersonDropsOut() {
        var highlight = PickHighlight()
        highlight.follow([ann, bea, cy])
        highlight.move(by: 1, in: [ann, bea, cy])
        highlight.follow([cy, ann])
        #expect(highlight.person == cy)
    }
}
