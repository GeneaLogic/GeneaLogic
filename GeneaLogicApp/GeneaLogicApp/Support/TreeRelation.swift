import GeneaLogicModel

/// Who a person on the tree is to its focus, for VoiceOver (slice 89b). The connectors
/// say it to the eye; a card's label says it to the ear.
///
/// Derived from the `TreeLayout` alone, so it can't disagree with the drawing. The
/// hourglass knows lines, not sexes, so the terms are neutral: *parent*, not *mother*.
enum TreeRelation: Equatable {
    case focus
    /// A direct ancestor, `generations` above the focus (1 is a parent).
    case ancestor(generations: Int)
    /// A descendant, `generations` below the focus (1 is a child).
    case descendant(generations: Int)
    /// A child of the focus's parents, through every parent the focus has placed.
    case sibling
    /// A child of the focus's parents through only some of them.
    case halfSibling
    /// The focus's own partner.
    case partner
    /// The partner of a descendant, named.
    case partnerOf(PersonID)

    /// The words a card reads after its name and dates. `name` names a person for
    /// `partnerOf`.
    func description(name: (PersonID) -> String) -> String {
        switch self {
        case .focus: "focus of the tree"
        case .ancestor(let generations): Self.term(generations, one: "parent", two: "grand")
        case .descendant(let generations): Self.term(generations, one: "child", two: "grand")
        case .sibling: "sibling"
        case .halfSibling: "half-sibling"
        case .partner: "partner"
        case .partnerOf(let person): "partner of \(name(person))"
        }
    }

    /// parent, grandparent, great-grandparent, 2nd great-grandparent, …: the
    /// genealogist's count, which keeps a deep line short to hear.
    private static func term(_ generations: Int, one: String, two prefix: String) -> String {
        switch generations {
        case ...1: one
        case 2: "\(prefix)\(one)"
        case 3: "great-\(prefix)\(one)"
        default: "\(ordinal(generations - 2)) great-\(prefix)\(one)"
        }
    }

    private static func ordinal(_ n: Int) -> String {
        let suffix =
            switch (n % 10, n % 100) {
            case (_, 11...13): "th"
            case (1, _): "st"
            case (2, _): "nd"
            case (3, _): "rd"
            default: "th"
            }
        return "\(n)\(suffix)"
    }

    /// Every placed person's relation to the layout's focus. A person the rules don't
    /// place (unusual data) is left out, and their card reads without one.
    static func relations(in layout: TreeLayout) -> [PersonID: TreeRelation] {
        var relations: [PersonID: TreeRelation] = [layout.focus: .focus]

        // Up the direct line: the partners of a union above the focus whose children
        // include someone already on it.
        var line: Set<PersonID> = [layout.focus]
        for union in layout.unions.filter({ $0.generation < 0 }).sorted(by: {
            $0.generation > $1.generation
        }) where union.children.contains(where: line.contains) {
            for partner in union.partners where relations[partner] == nil {
                relations[partner] = .ancestor(generations: -union.generation)
                line.insert(partner)
            }
        }

        // The focus's siblings: the other children of its parents' unions. Compared by
        // the parent edges each child has, not by union membership: a parent placed once
        // and reached again (pedigree collapse) can sit outside the union a child hangs
        // from. The same parents are full siblings; some of them, half.
        let parentEdges = layout.unions.flatMap(\.parentEdges)
        func parents(of child: PersonID) -> Set<PersonID> {
            Set(parentEdges.filter { $0.child == child }.map(\.parent))
        }
        let focusParents = parents(of: layout.focus)
        for union in layout.unions where union.generation == -1 {
            for child in union.children where relations[child] == nil {
                let theirs = parents(of: child)
                guard !theirs.isDisjoint(with: focusParents) else { continue }
                relations[child] = theirs == focusParents ? .sibling : .halfSibling
            }
        }

        // Down: a union of the focus or a descendant gives children, and its other
        // partners are partners.
        var descendants: Set<PersonID> = [layout.focus]
        for union in layout.unions.filter({ $0.generation >= 0 }).sorted(by: {
            $0.generation < $1.generation
        }) {
            guard let anchor = union.partners.first(where: descendants.contains) else {
                continue
            }
            for partner in union.partners where relations[partner] == nil {
                relations[partner] = anchor == layout.focus ? .partner : .partnerOf(anchor)
            }
            for child in union.children where relations[child] == nil {
                relations[child] = .descendant(generations: union.generation + 1)
                descendants.insert(child)
            }
        }
        return relations
    }

    /// The order VoiceOver reads the cards: a generation at a time from the top, left
    /// to right within it, as the eye reads the chart.
    static func readingOrder(of layout: TreeLayout) -> [TreeLayout.Node] {
        layout.nodes.sorted {
            ($0.generation, $0.order) < ($1.generation, $1.order)
        }
    }
}
