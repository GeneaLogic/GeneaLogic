import Foundation
import GeneaLogicArchive
import GeneaLogicModel
import Testing

/// That an archive's couples reach the matcher as implied names (slice 99). Which names a
/// couple implies, and what they score, is `ImpliedNamesTests`' to prove.
@Suite struct ImpliedNameProjectionTests {

    private struct Family {
        let archive: Archive
        let gussie: Person
        let solomon: Person
    }

    private func family() throws -> Family {
        let archive = try Archive.create(at: TestSupport.makeTempDirectory())
        let gussie = try archive.addPerson(.sample(given: "Gussie", surname: "Haskel"))
        let solomon = try archive.addPerson(.sample(given: "Solomon", surname: "Feldberg"))
        try archive.addRelationship(
            RelationshipDraft(
                type: .couple, person1Uid: solomon.uid, person2Uid: gussie.uid))
        return Family(archive: archive, gussie: gussie, solomon: solomon)
    }

    private func mention(_ ref: String, _ name: String, _ role: PersonRole = .subject)
        -> PersonMention
    {
        PersonMention(
            localRef: ref, nameAsRecorded: name, role: role, informationQuality: .primary)
    }

    private func candidates(_ name: String, in archive: Archive) throws -> [PersonID] {
        let artifact = try archive.addArtifact(.sample(personsMentioned: [mention("p1", name)]))
        return try #require(archive.suggestLinks(forArtifact: artifact.uid).first)
            .candidates.map(\.personID)
    }

    @Test func aMarriedNameFindsItsPerson() throws {
        let family = try family()
        #expect(try candidates("Gussie Feldberg", in: family.archive) == [family.gussie.uid])
        #expect(family.archive.suggestLinks(for: family.gussie.uid).count == 1)
    }

    @Test func recordingTheMarriedNameStopsTheOtherDirection() throws {
        let family = try family()
        #expect(try candidates("Solomon Haskel", in: family.archive) == [family.solomon.uid])

        _ = try family.archive.updatePerson(family.gussie.uid) {
            $0.names.append(.deriving(type: .married, given: "Gussie", surname: "Feldberg"))
        }
        #expect(try candidates("Solomon Haskel", in: family.archive).isEmpty)
        #expect(try candidates("Gussie Feldberg", in: family.archive) == [family.gussie.uid])
    }

    /// The queue and the explain path have to agree, since one justifies the other.
    @Test func explainingAPairAgreesWithTheQueue() throws {
        let family = try family()
        let artifact = try family.archive.addArtifact(
            .sample(personsMentioned: [mention("p1", "Gussie Feldberg")]))
        let ref = MentionRef(artifact: artifact.uid, localRef: "p1")

        let queued = try #require(
            family.archive.suggestLinks(forArtifact: artifact.uid).first?.candidates.first)
        #expect(queued.match == family.archive.matchScore(of: ref, against: family.gussie.uid))
        #expect(queued.match.breakdown.nameAlgo == "partner-surname")
    }

    @Test func aMotherNamedByHerMarriedNameCorroboratesHerChild() throws {
        let family = try family()
        let fay = try family.archive.addPerson(.sample(given: "Fay", surname: "Feldberg"))
        try family.archive.addRelationship(
            RelationshipDraft(
                type: .parentChild, person1Uid: family.gussie.uid, person2Uid: fay.uid))
        let artifact = try family.archive.addArtifact(
            .sample(personsMentioned: [
                mention("p1", "Fay Feldberg"), mention("p2", "Gussie Feldberg", .parent),
            ]))

        let score = try #require(
            family.archive.matchScore(
                of: MentionRef(artifact: artifact.uid, localRef: "p1"), against: fay.uid))
        #expect(score.breakdown.parents?.kind == .knownVariant)
    }

    @Test func aMissingPartnerOrACoupleOfOneImpliesNothing() throws {
        let family = try family()
        try family.archive.addRelationship(
            RelationshipDraft(
                type: .couple, person1Uid: family.gussie.uid, person2Uid: family.gussie.uid))
        try family.archive.removePerson(family.solomon.uid)
        #expect(try candidates("Gussie Feldberg", in: family.archive).isEmpty)
    }

    /// Two women who share a given name aren't offered for merging because one married the
    /// other's brother. Recording the married name is what makes them comparable.
    @Test func possibleDuplicatesReadStoredNamesOnly() throws {
        let family = try family()
        _ = try family.archive.addPerson(.sample(given: "Gussie", surname: "Feldberg"))
        #expect(family.archive.duplicateCandidates().isEmpty)

        _ = try family.archive.updatePerson(family.gussie.uid) {
            $0.names.append(.deriving(type: .married, given: "Gussie", surname: "Feldberg"))
        }
        #expect(family.archive.duplicateCandidates().map(\.match.aggregateConfidence) == [75])
    }
}
