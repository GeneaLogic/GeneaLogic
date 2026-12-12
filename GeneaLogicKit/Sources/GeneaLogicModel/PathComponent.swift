import Foundation

/// The reader's rule for a value the engine joins into a path (spec §4, §5, §6.1.1;
/// slice 91).
///
/// A record's `uid` names its trash folder, a file entry's `path` names a file in its
/// artifact folder, and a manifest entry's `path` names a file under the root. Records
/// can come from anywhere (synced, delivered, crafted or corrupt), so each value is
/// checked once, at decode: a record holding one that would leave its folder doesn't
/// decode, and is reported as unreadable like any other. Every consumer then gets the
/// rule without checking at its own joins.
///
/// **Containment, not tidiness.** Leading dots, `:` and `\` all stay inside the folder,
/// so they pass; `Slug.sanitize` is the writer's stricter rule.
public enum PathComponent {
    /// Whether `value` is exactly one path component: non-empty, not `.` or `..`, and
    /// holding no `/` or NUL. Checked by scalar, not by `Character`: `/` followed by a
    /// combining mark is one grapheme, but the file system still splits on it.
    public static func isSafe(_ value: String) -> Bool {
        guard !value.isEmpty, value != ".", value != ".." else { return false }
        return !value.unicodeScalars.contains { $0 == "/" || $0 == "\0" }
    }

    /// Whether `path` is a relative path of one or more components, each passing
    /// `isSafe`: no leading or trailing `/`, and no `//`.
    public static func isSafeRelativePath(_ path: String) -> Bool {
        let components = path.unicodeScalars.split(separator: "/", omittingEmptySubsequences: false)
        return components.allSatisfy { isSafe(String($0)) }
    }

    /// `record.json` is reserved in an artifact folder (spec §2), compared under
    /// case-fold + Unicode NFC as `path` uniqueness is: on a case-insensitive volume
    /// `Record.JSON` is the record. A file entry naming it would hand the record to
    /// Detach, which moves it to the trash.
    public static func isReservedInArtifactFolder(_ name: String) -> Bool {
        name.precomposedStringWithCanonicalMapping
            .folding(options: [.caseInsensitive], locale: Locale(identifier: "en_US"))
            == "record.json"
    }

    /// Decodes a `String` at `key` and refuses it unless `isValid`. The refusal is a
    /// `dataCorrupted` error at that key, so `DecodingFailure` names where it is.
    static func decode<Key: CodingKey>(
        _ key: Key, in container: KeyedDecodingContainer<Key>,
        where isValid: (String) -> Bool, otherwise reason: String
    ) throws -> String {
        let value = try container.decode(String.self, forKey: key)
        guard isValid(value) else {
            throw DecodingError.dataCorruptedError(
                forKey: key, in: container, debugDescription: reason)
        }
        return value
    }

    static let outsideFolder = "names a place outside its folder"
}
