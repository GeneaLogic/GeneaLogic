import GeneaLogicModel
import Testing

@testable import GeneaLogicApp

/// How the app words a match on a name the archive only implies (slice 99).
@Suite struct MatchBreakdownWordingTests {

    @Test func aMarriedNameSaysItCameFromAPartner() throws {
        let breakdown = MatchBreakdown(
            name: MatchDimension(kind: .knownVariant, score: 95), nameAlgo: "partner-surname",
            spouseName: MatchDimension(kind: .knownVariant, score: 95))

        let name = try #require(breakdown.displayDimensions.first)
        #expect(name.kindLabel == "Known variant")
        #expect(name.gloss == "via Partner Surname")
        #expect(
            breakdown.agreementLine
                == "Name known variant via Partner Surname · Spouse name known variant")
    }
}
