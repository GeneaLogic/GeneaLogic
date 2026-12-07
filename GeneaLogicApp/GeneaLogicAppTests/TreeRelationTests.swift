import GeneaLogicModel
import Testing

@testable import GeneaLogicApp

/// Slice 89b — what a tree card tells VoiceOver: each person's relation to the focus,
/// read from the layout, and the order the cards are read in.
@Suite struct TreeRelationTests {
    private func person(_ name: String) -> PersonID { PersonID("PER-\(name)") }

    private func relationship(_ type: RelationshipType, _ first: String, _ second: String)
        -> Relationship
    {
        Relationship(
            uid: RelationshipID("REL-\(type)-\(first)-\(second)"), type: type,
            person1Uid: person(first), person2Uid: person(second), reviewStatus: .asserted,
            provenance: Provenance(
                createdBy: .human, createdAt: "2026-12-05T00:00:00Z", reviewStatus: .asserted))
    }

    private func parent(_ parent: String, of child: String) -> Relationship {
        relationship(.parentChild, parent, child)
    }

    private func couple(_ a: String, _ b: String) -> Relationship {
        relationship(.couple, a, b)
    }

    /// Four generations up and down from `me`, with a partner, a descendant's partner, a
    /// full sibling and a half-sibling.
    private var family: [Relationship] {
        [
            parent("ggpa", of: "gpa"), parent("gpa", of: "dad"), parent("gma", of: "dad"),
            parent("dad", of: "me"), parent("mum", of: "me"),
            parent("dad", of: "sis"), parent("mum", of: "sis"),
            parent("dad", of: "half"),
            couple("me", "spouse"), parent("me", of: "kid"), parent("spouse", of: "kid"),
            couple("kid", "inlaw"), parent("kid", of: "grandkid"),
            parent("inlaw", of: "grandkid"),
            parent("grandkid", of: "ggkid"), parent("ggkid", of: "gggkid"),
        ]
    }

    private func relations() -> [PersonID: TreeRelation] {
        TreeRelation.relations(
            in: TreeProjection.hourglass(
                focus: person("me"), relationships: family, ancestorDepth: 3,
                descendantDepth: 4))
    }

    @Test func theDirectLineUpIsCountedInGenerations() {
        let relations = relations()
        #expect(relations[person("me")] == .focus)
        #expect(relations[person("dad")] == .ancestor(generations: 1))
        #expect(relations[person("mum")] == .ancestor(generations: 1))
        #expect(relations[person("gpa")] == .ancestor(generations: 2))
        #expect(relations[person("gma")] == .ancestor(generations: 2))
        #expect(relations[person("ggpa")] == .ancestor(generations: 3))
    }

    @Test func theLineDownAndItsPartners() {
        let relations = relations()
        #expect(relations[person("spouse")] == .partner)
        #expect(relations[person("kid")] == .descendant(generations: 1))
        #expect(relations[person("inlaw")] == .partnerOf(person("kid")))
        #expect(relations[person("grandkid")] == .descendant(generations: 2))
        #expect(relations[person("ggkid")] == .descendant(generations: 3))
        #expect(relations[person("gggkid")] == .descendant(generations: 4))
    }

    @Test func siblingsAreFullOrHalfByTheParentsTheyShare() {
        let relations = relations()
        #expect(relations[person("sis")] == .sibling)
        #expect(relations[person("half")] == .halfSibling)
    }

    @Test func everyPlacedPersonHasARelation() {
        let layout = TreeProjection.hourglass(
            focus: person("me"), relationships: family, ancestorDepth: 3, descendantDepth: 4)
        let relations = TreeRelation.relations(in: layout)
        for node in layout.nodes {
            #expect(relations[node.person] != nil, "\(node.person) has no relation")
        }
    }

    // MARK: - Collapse and cycles: a person is placed once however often reached

    @Test func aCousinMarriagesSharedAncestorIsAGrandparent() {
        let layout = TreeProjection.hourglass(
            focus: person("me"),
            relationships: [
                parent("dad", of: "me"), parent("mum", of: "me"),
                parent("shared", of: "dad"), parent("shared", of: "mum"),
                parent("grandmaM", of: "mum"), parent("dad", of: "sis"), parent("mum", of: "sis"),
            ])
        #expect(!layout.repeats.isEmpty)
        let relations = TreeRelation.relations(in: layout)
        #expect(relations[person("shared")] == .ancestor(generations: 2))
        #expect(relations[person("grandmaM")] == .ancestor(generations: 2))
        #expect(relations[person("dad")] == .ancestor(generations: 1))
        #expect(relations[person("mum")] == .ancestor(generations: 1))
        #expect(relations[person("sis")] == .sibling)
    }

    @Test func twoChildrenWhoMarryAreBothChildren() {
        let layout = TreeProjection.hourglass(
            focus: person("me"),
            relationships: [
                parent("me", of: "sonA"), parent("me", of: "sonB"), couple("sonA", "sonB"),
            ],
            ancestorDepth: 0)
        let relations = TreeRelation.relations(in: layout)
        #expect(relations[person("sonA")] == .descendant(generations: 1))
        #expect(relations[person("sonB")] == .descendant(generations: 1))
    }

    @Test func aCycleInTheDataStillNamesEveryoneOnce() {
        let layout = TreeProjection.hourglass(
            focus: person("a"),
            relationships: [parent("a", of: "b"), parent("b", of: "c"), parent("c", of: "a")],
            ancestorDepth: 10, descendantDepth: 10)
        let relations = TreeRelation.relations(in: layout)
        #expect(relations[person("a")] == .focus)
        for node in layout.nodes {
            #expect(relations[node.person] != nil, "\(node.person) has no relation")
        }
    }

    @Test func theWordsAreTheGenealogistsCount() {
        let name: (PersonID) -> String = { _ in "Ada Roe" }
        #expect(TreeRelation.ancestor(generations: 1).description(name: name) == "parent")
        #expect(TreeRelation.ancestor(generations: 2).description(name: name) == "grandparent")
        #expect(
            TreeRelation.ancestor(generations: 3).description(name: name)
                == "great-grandparent")
        #expect(
            TreeRelation.ancestor(generations: 4).description(name: name)
                == "2nd great-grandparent")
        #expect(
            TreeRelation.ancestor(generations: 13).description(name: name)
                == "11th great-grandparent")
        #expect(TreeRelation.descendant(generations: 1).description(name: name) == "child")
        #expect(
            TreeRelation.descendant(generations: 5).description(name: name)
                == "3rd great-grandchild")
        #expect(
            TreeRelation.partnerOf(person("kid")).description(name: name)
                == "partner of Ada Roe")
    }

    @Test func cardsAreReadAGenerationAtATimeLeftToRight() {
        let layout = TreeProjection.hourglass(
            focus: person("me"), relationships: family, ancestorDepth: 3, descendantDepth: 4)
        let order = TreeRelation.readingOrder(of: layout)
        #expect(order.count == layout.nodes.count)
        for (earlier, later) in zip(order, order.dropFirst()) {
            #expect(
                earlier.generation < later.generation
                    || (earlier.generation == later.generation && earlier.order < later.order))
        }
    }
}
