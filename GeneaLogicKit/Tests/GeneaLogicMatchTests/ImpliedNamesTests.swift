import GeneaLogicModel
import Testing

@testable import GeneaLogicMatch

/// The names a couple implies, and how a match on one scores (slice 99).
@Suite struct ImpliedNamesTests {

    // MARK: - Fixtures

    private func name(
        _ given: String?, _ surname: String?, type: NameType = .birth, full: String? = nil,
        script: String? = nil
    ) -> PersonName {
        PersonName.deriving(
            type: type, given: given, surname: surname, full: full, script: script)
    }

    private func implied(_ person: [PersonName], _ partner: [PersonName]) -> [String] {
        ImpliedNames.names(of: person, partner: partner).compactMap(\.resolvedText)
    }

    private func mention(
        _ name: String, role: PersonRole = .subject, born: String? = nil,
        coMentions: [CoMention] = []
    ) -> MentionMatchView {
        MentionMatchView(
            artifactID: "ART-018f3c9a-7b2e-7c41-9e3a-000000000001", localRef: "p1",
            nameAsRecorded: name, role: role, informationQuality: .primary,
            facts: born.map { [RecordedFact(type: .birth, date: $0)] } ?? [],
            coMentions: coMentions, sourceTier: .vital, sourceDerivation: .original)
    }

    private func view(
        _ names: [PersonName], partner: [PersonName] = [], born: String? = nil
    ) -> PersonMatchView {
        PersonMatchView(
            personID: "PER-018f3c9a-7b2e-7c41-9e3a-000000000002", names: names,
            facts: born.map { [PersonFact(type: .birth, date: $0)] } ?? [],
            partnerNames: partner,
            impliedNames: ImpliedNames.names(of: names, partner: partner),
            impliedPartnerNames: ImpliedNames.names(of: partner, partner: names))
    }

    private var gussie: [PersonName] { [name("Gussie", "Haskel")] }
    private var solomon: [PersonName] { [name("Solomon", "Feldberg")] }

    // MARK: - Which names are implied

    @Test func eitherPartnerMayTakeTheOthersSurname() {
        #expect(implied(gussie, solomon) == ["Gussie Feldberg"])
        #expect(implied(solomon, gussie) == ["Solomon Haskel"])
    }

    /// Recording her married name settles which of them changed, for both.
    @Test func aRecordedSurnameSettlesTheCouple() {
        for recorded in [
            name("Gussie", "Feldberg", type: .married),
            name(nil, nil, type: .married, full: "Mrs. Gussie FELDBERG"),
        ] {
            #expect(implied(gussie + [recorded], solomon).isEmpty)
            #expect(implied(solomon, gussie + [recorded]).isEmpty)
        }
    }

    @Test func aGivenNameThatIsAlsoASurnameSettlesNothing() {
        let marcus = name("Marcus", "Hanner")
        for extra in [
            nil, name("Marcus", nil, type: .nickname), name(nil, nil, full: "Marcus Hanner"),
        ] {
            let husband = [marcus, extra].compactMap { $0 }
            #expect(implied([name("Fay", "Marcus")], husband) == ["Fay Hanner"])
        }
    }

    /// The matcher already hears these as the partner's surname, so the couple is settled.
    @Test(arguments: [
        ("Kowalska", "Kowalski"), ("Feldbers", "Feldberg"), ("Nowak-Feldberg", "Feldberg"),
    ])
    func aSurnameSpelledDifferentlyStillSettlesTheCouple(hers: String, his: String) {
        let anna = [name("Anna", "Nowak"), name("Anna", hers, type: .married)]
        let jan = [name("Jan", his)]
        #expect(implied(anna, jan).isEmpty)
        #expect(implied(jan, anna).isEmpty)
    }

    /// Her first husband's name is on her record, and is not hers to give to her second.
    @Test func aFormerHusbandsSurnameIsNotPassedOn() {
        let widow = gussie + [name("Gussie", "Kahn", type: .married)]
        #expect(implied(solomon, widow) == ["Solomon Haskel"])
        #expect(implied(widow, solomon) == ["Gussie Feldberg", "Gussie Feldberg"])
    }

    @Test func aNameStoredOnlyInFullIsNotSplit() {
        let whole = [name(nil, nil, full: "Gussie Haskel")]
        #expect(implied(whole, solomon).isEmpty)
        #expect(implied(solomon, whole).isEmpty)
    }

    @Test func scriptsAreNotMixed() {
        let cyrillic = [name("Гитля", "Гаскель", script: "Cyrl")]
        #expect(implied(cyrillic, solomon).isEmpty)
        #expect(
            implied(cyrillic, [name("Шлема", "Фельдберг", script: "cyrl")]) == ["Гитля Фельдберг"])
        #expect(
            implied(gussie, [name("Solomon", "Feldberg", script: "Latn")]) == ["Gussie Feldberg"])
    }

    @Test func blankPartsImplyNothing() {
        #expect(implied([name(" ", "Haskel")], solomon).isEmpty)
        #expect(implied(gussie, [name("Solomon", " ")]).isEmpty)
        #expect(implied([], solomon).isEmpty)
        #expect(implied(gussie, []).isEmpty)
    }

    // MARK: - How a match on one scores

    @Test func anImpliedNameMatchesAndSaysHow() {
        let scored = Matcher.score(
            mention("Gussie Feldberg"), against: view(gussie, partner: solomon))
        #expect(scored.breakdown.name == MatchDimension(kind: .knownVariant, score: 95))
        #expect(scored.breakdown.nameAlgo == "partner-surname")
        #expect(scored.aggregateConfidence == 82)
    }

    @Test func aMisspeltImpliedNameStillMatches() {
        let scored = Matcher.score(
            mention("Gussie Feldbers"), against: view(gussie, partner: solomon))
        #expect(scored.breakdown.name.kind == .knownVariant)
        #expect(scored.breakdown.name.score < 95)
        #expect(scored.aggregateConfidence >= 75)
    }

    /// The ranking the 5% exists for: below someone stored under that very name when the
    /// name is all there is, and above her when the record also names the right husband.
    @Test func aStoredNameOutranksAnImpliedOneUntilTheRecordNamesTheHusband() {
        let sister = view([name("Gussie", "Feldberg")])
        let wife = view(gussie, partner: solomon)

        let alone = mention("Gussie Feldberg")
        #expect(
            Matcher.score(alone, against: sister).aggregateConfidence
                > Matcher.score(alone, against: wife).aggregateConfidence)

        let beside = mention(
            "Gussie Feldberg", role: .spouse,
            coMentions: [
                CoMention(localRef: "p2", nameAsRecorded: "Solomon Feldberg", role: .subject)
            ])
        #expect(
            Matcher.score(beside, against: wife).aggregateConfidence
                > Matcher.score(beside, against: sister).aggregateConfidence)
    }

    @Test func aStoredNameWinsWhereItScoresAsHigh() {
        let scored = Matcher.score(
            mention("Gussie Haskel"), against: view(gussie, partner: solomon))
        #expect(scored.breakdown.name.kind == .exact)
        #expect(scored.breakdown.nameAlgo == nil)
    }

    @Test func aNamesakeGranddaughterStaysOutOfTheQueue() {
        let scored = Matcher.score(
            mention("Gussie Feldberg", born: "1925"),
            against: view(gussie, partner: solomon, born: "1885"))
        #expect(!scored.breakdown.conflicts.isEmpty)
        #expect(scored.aggregateConfidence < 50)
    }

    /// The husband's row on his own death record: his wife is named as she was then.
    @Test func aSpouseNamedByAnImpliedNameCorroborates() {
        let record = mention(
            "Solomon Feldberg",
            coMentions: [
                CoMention(localRef: "p2", nameAsRecorded: "Gussie Feldberg", role: .spouse)
            ])
        let scored = Matcher.score(record, against: view(solomon, partner: gussie))
        #expect(scored.breakdown.spouseName == MatchDimension(kind: .knownVariant, score: 95))
        #expect(scored.aggregateConfidence == 89)
    }

    /// Naming the right wife, however loosely, never costs her husband.
    @Test(arguments: ["Gussie Feldberg", "Mrs. Gussie M. Feldberg", "Gussy Feldbers"])
    func anImpliedSpouseNeverLowersAMatch(wife: String) {
        let beside = [CoMention(localRef: "p2", nameAsRecorded: wife, role: .spouse)]
        for born in [nil, "1880"] {
            let husband = view(solomon, partner: gussie, born: born)
            let with = Matcher.score(
                mention("Solomon Feldberg", born: born, coMentions: beside), against: husband)
            let without = Matcher.score(mention("Solomon Feldberg", born: born), against: husband)
            #expect(with.breakdown.spouseName?.kind == .knownVariant)
            #expect(with.aggregateConfidence >= without.aggregateConfidence)
        }
    }

    /// A merge is the costlier mistake, so the duplicate scorer reads stored names only.
    @Test func theDuplicateScorerIgnoresImpliedNames() {
        let score = DuplicateMatcher.score(
            view(gussie, partner: solomon), against: view([name("Gussie", "Feldberg")]),
            places: .empty)
        #expect(score.breakdown.name.kind == MatchKind.none)
    }
}
