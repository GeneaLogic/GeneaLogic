import AppKit

/// Holds a quit until everything is saved (slice 97, #137).
///
/// **A quit must start from an event** (a menu, the Dock, a logout), not from a `Task` or a
/// `DispatchQueue.main` block. AppKit waits for the answer inside `terminate(_:)`, the main
/// queue doesn't re-enter, and so the writes being waited for could never land.
@MainActor
final class QuitCoordinator {
    static let shared = QuitCoordinator(pending: .shared, panel: QuitAlertPanel())

    private let pending: PendingWrites
    private let panel: any QuitPanel
    /// How long a quit may wait before it says why.
    private let grace: Duration

    init(pending: PendingWrites, panel: any QuitPanel, grace: Duration = .seconds(1)) {
        self.pending = pending
        self.panel = panel
        self.grace = grace
    }

    /// The answer to `applicationShouldTerminate`. `.terminateLater` is followed by one
    /// call to `reply`.
    func shouldTerminate(
        reply: @escaping @MainActor (Bool) -> Void
    ) -> NSApplication.TerminateReply {
        let errors = pending.errorCount
        pending.saveFieldEdits()
        guard pending.errorCount == errors else { return .terminateCancel }
        guard pending.isWriting else { return .terminateNow }
        Task {
            let isSaved = await everythingSaved(errorsBefore: errors)
            if !isSaved { pending.quitCalledOff() }
            reply(isSaved)
        }
        return .terminateLater
    }

    /// Waits until nothing is being written. `false` calls off the quit: the user said so,
    /// or a write failed, whose alert needs the app.
    private func everythingSaved(errorsBefore: Int) async -> Bool {
        while true {
            let deadline = ContinuousClock.now + grace
            while pending.isWriting, pending.errorCount == errorsBefore,
                ContinuousClock.now < deadline
            {
                try? await Task.sleep(for: .milliseconds(20))
            }
            guard pending.errorCount == errorsBefore else { return false }
            guard pending.isWriting else { return true }
            // `finishBeforeExit` has taken over, and nothing may ask any more.
            if pending.isExiting {
                try? await Task.sleep(for: .milliseconds(20))
                continue
            }

            switch await panel.ask({ self.content(errorsBefore: errorsBefore) }) {
            case .dontQuit: return false
            case .stopAdding: pending.stopAdding()
            case .over: break
            }
        }
    }

    /// What the panel says now; `nil` once there is nothing to wait for, or a write failed.
    private func content(errorsBefore: Int) -> QuitPanelContent? {
        guard pending.isWriting, pending.errorCount == errorsBefore else { return nil }
        if let adding = pending.adding {
            return QuitPanelContent(work: .adding(added: adding.added, total: adding.total))
        }
        return QuitPanelContent(
            work: .saving(isWaitingOnAnotherProcess: pending.isWaitingOnAnotherProcess))
    }

    /// The last chance, from `applicationWillTerminate`. A second quit while one is held
    /// (Quit in the Dock, say) ends the app **without asking the delegate**, so the writes
    /// are waited for here. The panel can't take a click by now, so an import is stopped
    /// after its current file rather than waited out.
    func finishBeforeExit(timeout: TimeInterval = 60) {
        guard pending.isWriting else { return }
        pending.isExiting = true
        pending.stopAdding()
        let deadline = Date(timeIntervalSinceNow: timeout)
        while pending.isWriting, Date.now < deadline {
            RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.05))
        }
    }
}
