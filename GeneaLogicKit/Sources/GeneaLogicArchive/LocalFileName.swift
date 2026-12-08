import Foundation

/// Writing a file out under the name its user knows (ARCHITECTURE.md §4.2.1, slice 90):
/// a copy handed to another app, a file dragged or exported to Finder.
///
/// `Slug.sanitize` is the other rule, and they differ by purpose. `Slug` makes a
/// **portable** name for inside the archive, which must work on any platform. This keeps
/// the user's name **faithful** on this machine. An export picks by destination: a zip or
/// a GEDCOM bundle wants the portable rule, a drag to Finder this one.
///
/// `originalName`, and a record's `uid`, come from records that may have been written
/// elsewhere, crafted or corrupted. Any consumer that turns one into a path goes through
/// `component(_:fallback:)` for each piece and `url(in:components:)` for the result.
public enum LocalFileName {
    /// `name` as one path component. `/` becomes `:`, which Finder shows as `/`, so the
    /// file appears under exactly the name given; `:` itself is how such a name is stored,
    /// and stays. NUL is dropped. An empty result, `.` or `..` gives `fallback`, reduced
    /// the same way, and `file` if that is no good either. Nothing else changes: a
    /// leading dot, spaces and non-ASCII are legitimate. Length isn't bounded; a name the
    /// file system can't hold fails at the write, which reports it.
    public static func component(_ name: String, fallback: String) -> String {
        reduced(name) ?? reduced(fallback) ?? "file"
    }

    /// `folder` with `components` appended, or `nil` unless the result is exactly that:
    /// each component one level down, none of them `..`, `.` or empty, none holding a
    /// `/`. The check behind `component(_:fallback:)`, so a later change to the reduction
    /// can't quietly let a write escape `folder`.
    public static func url(in folder: URL, components: [String]) -> URL? {
        guard !components.isEmpty,
            components.allSatisfy({ reduced($0) == $0 })
        else { return nil }
        let base = folder.standardizedFileURL
        var result = base
        for component in components {
            result.appendPathComponent(component)
        }
        let standardized = result.standardizedFileURL
        guard standardized.pathComponents == base.pathComponents + components else {
            return nil
        }
        return standardized
    }

    private static func reduced(_ name: String) -> String? {
        var result = ""
        result.unicodeScalars.reserveCapacity(name.unicodeScalars.count)
        for scalar in name.unicodeScalars {
            switch scalar {
            case "/": result.unicodeScalars.append(":")
            case "\0": continue
            default: result.unicodeScalars.append(scalar)
            }
        }
        return result.isEmpty || result == "." || result == ".." ? nil : result
    }
}
