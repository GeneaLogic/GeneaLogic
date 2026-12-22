import AppKit

/// What the panel over a held quit says (slice 97).
struct QuitPanelContent: Equatable {
    enum Work: Equatable {
        /// Files are being added: `added` of `total` so far.
        case adding(added: Int, total: Int)
        /// Any other write.
        case saving(isWaitingOnAnotherProcess: Bool)
    }

    let work: Work

    var title: String {
        switch work {
        case .adding: "GeneaLogic is still adding files."
        case .saving: "GeneaLogic is still saving your changes."
        }
    }

    var message: String {
        switch work {
        case .adding(let added, let total):
            "\(added) of \(total) added. GeneaLogic will quit when the rest are in."
        case .saving(isWaitingOnAnotherProcess: true):
            "Another process is using the archive. GeneaLogic will quit when your changes are saved."
        case .saving(isWaitingOnAnotherProcess: false):
            "It will quit when they’re saved."
        }
    }

    /// Only files can be left out: stopping any other write would lose an edit.
    var offersStop: Bool {
        if case .adding = work { true } else { false }
    }
}

/// How a held quit asks. `QuitCoordinator`'s tests answer in its place.
@MainActor
protocol QuitPanel {
    /// Shows `content()` and keeps it up to date, until the user answers, or until it
    /// returns `nil` or needs different buttons (`.over`).
    func ask(_ content: @escaping @MainActor () -> QuitPanelContent?) async -> QuitAnswer
}

enum QuitAnswer: Equatable { case dontQuit, stopAdding, over }

/// The panel, as an app-modal `NSAlert`: it speaks for every archive, including one whose
/// window has closed, so there is no window to hang a sheet on.
struct QuitAlertPanel: QuitPanel {
    private static let refreshInterval: TimeInterval = 0.1

    func ask(_ content: @escaping @MainActor () -> QuitPanelContent?) async -> QuitAnswer {
        await withCheckedContinuation { continuation in
            // **From the run loop, never from a main-queue block** (a `Task` is one). The
            // main queue doesn't re-enter, so a modal alert run inside a block of it stops
            // every other one, and the writes this is waiting for could never land.
            RunLoop.main.perform(inModes: [.common]) {
                MainActor.assumeIsolated { continuation.resume(returning: run(content)) }
            }
        }
    }

    private func run(_ content: @escaping @MainActor () -> QuitPanelContent?) -> QuitAnswer {
        guard let first = content() else { return .over }
        let alert = NSAlert()
        alert.messageText = first.title
        alert.informativeText = first.message
        if first.offersStop {
            // No key: Return would be a stray one that stops an import.
            alert.addButton(withTitle: "Stop Adding and Quit").keyEquivalent = ""
        }
        alert.addButton(withTitle: "Don’t Quit").keyEquivalent = "\u{1b}"

        let timer = Timer(timeInterval: Self.refreshInterval, repeats: true) { _ in
            MainActor.assumeIsolated {
                guard let now = content(), now.offersStop == first.offersStop else {
                    Self.dismiss(alert)
                    return
                }
                if alert.informativeText != now.message { alert.informativeText = now.message }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        defer { timer.invalidate() }

        // A quit can come from the Dock, with the app hidden or behind another.
        NSApp.unhideWithoutActivation()
        NSApp.activate()
        switch alert.runModal() {
        case .alertFirstButtonReturn: return first.offersStop ? .stopAdding : .dontQuit
        case .alertSecondButtonReturn: return .dontQuit
        default: return .over
        }
    }

    /// Ends the alert from outside its own event handling, where `stopModal` is only
    /// noticed at the next event; so one is posted.
    private static func dismiss(_ alert: NSAlert) {
        guard NSApp.modalWindow === alert.window else { return }
        NSApp.stopModal(withCode: .stop)
        if let event = NSEvent.otherEvent(
            with: .applicationDefined, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: 0, context: nil, subtype: 0, data1: 0, data2: 0)
        {
            NSApp.postEvent(event, atStart: false)
        }
    }
}
