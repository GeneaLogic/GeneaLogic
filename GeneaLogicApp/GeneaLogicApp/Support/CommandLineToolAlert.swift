import AppKit

/// What *Install Command Line Tool…* says, before and after (slice 104).
struct CommandLineToolAlert: Equatable {
    enum Action: Equatable {
        case install
        /// `losesFile` when what goes is a file, which can't be got back, and not a link.
        case replace(losesFile: Bool)
    }

    var title: String
    var message: String
    /// What the alert offers to do; `nil` for one that only tells.
    var action: Action?
    /// To run in Terminal instead, when the app couldn't.
    var command: String?

    static func before(_ link: CommandLineToolLink) -> Self {
        let path = link.link.path
        let replacing = "Installing replaces it with a link to this copy of GeneaLogic."
        // Ahead of the place: a link that already leads to a disk image will break too.
        if link.appWillNotStayPut {
            return Self(
                title: "Move GeneaLogic to the Applications folder first.",
                message: """
                    The command line tool is inside the app, and this copy is on a disk that \
                    won’t stay connected. Move GeneaLogic, open it from there, and try again.
                    """)
        }
        guard link.toolIsThere else { return moved }
        switch link.existing {
        case .nothing:
            return Self(
                title: "Install the genea command line tool?",
                message: """
                    It works with your archives from Terminal and scripts, and it updates with \
                    GeneaLogic. macOS will ask for an administrator’s password to add it at \
                    \(path).
                    """,
                action: .install)
        case .thisApp:
            return installed(link)
        case .link(let target):
            return Self(
                title: "Replace the genea that’s already installed?",
                message: """
                    \(path) leads to \(target). \(replacing) macOS will ask for an \
                    administrator’s password.
                    """,
                action: .replace(losesFile: false))
        case .file:
            return Self(
                title: "Replace the genea that’s already installed?",
                message: """
                    \(path) is a file that GeneaLogic didn’t put there. \(replacing) You can’t \
                    undo this. macOS will ask for an administrator’s password.
                    """,
                action: .replace(losesFile: true))
        case .folder:
            return folder(link)
        }
    }

    private static let moved = Self(
        title: "Quit GeneaLogic and open it again first.",
        message: """
            GeneaLogic was moved while it was open, so it can’t tell where its command line \
            tool is now.
            """)

    private static func folder(_ link: CommandLineToolLink) -> Self {
        Self(
            title: "The command line tool can’t be installed.",
            message: """
                There is a folder at \(link.link.path). Move it somewhere else, and try again.
                """)
    }

    static func installed(_ link: CommandLineToolLink) -> Self {
        Self(
            title: "The genea command line tool is installed.",
            message: """
                To see what it can do, type “genea --help” in Terminal. It updates with \
                GeneaLogic.
                """)
    }

    static func failed(_ link: CommandLineToolLink, reason: String?) -> Self {
        // The command would do what the helper wouldn't, and make a link that doesn't work.
        guard link.toolIsThere else { return moved }
        guard link.existing != .folder else { return folder(link) }
        let instead = "An administrator can install it by running this command in Terminal:"
        return Self(
            title: "The command line tool couldn’t be installed.",
            message: [reason, instead].compactMap(\.self).joined(separator: "\n\n"),
            command: link.terminalCommand)
    }

    // MARK: - Showing it

    /// Whether the user went ahead with `action`.
    @MainActor
    func ask() async -> Bool {
        await withCheckedContinuation { continuation in
            // From the run loop, for `QuitAlertPanel`'s reason: writes go on landing behind it.
            RunLoop.main.perform(inModes: [.common]) {
                MainActor.assumeIsolated { continuation.resume(returning: run()) }
            }
        }
    }

    @MainActor
    private func run() -> Bool {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        switch action {
        case .install:
            alert.addButton(withTitle: "Install")
            alert.addButton(withTitle: "Cancel")
        case .replace(let losesFile):
            let replace = alert.addButton(withTitle: "Replace")
            if losesFile {
                replace.hasDestructiveAction = true
                replace.keyEquivalent = ""
            }
            alert.addButton(withTitle: "Cancel")
        case nil where command != nil:
            alert.addButton(withTitle: "Copy Command")
            alert.addButton(withTitle: "Cancel")
        case nil:
            alert.addButton(withTitle: "OK")
        }
        if let command { alert.accessoryView = Self.commandField(command) }

        NSApp.activate()
        let wentAhead = alert.runModal() == .alertFirstButtonReturn
        if wentAhead, let command {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(command, forType: .string)
        }
        return wentAhead && action != nil
    }

    @MainActor
    private static func commandField(_ command: String) -> NSView {
        let field = NSTextField(wrappingLabelWithString: command)
        field.font = .monospacedSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
        field.isSelectable = true
        // A path has few places to break.
        field.lineBreakMode = .byCharWrapping
        field.setAccessibilityLabel("Command")
        let width: CGFloat = 260
        field.preferredMaxLayoutWidth = width
        field.frame = NSRect(
            origin: .zero, size: NSSize(width: width, height: field.intrinsicContentSize.height))
        return field
    }
}
