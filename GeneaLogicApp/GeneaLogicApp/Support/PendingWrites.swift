import Foundation
import Synchronization

/// Every archive with something still to save, so a quit can wait for it (slice 97).
///
/// App-wide rather than per window: a window that has closed can still have writes
/// landing, and nothing else keeps its model findable.
@MainActor
final class PendingWrites {
    static let shared = PendingWrites()

    /// The models of the open windows, whose fields may hold text not yet saved.
    private var open: [ArchiveModel] = []

    /// The models with writes in flight, their windows open or not.
    private(set) var writing: [ArchiveModel] = []

    /// Errors raised by any model, ever. A quit compares it with what it was: one more
    /// means something wasn't saved.
    private(set) var errorCount = 0

    /// The app is on its way out (`QuitCoordinator.finishBeforeExit`), so nothing may ask
    /// the user anything: an alert couldn't be answered, and would hold up the exit.
    var isExiting = false

    /// The models whose imports a quit has stopped.
    private var stopped: [ArchiveModel] = []

    /// Shows an error that has no window to appear in. Tests replace it.
    var presentWithoutWindow: (WindowlessError) -> Void = { $0.present() }

    var isWriting: Bool { !writing.isEmpty }

    var isWaitingOnAnotherProcess: Bool { writing.contains(where: \.isWaitingOnAnotherProcess) }

    func windowOpened(_ model: ArchiveModel) {
        if !open.contains(where: { $0 === model }) { open.append(model) }
    }

    func windowClosed(_ model: ArchiveModel) { open.removeAll { $0 === model } }

    func began(_ model: ArchiveModel) {
        if !writing.contains(where: { $0 === model }) { writing.append(model) }
    }

    func settled(_ model: ArchiveModel) { writing.removeAll { $0 === model } }

    func errorRaised() { errorCount += 1 }

    func report(_ error: WindowlessError) {
        if !isExiting { presentWithoutWindow(error) }
    }

    /// Saves the text in any field the user hasn't left: a quit ends no field's focus.
    func saveFieldEdits() {
        for model in open { model.saveFieldEdits() }
    }

    // MARK: - Batches of files

    /// How far the batches a quit may stop have got, or `nil` when there are none.
    var adding: (added: Int, total: Int)? {
        let batches = stoppableBatches
        guard !batches.isEmpty else { return nil }
        return (batches.reduce(0) { $0 + $1.added }, batches.reduce(0) { $0 + $1.total })
    }

    /// Ends every import and attach after the file it is on. Edits queued behind them
    /// are still written.
    func stopAdding() {
        for model in writing where model.fileBatches.contains(where: { !$0.isStopped }) {
            stopped.append(model)
        }
        for batch in stoppableBatches { batch.stop() }
    }

    /// The app is staying open after all, so what `stopAdding` left out has to be said.
    func quitCalledOff() {
        for model in stopped { Task { await model.reportFilesLeftOut() } }
        stopped = []
    }

    private var stoppableBatches: [FileBatch] {
        writing.flatMap(\.fileBatches).filter { !$0.isStopped }
    }
}

/// An import or attach in progress: how many files are in, and whether to go on. Written
/// on the write queue, read on the main actor.
///
/// **A scan has none**, so it is never stopped: its pages exist nowhere else, and an app
/// that is quitting can't offer them back.
nonisolated final class FileBatch: Sendable {
    let total: Int
    private let state = Mutex((added: 0, isStopped: false))
    /// `ArchiveModel.afterEachFile`.
    private let afterEachFile: (@Sendable (Int) -> Void)?

    init(total: Int, afterEachFile: (@Sendable (Int) -> Void)? = nil) {
        self.total = total
        self.afterEachFile = afterEachFile
    }

    var added: Int { state.withLock { $0.added } }
    var isStopped: Bool { state.withLock { $0.isStopped } }

    func fileAdded() {
        let added = state.withLock {
            $0.added += 1
            return $0.added
        }
        afterEachFile?(added)
    }
    func stop() { state.withLock { $0.isStopped = true } }

    /// The outcome of a file left out because the batch was stopped. Not a failure: the
    /// user asked for it, and hears of it only if the app doesn't quit after all.
    struct Stopped: Error {}
}
