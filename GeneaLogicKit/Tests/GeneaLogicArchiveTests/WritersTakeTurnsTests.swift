import Foundation
import GeneaLogicModel
import Testing

@testable import GeneaLogicArchive

#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// Slice 96 — a writer that keeps coming back queues behind one that is waiting.
///
/// The competitors are second descriptors on the same lockfiles, which contend
/// exactly as another process does (`ArchiveLock`). `ConcurrentWriterTests` in the
/// CLI package has the real processes.
@Suite struct WritersTakeTurnsTests {

    /// The import's shape: free the lock and ask for it straight back. Whoever was
    /// waiting has to go first.
    ///
    /// The order is forced — the loop's writer comes back only once the waiter is
    /// known to be next in line — so this can't be marginal the way 52's deleted
    /// test was. It holds with a stopped process still in the line too, once it has
    /// been passed over (`/code-review`).
    @Test(arguments: [false, true])
    func aWriterComingStraightBackGoesAfterTheOneWaiting(behindAStuckOne: Bool) throws {
        let root = TestSupport.makeTempDirectory()
        let archive = try Archive.create(at: root)
        archive.lockTimeout = 60
        let looping = try ArchiveLock(at: ArchiveLayout.lockURL(in: root), archiveRoot: root)
        looping.timeout = 60
        let stuck = try RawLock(ArchiveLayout.nextWriterURL(in: root))
        if behindAStuckOne { #expect(stuck.take()) }
        let finished = DispatchSemaphore(value: 0)

        try looping.withLock {
            inBackground {
                _ = try? archive.addArtifact(.sample(title: "Waiting"))
                finished.signal()
            }
            let next = try RawLock(ArchiveLayout.nextWriterURL(in: root))
            try waitUntil { next.isHeldElsewhere && archive.isWaitingForAnotherProcess }
        }
        try looping.withLock {
            #expect(archive.artifacts().map(\.title) == ["Waiting"])
        }
        finished.wait()
        stuck.free()
    }

    /// A waiter stopped with ⌃Z keeps `next`, and nobody is writing.
    @Test func aWaiterThatNeverTakesItsTurnIsPassedOver() throws {
        let root = TestSupport.makeTempDirectory()
        let archive = try Archive.create(at: root)
        archive.lockTimeout = 60
        let stuck = try RawLock(ArchiveLayout.nextWriterURL(in: root))
        #expect(stuck.take())

        let started = ContinuousClock.now
        try archive.addArtifact(.sample(title: "Went ahead"))
        let cost = ContinuousClock.now - started

        #expect(archive.artifacts().count == 1)
        #expect(cost > .milliseconds(200), "went ahead after only \(cost)")
        #expect(cost < .seconds(30), "waited \(cost), as if the line were moving")
        // And only once: the line it is still holding is no longer the line.
        #expect(try !RawLock(ArchiveLayout.nextWriterURL(in: root)).isHeldElsewhere)
        stuck.free()
    }

    /// The one passed over may be only slow, not stopped. It gets back in line
    /// rather than waiting on a file nobody else looks at.
    @Test func aWriterThatWasPassedOverGetsBackInLine() throws {
        let root = TestSupport.makeTempDirectory()
        let archive = try Archive.create(at: root)
        archive.lockTimeout = 60
        let nextURL = ArchiveLayout.nextWriterURL(in: root)
        let writing = try RawLock(ArchiveLayout.lockURL(in: root))
        #expect(writing.take())
        let finished = DispatchSemaphore(value: 0)
        inBackground {
            _ = try? archive.addArtifact(.sample(title: "Passed over"))
            finished.signal()
        }
        let first = try RawLock(nextURL)
        try waitUntil { first.isHeldElsewhere }

        try FileManager.default.removeItem(at: nextURL)
        let second = try RawLock(nextURL)
        try waitUntil { second.isHeldElsewhere }

        writing.free()
        finished.wait()
        #expect(archive.artifacts().count == 1)
    }

    /// `next` only orders writers, so an unusable one can't lock anyone out: say,
    /// one created by `sudo genea`.
    @Test func anUnusableNextFileStopsNobody() throws {
        let root = TestSupport.makeTempDirectory()
        _ = try Archive.create(at: root)
        let nextURL = ArchiveLayout.nextWriterURL(in: root)
        try? FileManager.default.removeItem(at: nextURL)
        // A directory: refused whoever runs the tests, where a file's mode isn't
        // for root (the Linux container).
        try FileManager.default.createDirectory(at: nextURL, withIntermediateDirectories: false)

        let archive = try Archive.open(at: root)
        try archive.addArtifact(.sample(title: "No line"))
        #expect(archive.artifacts().count == 1)
    }

    /// A limit that runs out during those 250 ms doesn't fail a write to an archive
    /// nobody is writing.
    @Test func passingOverAStuckWaiterIsNotCutShortByTheLimit() throws {
        let root = TestSupport.makeTempDirectory()
        let archive = try Archive.create(at: root)
        archive.lockTimeout = 0.05
        let stuck = try RawLock(ArchiveLayout.nextWriterURL(in: root))
        #expect(stuck.take())

        try archive.addArtifact(.sample(title: "Went ahead"))
        #expect(archive.artifacts().count == 1)
        stuck.free()
    }

    /// The other half of that rule: while someone is writing, the line is moving,
    /// and a long wait for `next` is no reason to jump it.
    @Test func aWriterWaitsItsTurnHoweverLongTheWriteTakes() throws {
        let root = TestSupport.makeTempDirectory()
        let archive = try Archive.create(at: root)
        archive.lockTimeout = 60
        let writing = try RawLock(ArchiveLayout.lockURL(in: root))
        let ahead = try RawLock(ArchiveLayout.nextWriterURL(in: root))
        #expect(writing.take())
        #expect(ahead.take())
        let finished = DispatchSemaphore(value: 0)
        inBackground {
            _ = try? archive.addArtifact(.sample(title: "Third in line"))
            finished.signal()
        }

        // Well past the 250 ms that would pass over a stuck waiter.
        Thread.sleep(forTimeInterval: 0.6)
        writing.free()
        // The one ahead looks every 10 ms, like any live waiter. The third writer's
        // own looks hold the lock for an instant, so it may need more than one.
        try waitUntil { writing.take() }
        #expect(archive.artifacts().isEmpty)

        ahead.free()
        writing.free()
        finished.wait()
        #expect(archive.artifacts().count == 1)
    }

    /// Blocked on either lock, the app's "waiting for another process" bar is true.
    @Test func waitingOnEitherLockCountsAsWaiting() throws {
        let root = TestSupport.makeTempDirectory()
        let archive = try Archive.create(at: root)
        archive.lockTimeout = 60
        let writing = try RawLock(ArchiveLayout.lockURL(in: root))
        let ahead = try RawLock(ArchiveLayout.nextWriterURL(in: root))
        #expect(writing.take())
        #expect(ahead.take())
        #expect(!archive.isWaitingForAnotherProcess)
        let finished = DispatchSemaphore(value: 0)
        inBackground {
            _ = try? archive.addArtifact(.sample(title: "Blocked twice"))
            finished.signal()
        }

        try waitUntil { archive.isWaitingForAnotherProcess }
        ahead.free()
        try waitUntil { ahead.isHeldElsewhere }
        #expect(archive.isWaitingForAnotherProcess)

        writing.free()
        finished.wait()
        #expect(!archive.isWaitingForAnotherProcess)
    }

    /// Two waits, one limit: 1.5 s of it goes on `next`, and `lock` gets the rest.
    @Test func theTimeoutCoversBothWaits() throws {
        let root = TestSupport.makeTempDirectory()
        let archive = try Archive.create(at: root)
        archive.lockTimeout = 2
        let writing = try RawLock(ArchiveLayout.lockURL(in: root))
        #expect(writing.take())
        let nextURL = ArchiveLayout.nextWriterURL(in: root)
        let held = DispatchSemaphore(value: 0)
        inBackground {
            let ahead = try? RawLock(nextURL)
            _ = ahead?.take()
            held.signal()
            Thread.sleep(forTimeInterval: 1.5)
            ahead?.free()
        }
        held.wait()

        let started = ContinuousClock.now
        #expect(throws: ArchiveError.self) {
            try archive.addArtifact(.sample(title: "Too late"))
        }
        let cost = ContinuousClock.now - started
        #expect(cost < .seconds(3), "waited \(cost) of a 2 s limit")
    }

    /// `waitingUpTo:` is the call's own: it outlasts the ordinary limit, and
    /// changes it for nobody else.
    @Test func aCallCanWaitLongerThanTheRest() throws {
        let root = TestSupport.makeTempDirectory()
        let archive = try Archive.create(at: root)
        archive.lockTimeout = 0.1
        let source = try TestSupport.makeSourceFile()
        let writing = try RawLock(ArchiveLayout.lockURL(in: root))

        #expect(writing.take())
        let finished = DispatchSemaphore(value: 0)
        inBackground {
            if let artifact = try? archive.addArtifact(.sample(title: "Patient"), waitingUpTo: 60) {
                _ = try? archive.attachFile(
                    copyingFrom: source, to: artifact.uid, role: .accessCopy, waitingUpTo: 60)
            }
            finished.signal()
        }
        Thread.sleep(forTimeInterval: 0.5)
        writing.free()
        finished.wait()
        #expect(archive.artifacts().first?.title == "Patient")
        #expect(try archive.verifyIntegrity().isClean)

        try waitUntil { writing.take() }
        #expect(throws: ArchiveError.self) {
            try archive.addArtifact(.sample(title: "Impatient"))
        }
        writing.free()
    }

    // MARK: - Helpers

    /// One lockfile, locked directly: what another process holding just that one
    /// looks like. Freed when it goes away.
    private final class RawLock {
        private let descriptor: Int32

        init(_ url: URL) throws {
            descriptor = url.path.withCString { open($0, O_RDWR | O_CREAT, 0o644) }
            try #require(descriptor >= 0)
        }

        deinit { close(descriptor) }

        func take() -> Bool { flock(descriptor, LOCK_EX | LOCK_NB) == 0 }
        func free() { _ = flock(descriptor, LOCK_UN) }

        /// Only for a lock this object doesn't hold itself.
        var isHeldElsewhere: Bool {
            guard take() else { return true }
            free()
            return false
        }
    }

    /// A thread of its own: with the whole suite running, a block on the global queue
    /// was measured waiting 32 s to start.
    private func inBackground(_ body: @escaping @Sendable () -> Void) {
        Thread.detachNewThread(body)
    }

    private func waitUntil(_ condition: () -> Bool) throws {
        let deadline = ContinuousClock.now + .seconds(30)
        while !condition() {
            try #require(ContinuousClock.now < deadline, "never happened")
            usleep(1_000)
        }
    }
}
