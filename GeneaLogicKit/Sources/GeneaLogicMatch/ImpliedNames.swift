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

    /// Whether any of `names` has a surname of `others`, as the matcher would hear it:
    /// Anna Kowalska has taken Jan Kowalski's name. Nothing is lost by being that loose,
    /// since surnames this close already match without an implied name.
    private static func carries(_ names: [PersonName], aSurnameOf others: [PersonName]) -> Bool {
        let given = Set(names.flatMap { parts($0.given) })
        return names.contains { name in
            let recorded = surnameParts(of: name, notGiven: given)
            return others.contains { other in
                let keyable =
                    NameScript.isKeyable(name.script) && NameScript.isKeyable(other.script)
                let surname = parts(other.surname)
                return !surname.isEmpty
                    && surname.allSatisfy { part in
                        recorded.contains {
                            NameMatching.compare(recorded: $0, candidate: part, keyable: keyable)
                                .kind != .none
                        }
                    }
            }
        }
    }

    /// The parts of `name` that may be a surname. One stored only in full is read whole,
    /// less what this person's other names say is a given name: otherwise a man called
    /// Marcus would look as if he had taken the name of his wife, Fay Marcus.
    private static func surnameParts(of name: PersonName, notGiven given: Set<String>) -> [String] {
        if hasText(name.surname) { return parts(name.surname) }
        if hasText(name.given) { return [] }
        return parts(name.full).filter { !given.contains($0) }
    }

    /// The words of a name, with a double-barrelled surname read as two.
    private static func parts(_ text: String?) -> [String] {
        NameNormalization.tokens(String((text ?? "").map { "-‐‑–".contains($0) ? " " : $0 }))
    }

    private static func hasText(_ part: String?) -> Bool {
        !NameNormalization.normalize(part ?? "").isEmpty
    }
}
