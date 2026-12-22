import Foundation

#if canImport(Glibc)
import Glibc
#elseif canImport(Darwin)
import Darwin
#endif

/// The two kinds of file that point at another one instead of holding contents (slice 98).
public enum LinkKind: Sendable, Equatable {
    case symbolicLink
    /// A Finder alias: an ordinary file whose bytes are a bookmark.
    case alias
}

/// Why a link being added wasn't followed to its original — see
/// `ArchiveError.linkNotFollowed`.
public enum LinkRefusal: Sendable, Equatable {
    /// Nothing is where it points, or the disk it is on isn't connected.
    case originalNotFound
    case originalIsFolder
    /// The original is there and this process may not read it. What the sandboxed app
    /// gets for a dropped link: the drop grants the link, not its original.
    case notPermitted
    /// An alias, off macOS: only macOS can resolve one.
    case aliasUnsupported
}

extension Archive {
    /// What kind of link the file at `url` is, or `nil` when it isn't one: contents, a
    /// folder, nothing at all.
    ///
    /// **An archive holds contents, so a link in it is not the file** (slice 98). Nothing
    /// reads a payload through one, and a host that opens a payload by a URL it built or
    /// kept must ask this first.
    ///
    /// Never downloads: an alias is known by its first bytes, and a file that isn't on
    /// this machine is left unread and answered `nil`.
    public static func linkKind(at url: URL) -> LinkKind? {
        linkKind(at: url, downloading: false, isDataless: isDataless)
    }

    /// `linkKind(at:)`, and the same question for a file about to be **added**, which has to
    /// be answered: `downloading` reads one that isn't on this machine, as copying it would
    /// anyway. Without that, an alias iCloud had evicted was stored as the file
    /// (`/code-review`, 98). `isDataless` is a parameter for the tests, which can't make one.
    static func linkKind(
        at url: URL, downloading: Bool, isDataless: (stat) -> Bool
    ) -> LinkKind? {
        guard let st = FileLink.lstat(url) else { return nil }
        switch st.st_mode & S_IFMT {
        case S_IFLNK: return .symbolicLink
        case S_IFREG:
            guard downloading || !isDataless(st), Int64(st.st_size) > Int64(FileLink.aliasHeader.count),
                FileLink.startsAsAlias(url)
            else { return nil }
            return .alias
        default: return nil
        }
    }

    /// The file `url` stands for: itself, or the original at the end of its links. What
    /// `attachFile` and `replaceFile` copy, and take the name from.
    ///
    /// Public for a host that does something before attaching, such as creating the
    /// artifact, and must not do it for a link that will be refused. May download, so not
    /// for the main thread.
    ///
    /// - Throws: `ArchiveError.linkNotFollowed`. A `url` with nothing at it is returned
    ///   as it is, for the caller to refuse as it refuses any missing file.
    public static func originalFile(at url: URL) throws -> URL {
        func kindToAdd(at url: URL) -> LinkKind? {
            linkKind(at: url, downloading: true, isDataless: isDataless)
        }
        guard let kind = kindToAdd(at: url) else { return url }
        func refusal(_ reason: LinkRefusal, _ original: URL? = nil) -> ArchiveError {
            .linkNotFollowed(
                url, kind: kind, original: original?.lastPathComponent, reason: reason)
        }

        var current = url
        var next: LinkKind? = kind
        var hops = 0
        while let link = next {
            hops += 1
            // As many as the kernel follows (`MAXSYMLINKS`); more is a loop.
            guard hops <= 32 else { throw refusal(.originalNotFound) }
            switch link {
            case .symbolicLink:
                guard let target = FileLink.symbolicTarget(of: current) else {
                    throw refusal(.originalNotFound)
                }
                current = target
            case .alias:
                #if canImport(Darwin)
                guard let target = FileLink.aliasTarget(of: current) else {
                    throw refusal(.originalNotFound)
                }
                current = target
                #else
                throw refusal(.aliasUnsupported)
                #endif
            }
            next = kindToAdd(at: current)
        }

        var st = stat()
        let found = current.withUnsafeFileSystemRepresentation { path in
            path.map { stat($0, &st) == 0 } ?? false
        }
        guard found else {
            throw refusal(
                errno == EPERM || errno == EACCES ? .notPermitted : .originalNotFound, current)
        }
        if st.st_mode & S_IFMT == S_IFDIR { throw refusal(.originalIsFolder, current) }
        guard FileLink.canOpen(current) else { throw refusal(.notPermitted, current) }
        return current
    }
}

/// The file-system half of slice 98: telling a link from contents, and where it points.
enum FileLink {
    /// How every bookmark file starts. The Finder flag isn't used: it is an extended
    /// attribute, so git, some archivers and some sync services drop it, and Linux
    /// doesn't have it.
    static let aliasHeader: [UInt8] =
        Array("book".utf8) + [0, 0, 0, 0] + Array("mark".utf8) + [0, 0, 0, 0]

    /// `lstat(2)`: what is at `url` itself, or `nil` when nothing is, or it can't be told.
    static func lstat(_ url: URL) -> stat? {
        var st = stat()
        let ok = url.withUnsafeFileSystemRepresentation { path in
            path.map { fstatat(AT_FDCWD, $0, &st, AT_SYMLINK_NOFOLLOW) == 0 } ?? false
        }
        return ok ? st : nil
    }

    /// Whether anything is at `url`, a link with no target included. `fileExists` follows
    /// a link, so it answers for the target.
    static func isPresent(_ url: URL) -> Bool { lstat(url) != nil }

    /// The length of what a read of `url` would return, following a symbolic link.
    /// `attributesOfItem` gives the link's own, which disagrees with a hash taken through
    /// it: a record may be a symbolic link (`/code-review`, 98).
    static func contentLength(_ url: URL) -> Int64? {
        var st = stat()
        let ok = url.withUnsafeFileSystemRepresentation { path in
            path.map { stat($0, &st) == 0 } ?? false
        }
        return ok ? Int64(st.st_size) : nil
    }

    static func isSymbolicLink(_ url: URL) -> Bool {
        lstat(url).map { $0.st_mode & S_IFMT == S_IFLNK } ?? false
    }

    /// Whether this process may read the file at `url`. Opened, not `access`ed: it is the
    /// open that the sandbox refuses. Reads nothing.
    static func canOpen(_ url: URL) -> Bool {
        let descriptor = url.withUnsafeFileSystemRepresentation { path in
            path.map { open($0, O_RDONLY | O_NONBLOCK) } ?? -1
        }
        guard descriptor >= 0 else { return false }
        close(descriptor)
        return true
    }

    static func startsAsAlias(_ url: URL) -> Bool {
        let descriptor = url.withUnsafeFileSystemRepresentation { path in
            path.map { open($0, O_RDONLY | O_NOFOLLOW) } ?? -1
        }
        guard descriptor >= 0 else { return false }
        defer { close(descriptor) }
        var bytes = [UInt8](repeating: 0, count: aliasHeader.count)
        return read(descriptor, &bytes, bytes.count) == bytes.count && bytes == aliasHeader
    }

    /// Where the link at `url` points, for a finding to name: a symbolic link's own text,
    /// an alias's original when macOS can still find it.
    static func target(of url: URL, kind: LinkKind) -> String? {
        switch kind {
        case .symbolicLink:
            return try? FileManager.default.destinationOfSymbolicLink(atPath: url.path)
        case .alias:
            #if canImport(Darwin)
            return aliasTarget(of: url)?.path
            #else
            return nil
            #endif
        }
    }

    /// One hop. Relative text is relative to the link's folder, and any `..` in it is left
    /// for the file system: that folder may be reached through a link too.
    static func symbolicTarget(of url: URL) -> URL? {
        guard let text = try? FileManager.default.destinationOfSymbolicLink(atPath: url.path)
        else { return nil }
        return text.hasPrefix("/")
            ? URL(fileURLWithPath: text)
            : url.deletingLastPathComponent().appendingPathComponent(text)
    }

    #if canImport(Darwin)
    /// **Not `URL(resolvingAliasFileAt:)`**, which goes by the Finder flag and answers an
    /// alias that lost it with the alias itself. Never mounts a volume or shows UI.
    static func aliasTarget(of url: URL) -> URL? {
        guard let bookmark = try? URL.bookmarkData(withContentsOf: url) else { return nil }
        var isStale = false
        return try? URL(
            resolvingBookmarkData: bookmark, options: [.withoutUI, .withoutMounting],
            relativeTo: nil, bookmarkDataIsStale: &isStale)
    }
    #endif
}
