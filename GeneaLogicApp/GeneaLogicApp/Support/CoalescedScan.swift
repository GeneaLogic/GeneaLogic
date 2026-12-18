import Foundation
import Observation

/// A background scan of the archive whose answer Review shows: **one at a time, and a
/// request during one runs it once more** (slice 94). The names lane's matching and the
/// duplicates sweep are both one of these.
///
/// - Requests made before the scan takes its snapshot share it, so everything one
///   main-actor turn changes costs one scan.
/// - An answer overtaken by a request is **applied, then the scan runs again**. Discarding
///   it starved the lane: edits faster than a sweep left no answer ever shown (#111).
///   So `apply` must check the answer against the archive as it is now, not as it was when
///   the scan read it, and is told when it was overtaken: such an answer may lack a row
///   that an undo has since made valid again.
/// - Nothing is cancelled to start another. The engine's scoring doesn't check for
///   cancellation, so a replaced scan would run to its end beside its replacement.
@MainActor
@Observable
final class CoalescedScan<Answer: Sendable> {
    /// Whether a scan is running, or about to.
    private(set) var isRunning = false

    /// Whether any scan has answered: "nothing found" and "not looked yet" differ.
    private(set) var hasAnswered = false

    /// How many scans have started, for the tests.
    @ObservationIgnored private(set) var started = 0

    /// The scan under way, `nil` between scans.
    @ObservationIgnored private(set) var task: Task<Void, Never>?

    /// Whether the running scan may have read the archive, so a request needs another.
    @ObservationIgnored private var hasTakenSnapshot = false
    @ObservationIgnored private var isRequestedAgain = false

    @ObservationIgnored private let scan: @MainActor () async -> Answer?
    @ObservationIgnored private let apply: @MainActor (Answer, _ overtaken: Bool) -> Void

    /// - Parameters:
    ///   - scan: Reads the archive and scores it, the slow part off the main actor. `nil`
    ///     when there is nothing left to scan, which ends it.
    ///   - apply: Shows an answer, and is told if a request overtook it.
    init(
        scan: @escaping @MainActor () async -> Answer?,
        apply: @escaping @MainActor (Answer, _ overtaken: Bool) -> Void
    ) {
        self.scan = scan
        self.apply = apply
    }

    func request() {
        guard task == nil else {
            if hasTakenSnapshot { isRequestedAgain = true }
            return
        }
        isRunning = true
        task = Task {
            repeat {
                isRequestedAgain = false
                hasTakenSnapshot = true
                started += 1
                let answer = await scan()
                // Cancelled: `cancel()` has reset the state, perhaps for a newer task.
                guard !Task.isCancelled else { return }
                guard let answer else { break }
                hasAnswered = true
                apply(answer, isRequestedAgain)
            } while isRequestedAgain
            hasTakenSnapshot = false
            isRequestedAgain = false
            task = nil
            isRunning = false
        }
    }

    /// Forgets the running scan, for an archive that has gone.
    func cancel() {
        task?.cancel()
        task = nil
        hasTakenSnapshot = false
        isRequestedAgain = false
        isRunning = false
    }
}
