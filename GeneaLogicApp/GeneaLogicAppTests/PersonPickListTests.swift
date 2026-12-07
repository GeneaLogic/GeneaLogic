import GeneaLogicModel
import Testing

@testable import GeneaLogicApp

/// Slice 89b — the person pickers' keyboard highlight: where ↑ and ↓ land, and what
/// happens to it as typing changes the results.
@Suite struct PersonPickListTests {
    private let ann = PersonID("PER-ann")
    private let bea = PersonID("PER-bea")
    private let cy = PersonID("PER-cy")

    @Test func nothingIsHighlightedBeforeASearchOrAnArrow() {
        // Return then picks no one (`/code-review`): a habitual Return in Resolve…
        // would otherwise link whoever sorts first.
        var highlight = PickHighlight()
        highlight.follow([ann, bea, cy], searching: false)
        #expect(highlight.person == nil)
    }

    @Test func theFirstMatchIsHighlightedAsYouSearch() {
        var highlight = PickHighlight()
        highlight.follow([ann, bea, cy], searching: false)
        highlight.follow([bea, cy], searching: true)
        #expect(highlight.person == bea)
    }

    @Test func anArrowHighlightsTheFirstWithoutASearch() {
        var highlight = PickHighlight()
        highlight.follow([ann, bea, cy], searching: false)
        highlight.move(by: 1, in: [ann, bea, cy])
        #expect(highlight.person == ann)
        highlight.move(by: 1, in: [ann, bea, cy])
        #expect(highlight.person == bea)
    }

    @Test func nothingIsHighlightedWithNoResults() {
        var highlight = PickHighlight()
        highlight.follow([], searching: true)
        #expect(highlight.person == nil)
        highlight.move(by: 1, in: [])
        #expect(highlight.person == nil)
    }

    @Test func arrowsMoveAndStopAtEitherEnd() {
        var highlight = PickHighlight()
        let results = [ann, bea, cy]
        highlight.follow(results, searching: true)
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
        highlight.follow([ann, bea, cy], searching: true)
        highlight.move(by: 2, in: [ann, bea, cy])
        // Typing narrows the results, and the person is still among them.
        highlight.follow([bea, cy], searching: true)
        #expect(highlight.person == cy)
    }

    @Test func theHighlightFallsBackToTheFirstWhenItsPersonDropsOut() {
        var highlight = PickHighlight()
        highlight.follow([ann, bea, cy], searching: true)
        highlight.move(by: 1, in: [ann, bea, cy])
        highlight.follow([cy, ann], searching: true)
        #expect(highlight.person == cy)
    }

    @Test func clearingTheSearchAfterAnArrowKeepsAHighlight() {
        var highlight = PickHighlight()
        highlight.move(by: 1, in: [ann, bea])
        highlight.follow([cy], searching: false)
        #expect(highlight.person == cy)
    }
}
