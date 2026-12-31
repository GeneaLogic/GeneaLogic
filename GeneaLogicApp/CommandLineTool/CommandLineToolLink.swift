import Foundation

/// The link that puts the app's `genea` on the `PATH` (slice 104).
///
/// A link and never a copy: outside the app, `genea` can't find its resources. Compiled into
/// both the app, which says what is there, and the helper, which makes the link.
nonisolated struct CommandLineToolLink: Sendable {
    let app: URL
    /// On the `PATH` of every shell (`/etc/paths`), even on a new Mac, where the folder
    /// doesn't exist yet.
    var link = URL(filePath: "/usr/local/bin/genea")

    var tool: URL { app.appending(path: "Contents/Helpers/genea") }

    /// Not once the app is moved while it is open: `app` is where it was launched from.
    var toolIsThere: Bool { FileManager.default.isExecutableFile(atPath: tool.path) }

    // MARK: - What is there

    enum Existing: Equatable, Sendable {
        case nothing
        /// And it works: the tool is there.
        case thisApp
        /// To another copy of the app, one that has moved, or something else altogether.
        case link(to: String)
        case file
        case folder
    }

    var existing: Existing {
        let manager = FileManager.default
        if let written = try? manager.destinationOfSymbolicLink(atPath: link.path) {
            let target = URL(filePath: written, relativeTo: link.deletingLastPathComponent())
            let leadsHere =
                target.resolvingSymlinksInPath().path == tool.resolvingSymlinksInPath().path
            return leadsHere && toolIsThere ? .thisApp : .link(to: target.path)
        }
        var isFolder: ObjCBool = false
        guard manager.fileExists(atPath: link.path, isDirectory: &isFolder) else {
            return .nothing
        }
        return isFolder.boolValue ? .folder : .file
    }

    /// The app runs from a disk image, or from the temporary place macOS can open a download
    /// in. Neither lasts, so neither would a link to it. Both are mounted read-only.
    ///
    /// Asked of the mount: `volumeIsReadOnlyKey` says the system's volume is writable.
    var appWillNotStayPut: Bool {
        var mount = statfs()
        return statfs(app.path, &mount) == 0 && mount.f_flags & UInt32(MNT_RDONLY) != 0
    }

    // MARK: - Making it

    /// For `/bin/sh`, as root. `mkdir` gives a folder it makes these permissions, whatever the
    /// umask, and leaves one that exists alone. `-h` replaces a link to a folder; without it,
    /// `ln` follows the link and puts the new one inside.
    var command: String { steps.joined(separator: " && ") }

    /// The same, for someone to run in Terminal.
    var terminalCommand: String { steps.map { "sudo " + $0 }.joined(separator: " && ") }

    /// In full, because a `PATH` can have another `ln` first, which may not know `-h`.
    private var steps: [String] {
        [
            "/bin/mkdir -p -m 755 " + Self.quoted(link.deletingLastPathComponent().path),
            "/bin/ln -sfh \(Self.quoted(tool.path)) \(Self.quoted(link.path))",
        ]
    }

    private static func quoted(_ path: String) -> String {
        "'" + path.replacing("'", with: #"'\''"#) + "'"
    }
}
