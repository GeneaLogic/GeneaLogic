import Foundation

/// What the app can ask of `CommandLineToolInstaller.xpc` (slice 104).
///
/// The helper is there because the app is sandboxed, so it can neither write to
/// `/usr/local/bin` nor ask for the rights to. The helper isn't, so **this takes no input**:
/// whatever reaches it can only have it link the `genea` of the app it is in.
@objc nonisolated protocol CommandLineToolInstalling {
    /// Asks for an administrator's password, then makes the link.
    ///
    /// Replies with 0, or with an AppleScript error number and what went wrong.
    func installCommandLineTool(reply: @escaping @Sendable (Int, String?) -> Void)
}

nonisolated enum CommandLineToolInstallerService {
    static let name = "app.genealogic.GeneaLogic.CommandLineToolInstaller"
    /// AppleScript's, for a password prompt that was cancelled.
    static let cancelled = -128
    static let failed = -1
}
