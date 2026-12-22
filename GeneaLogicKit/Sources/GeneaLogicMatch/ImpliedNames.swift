import GeneaLogicModel

/// The names a couple implies but nobody has recorded (slice 99): each partner's given
/// name with the other's surname.
///
/// A record made after a wedding often names one of the couple this way, and a person
/// stored only under a birth name would otherwise match nothing on it. These are worked
/// out while scoring and never stored: they are a guess about usage, not a conclusion.
public enum ImpliedNames {

    /// The names `person` may go by through a partner, or none once either of the two
    /// has the other's surname on record.
    ///
    /// **Both directions, because nothing here knows which one happened.** A person's
    /// record has no sex, and who takes whose name varies by culture. A surname already
    /// on record settles it: the couple's usage is known, so guessing more names would
    /// only add wrong suggestions.
    public static func names(
        of person: [PersonName], partner: [PersonName]
    ) -> [PersonName] {
        guard !carries(person, aSurnameOf: partner), !carries(partner, aSurnameOf: person)
        else { return [] }

        // A partner's married names came from a partner, perhaps an earlier one, so they
        // aren't theirs to pass on.
        let surnames = partner.filter { $0.type != .married && hasText($0.surname) }

        return person.filter { hasText($0.given) }.flatMap { own in
            surnames
                .filter { NameScript.agree(own.script, $0.script) }
                .map {
                    PersonName.deriving(
                        type: .married, given: own.given, surname: $0.surname,
                        language: own.language, script: own.script)
                }
        }
    }

    /// Whether any of `names` has a surname of `others`. A name stored only in full is
    /// read whole; otherwise only its surname counts, or a man called Marcus would look
    /// as if he had taken the name of his wife, Fay Marcus.
    private static func carries(_ names: [PersonName], aSurnameOf others: [PersonName]) -> Bool {
        let recorded = names.map { name in
            Set(
                NameNormalization.tokens(
                    (hasText(name.surname) ? name.surname : name.resolvedText) ?? ""))
        }
        return others.contains { other in
            let surname = NameNormalization.tokens(other.surname ?? "")
            return !surname.isEmpty && recorded.contains { $0.isSuperset(of: surname) }
        }
    }

    private static func hasText(_ part: String?) -> Bool {
        !NameNormalization.normalize(part ?? "").isEmpty
    }
}
