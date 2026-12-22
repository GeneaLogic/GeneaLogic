import AppKit

/// A write's failure, when the window it would have appeared in has closed (slice 97).
struct WindowlessError {
    let archiveName: String
    let message: String
    /// Scans a refused write kept, which only this alert can offer (slice 67).
    let keptScans: [URL]

    func present() {
        // From the run loop, for `QuitAlertPanel`'s reason: other archives' writes go on
        // landing behind the alert.
        RunLoop.main.perform(inModes: [.common]) {
            MainActor.assumeIsolated {
                let alert = NSAlert()
                alert.messageText = "Not everything was saved in “\(archiveName)”."
                alert.informativeText = message
                alert.addButton(withTitle: "OK")
                if !keptScans.isEmpty { alert.addButton(withTitle: "Show in Finder") }
                NSApp.activate()
                if alert.runModal() == .alertSecondButtonReturn {
                    NSWorkspace.shared.activateFileViewerSelecting(keptScans)
                }
            }
        }
    }
}
