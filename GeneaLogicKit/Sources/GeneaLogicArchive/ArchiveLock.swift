import Foundation
import Synchronization

#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// An **archive-level advisory lock** — `flock(2)` on `.index/lock` — held for
/// the duration of one whole mutation, so two GeneaLogic *processes* on one
/// machine (the classic case: the Mac app open on an archive while an agent
/// drives `genea` at it) take turns instead of racing.
///
/// **Why archive-level and not per-record (slice 47, fork b):** every mutation
/// ends in `commitManifest`, which is archive-wide, so per-artifact locks would
/// serialize there anyway — while adding a lock-ordering problem. Mutations are
/// milliseconds; whole-archive exclusion costs nothing real.
///
/// **Why `flock(2)` and not `fcntl(F_SETLK)`:** `flock` locks are owned by the
/// *open file description*, so the lock is released when the descriptor closes
/// (including on crash), and two descriptors in the same process contend with
/// each other exactly as two processes do — which is what makes this testable
/// in-process. `fcntl` locks are per-(process, inode) and are silently dropped
/// by *any* `close()` of the same file, which is a footgun here.
///
/// **Writers take turns, through a second lock (slice 96).** `flock` has no
/// fairness: a writer that frees the lock and wants it straight back, as an
/// import does for every file, beat a polling waiter nearly every time, and
/// `genea` timed out for as long as the import ran. So a writer first takes
/// `.index/next`, holds it while it waits for `lock`, and frees it once it has
/// `lock`. A writer coming back queues behind whoever is waiting.
///
/// - **`next` grants nothing.** `lock` is still the only permission to write, so
///   `next` can fail or be ignored (by an older build) and cost only fairness.
/// - **It can't deadlock:** nobody holding `lock` ever waits for `next`.
/// - **A suspended waiter loses its turn.** The kernel frees `next` when a process
///   dies, but not when it is stopped (⌃Z), and that would shut every writer out
///   of an archive nobody is writing. See `waitForTurn`.
///
/// **Readers do not take this lock (fork e).** SQLite already gives
/// committed-read consistency across processes, and a shared lock on every
/// lookup would make browsing contend with the agent's writes for no
/// correctness gain. The documented consequence: a read concurrent with a
/// mutation may observe the pre-mutation state — stale, never torn, and bounded
/// by that mutation's duration.
///
/// **Scope, stated plainly:** `flock(2)` is unreliable on network filesystems
/// and cannot serialize two *machines* against a cloud-synced folder. This type
/// makes one machine safe; cross-machine sync is ARCHITECTURE.md §10.5's
/// remaining half.
///
/// **Two consequences worth knowing rather than rediscovering:**
///
/// - The lockfile is opened `O_RDWR`, so opening an archive on a *read-only*
///   volume now fails with `lockUnavailable` where it might previously have
///   opened for browsing. That is not a supported case anyway — the engine is
///   edit-in-place, and `Archive.open` may rebuild the index, which also writes
///   — so it is left as a clean failure rather than a partial-capability mode.
/// - `Archive.open` holds this lock across a full index rebuild, which on a
///   large archive can exceed `timeout`. A second process opening at that exact
///   moment gets `archiveBusy` and can simply retry. Serializing the rebuild is
///   the point; two processes rebuilding one index concurrently is the failure.
final class ArchiveLock {
    /// How long `withLock` waits for competing processes before giving up, when
    /// its caller doesn't say (slice 47, fork d: block, then fail loudly — never
    /// block forever). Settable so tests don't have to wait out the production
    /// value; production never changes it.
    var timeout: TimeInterval = 5

    /// The lockfile itself. Kept open for the owning `Archive`'s whole lifetime:
    /// `flock` ownership follows the descriptor, so re-opening per mutation
    /// would be both slower and — if the file were ever replaced underneath us —
    /// wrong.
    private let url: URL

    /// The archive this lock belongs to, carried rather than derived.
    ///
    /// It used to be reconstructed by climbing two directories up from `url`,
    /// which was correct for exactly as long as the lockfile sat directly in
    /// `.index/`. Slice 48 moved it to `.index/<machine-key>/lock` and that
    /// climb started reporting `.index/` as the busy archive — a silent wrong
    /// answer in an error message, which is the same class of assumption
    /// `ArchiveLayout` exists to keep in one place. Every caller already holds
    /// the root, so it is passed in and the assumption is gone rather than
    /// re-tuned.
    private let archiveRoot: URL

    private let descriptor: Int32

    /// `.index/next`, open for as long as `descriptor` is.
    private let nextDescriptor: Int32

    /// How many looks in a row must find the archive free, while someone else is
    /// next in line, before a writer goes ahead of them: about 250 ms at
    /// `Backoff`'s pace. A live waiter looks every 10 ms and would have taken it.
    ///
    /// Looks rather than elapsed time, so a stretch in which this whole process
    /// wasn't scheduled counts once.
    private static let freeLooksBeforeSkipping = 28

    /// How many threads are currently *waiting* for this lock, or for their turn
    /// at it — retrying because another process holds one of the two.
    ///
    /// Diagnostic only; the lock itself is `flock`'s. It exists so the app can
    /// tell a slow write apart from a *blocked* one: without it, an indicator can
    /// only measure elapsed time, and a 20-file ingest or an index rebuild would
    /// announce "another process is writing" when nothing else is running (52's
    /// `/code-review`).
    private let waiting = Mutex(0)

    /// Whether some thread is blocked waiting for another process to let go.
    /// Takes no lock of the archive's, so it is safe to read from the main actor
    /// while a mutation is parked.
    var isContended: Bool { waiting.withLock { $0 > 0 } }

    /// Opens (creating if absent) the lockfile at `url`. Never truncates: two
    /// processes racing here must end up on the *same inode*, or they would
    /// happily lock different files and both proceed.
    init(at url: URL, archiveRoot: URL) throws {
        self.url = url
        self.archiveRoot = archiveRoot
        let lock = try Self.openLockfile(at: url)
        do {
            nextDescriptor = try Self.openLockfile(
                at: ArchiveLayout.nextWriterURL(in: archiveRoot))
        } catch {
            close(lock)
            throw error
        }
        descriptor = lock
    }

    private static func openLockfile(at url: URL) throws -> Int32 {
        let fd = url.path.withCString { open($0, O_RDWR | O_CREAT, 0o644) }
        guard fd >= 0 else {
            throw ArchiveError.lockUnavailable(
                url, underlying: String(cString: strerror(errno)))
        }
        return fd
    }

    deinit {
        close(descriptor)
        close(nextDescriptor)
    }

    /// Runs `body` holding the exclusive archive lock, releasing it on every path.
    ///
    /// **Not re-entrant, and not thread-safe against itself.** `flock` itself
    /// tolerates a second `LOCK_EX` on a descriptor it already owns, but this
    /// method's scoped `release()` does not: a second holder's `defer` would drop
    /// the lock while the first still believes it holds it. Because the lock is
    /// owned by the *file description*, that applies to two threads of one
    /// process just as much as to nesting on one thread — they share this
    /// descriptor, so both would sail through `acquire()`.
    ///
    /// Both are prevented structurally rather than detected: every mutation
    /// enters through `Archive.withState`, which takes the non-recursive
    /// `writerLock` first. That is what admits exactly one in-process writer at a
    /// time, which is the precondition this type is written against (before 52
    /// the same job was done by `Archive.lock`, taken in the same position).
    /// `Archive.create` is the one place that had to be written around this
    /// explicitly; see its comment.
    ///
    /// - Parameter limit: How long to wait for competing processes, over both
    ///   locks together; `timeout` if `nil`.
    /// - Throws: `ArchiveError.archiveBusy` if another process still holds the
    ///   lock after that — carrying its pid where the lockfile records one,
    ///   so the app can say *"another process is writing this archive"* rather
    ///   than surfacing a generic failure.
    func withLock<T>(waitingUpTo limit: TimeInterval? = nil, _ body: () throws -> T) throws -> T {
        try acquire(waitingUpTo: limit ?? timeout)
        defer { release() }
        return try body()
    }

    /// Polling rather than a blocking `flock(LOCK_EX)`: a blocking call has no
    /// portable timeout (interrupting it needs a signal), and fork (d) requires
    /// giving up rather than hanging. Uncontended acquisition costs three
    /// non-blocking syscalls — the poll only happens when there is a competitor.
    private func acquire(waitingUpTo limit: TimeInterval) throws {
        let deadline = Date().addingTimeInterval(limit)
        // Counted only once we have actually failed an attempt, and released on
        // every exit — acquired *or* thrown. An uncontended acquisition never
        // touches it, so `isContended` means what it says.
        var counted = false
        defer { if counted { waiting.withLock { $0 -= 1 } } }
        func noteWaiting() {
            guard !counted else { return }
            waiting.withLock { $0 += 1 }
            counted = true
        }

        if try waitForTurn(until: deadline, noteWaiting: noteWaiting) {
            defer { _ = flock(nextDescriptor, LOCK_UN) }
            var backoff = Backoff()
            while try !tryLock(descriptor) {
                noteWaiting()
                try backoff.pause(until: deadline, orThrow: busy)
            }
        }
        recordHolder()
    }

    /// Waits to be next in line. Returns `true` holding `next`, with `lock` still
    /// to wait for; or `false` holding `lock` itself, having gone ahead of a waiter
    /// that isn't taking its turn.
    ///
    /// **"Isn't taking its turn" is read off `lock`, not off how long we waited.**
    /// A plain limit on waiting for `next` was prototyped and brings the starvation
    /// back: when writes are long, waiters pass the limit while the line is moving.
    private func waitForTurn(until deadline: Date, noteWaiting: () -> Void) throws -> Bool {
        var backoff = Backoff()
        var freeLooks = 0
        while try !tryLock(nextDescriptor) {
            noteWaiting()
            if try tryLock(descriptor) {
                freeLooks += 1
                if freeLooks >= Self.freeLooksBeforeSkipping { return false }
                release()
            } else {
                freeLooks = 0
            }
            try backoff.pause(until: deadline, orThrow: busy)
        }
        return true
    }

    /// One non-blocking attempt; `false` means someone else has it.
    private func tryLock(_ descriptor: Int32) throws -> Bool {
        if flock(descriptor, LOCK_EX | LOCK_NB) == 0 { return true }
        let code = errno
        guard code == EWOULDBLOCK || code == EINTR else {
            throw ArchiveError.lockUnavailable(
                url, underlying: String(cString: strerror(code)))
        }
        return false
    }

    private func busy() -> ArchiveError {
        .archiveBusy(archiveRoot, holderPID: holderPID())
    }

    /// The pause between looks. Capped low so whoever is next takes a freed
    /// lock promptly: until they do, nobody is writing. 10ms costs nothing
    /// measurable in syscalls.
    private struct Backoff {
        private var microseconds: UInt32 = 2_000

        mutating func pause(until deadline: Date, orThrow error: () -> ArchiveError) throws {
            guard Date() < deadline else { throw error() }
            usleep(microseconds)
            microseconds = min(microseconds * 2, 10_000)
        }
    }

    private func release() {
        _ = flock(descriptor, LOCK_UN)
    }

    /// Stamps our pid into the lockfile so a *blocked* process can name the
    /// holder. Best-effort and purely diagnostic — the lock itself is `flock`'s,
    /// never this content, so a failed write costs a better error message and
    /// nothing else.
    private func recordHolder() {
        let stamp = Array("\(getpid())\n".utf8)
        _ = ftruncate(descriptor, 0)
        _ = lseek(descriptor, 0, SEEK_SET)
        _ = stamp.withUnsafeBufferPointer { write(descriptor, $0.baseAddress, $0.count) }
    }

    /// The pid recorded by whoever holds the lock, if it is readable and parses.
    /// `nil` is a normal answer (a lockfile from an older build, a truncated
    /// write), which is why `archiveBusy` carries an optional.
    private func holderPID() -> Int32? {
        guard let data = try? Data(contentsOf: url),
            let text = String(data: data, encoding: .utf8)
        else { return nil }
        return Int32(text.trimmingCharacters(in: .whitespacesAndNewlines))
    }
}
