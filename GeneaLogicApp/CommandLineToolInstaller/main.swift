import Foundation

/// The helper that links `genea` into `/usr/local/bin` (slice 104). It has no sandbox, and
/// does this one thing. See `CommandLineToolInstalling`.
final class CommandLineToolInstaller: NSObject, NSXPCListenerDelegate, CommandLineToolInstalling {
    func listener(
        _ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection
    ) -> Bool {
        connection.exportedInterface = NSXPCInterface(with: CommandLineToolInstalling.self)
        connection.exportedObject = self
        connection.resume()
        return true
    }

    func installCommandLineTool(reply: @escaping @Sendable (Int, String?) -> Void) {
        // NSAppleScript is for the main thread only.
        DispatchQueue.main.async {
            let (number, message) = MainActor.assumeIsolated { Self.install() }
            reply(number, message)
        }
    }

    @MainActor
    private static func install() -> (Int, String?) {
        // GeneaLogic.app/Contents/XPCServices/CommandLineToolInstaller.xpc
        let app = Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent()
        let link = CommandLineToolLink(app: app)
        // The app checked these too, and what is on disk may have changed since.
        guard FileManager.default.isExecutableFile(atPath: link.tool.path) else {
            return (CommandLineToolInstallerService.failed, "This copy of GeneaLogic has no genea.")
        }
        guard link.existing != .folder else {
            return (CommandLineToolInstallerService.failed, "\(link.link.path) is a folder.")
        }

        // Run here, not by `osascript`, whose name the password prompt would give.
        let source = """
            do shell script "\(escaped(link.command))" \
            with prompt "GeneaLogic wants to install the genea command line tool." \
            with administrator privileges
            """
        var error: NSDictionary?
        NSAppleScript(source: source)?.executeAndReturnError(&error)
        guard let error else { return (0, nil) }
        return (
            error[NSAppleScript.errorNumber] as? Int ?? CommandLineToolInstallerService.failed,
            error[NSAppleScript.errorMessage] as? String
        )
    }

    /// For the inside of an AppleScript string.
    private static func escaped(_ text: String) -> String {
        text.replacing(#"\"#, with: #"\\"#).replacing("\"", with: #"\""#)
    }
}

let installer = CommandLineToolInstaller()
let listener = NSXPCListener.service()
listener.delegate = installer
listener.resume()
