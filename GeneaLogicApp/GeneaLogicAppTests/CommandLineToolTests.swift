import Foundation
import Testing

@testable import GeneaLogicApp

/// Slice 104 — *Install Command Line Tool…*: what is there now, the command that makes the
/// link, and what the user is told. The password prompt and the helper are the hand-test's.
@MainActor
@Suite struct CommandLineToolTests {

    // MARK: - What is there

    @Test func nothingIsThere() throws {
        let link = try makeLink()
        #expect(link.existing == .nothing)
        #expect(CommandLineToolAlert.before(link).action == .install)
    }

    @Test func thisAppsLinkIsInstalled() throws {
        let link = try makeLink()
        try point(link, at: link.tool)
        #expect(link.existing == .thisApp)
        #expect(CommandLineToolAlert.before(link) == .installed(link))
    }

    @Test func aLinkToAnotherCopyCanBeReplaced() throws {
        let link = try makeLink()
        let other = try makeLink().tool
        try point(link, at: other)
        #expect(link.existing == .link(to: other.path))
        let alert = CommandLineToolAlert.before(link)
        #expect(alert.action == .replace(losesFile: false))
        #expect(alert.message.contains(other.path))
    }

    /// The app it led to has moved or been deleted.
    @Test func aBrokenLinkCanBeReplaced() throws {
        let link = try makeLink()
        try point(link, at: URL(filePath: "/nowhere/GeneaLogic.app/Contents/Helpers/genea"))
        #expect(CommandLineToolAlert.before(link).action == .replace(losesFile: false))
    }

    @Test func aFileIsReplacedOnlyWithAWarning() throws {
        let link = try makeLink()
        try folder(of: link)
        try Data("mine".utf8).write(to: link.link)
        #expect(link.existing == .file)
        #expect(CommandLineToolAlert.before(link).action == .replace(losesFile: true))
    }

    @Test func aFolderIsNeverReplaced() throws {
        let link = try makeLink()
        try FileManager.default.createDirectory(
            at: link.link, withIntermediateDirectories: true)
        #expect(link.existing == .folder)
        #expect(CommandLineToolAlert.before(link).action == nil)
    }

    /// A disk image is a read-only volume, and so is the system's.
    @Test func anAppThatWontStayPutIsMovedFirst() throws {
        let link = CommandLineToolLink(
            app: URL(filePath: "/System/Applications/Calculator.app"), link: try makeLink().link)
        #expect(link.appWillNotStayPut)
        #expect(try !makeLink().appWillNotStayPut)
        let alert = CommandLineToolAlert.before(link)
        #expect(alert.action == nil)
        #expect(alert.title.contains("Applications"))
    }

    /// The link leads where this app was, and nothing is there now (`/code-review`).
    @Test func anAppMovedWhileOpenIsReopenedFirst() throws {
        let link = try makeLink()
        try point(link, at: link.tool)
        try FileManager.default.removeItem(at: link.app)
        #expect(link.existing == .link(to: link.tool.path))
        let alert = CommandLineToolAlert.before(link)
        #expect(alert.action == nil)
        #expect(alert.title.contains("open it again"))
    }

    // MARK: - The command

    @Test(arguments: ["GeneaLogic.app", "My Apps/GeneaLogic 2.app", #"O'Brien's "$HOME" \ é.app"#])
    func theCommandMakesTheLinkAndItsFolder(app: String) throws {
        let link = try makeLink(app: app)
        #expect(try sh(link.command) == 0)
        #expect(link.existing == .thisApp)
        #expect(try permissions(of: link.link.deletingLastPathComponent()) == 0o755)
    }

    @Test func aFolderThatExistsKeepsItsPermissions() throws {
        let link = try makeLink()
        try folder(of: link)
        let folder = link.link.deletingLastPathComponent()
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o700], ofItemAtPath: folder.path)
        #expect(try sh(link.command) == 0)
        #expect(link.existing == .thisApp)
        #expect(try permissions(of: folder) == 0o700)
    }

    @Test func theCommandReplacesALinkAndAFile() throws {
        let link = try makeLink()
        // To a folder, which `ln` would otherwise put the new link inside.
        try point(link, at: FileManager.default.temporaryDirectory)
        #expect(try sh(link.command) == 0)
        #expect(link.existing == .thisApp)

        try FileManager.default.removeItem(at: link.link)
        try Data("mine".utf8).write(to: link.link)
        #expect(try sh(link.command) == 0)
        #expect(link.existing == .thisApp)
    }

    @Test func theLinkGoesWhereEveryShellLooks() {
        let link = CommandLineToolLink(app: URL(filePath: "/Applications/GeneaLogic.app"))
        #expect(
            link.terminalCommand
                == "sudo /bin/mkdir -p -m 755 '/usr/local/bin' && sudo /bin/ln -sfh "
                + "'/Applications/GeneaLogic.app/Contents/Helpers/genea' '/usr/local/bin/genea'")
    }

    // MARK: - From the click to the last alert

    @Test func aLinkThatWasMadeIsConfirmed() async throws {
        let link = try makeLink()
        let question = CommandLineToolAlert.before(link)
        let shown = await run(link, answer: true) {
            try? point(link, at: link.tool)
            return .done
        }
        #expect(shown == [question, .installed(link)])
    }

    @Test func aCancelledPasswordPromptSaysNothing() async throws {
        let link = try makeLink()
        let shown = await run(link, answer: true) { .cancelled }
        #expect(shown.count == 1)
    }

    @Test func decliningMakesNoLink() async throws {
        let link = try makeLink()
        let shown = await run(link, answer: false) {
            Issue.record("The helper was asked.")
            return .done
        }
        #expect(shown.count == 1)
    }

    @Test func aFailureSaysWhyAndGivesTheCommand() async throws {
        let link = try makeLink()
        let shown = await run(link, answer: true) { .failed("The disk is full.") }
        #expect(shown.last?.command == link.terminalCommand)
        #expect(shown.last?.message.contains("The disk is full.") == true)
    }

    /// The command would make a link that leads nowhere, or one inside the folder.
    @Test func aFailureGivesNoCommandThatCouldNotWork() async throws {
        let moved = try makeLink()
        var shown = await run(moved, answer: true) {
            try? FileManager.default.removeItem(at: moved.app)
            return .failed("This copy of GeneaLogic has no genea.")
        }
        #expect(shown.count == 2 && shown.last?.command == nil)

        let blocked = try makeLink()
        shown = await run(blocked, answer: true) {
            try? FileManager.default.createDirectory(
                at: blocked.link, withIntermediateDirectories: true)
            return .failed("It is a folder.")
        }
        #expect(shown.count == 2 && shown.last?.command == nil)
    }

    /// The disk decides, not the helper's reply.
    @Test func aLinkThatIsNotThereIsAFailureWhateverTheHelperSays() async throws {
        let link = try makeLink()
        let shown = await run(link, answer: true) { .done }
        #expect(shown.last?.command == link.terminalCommand)
    }

    /// The app these tests run in is a build like any other.
    @Test func theAppHasItsToolAndItsHelper() throws {
        let app = Bundle.main.bundleURL
        let tool = CommandLineToolLink(app: app).tool
        #expect(FileManager.default.isExecutableFile(atPath: tool.path))
        let helper = app.appending(path: "Contents/XPCServices/CommandLineToolInstaller.xpc")
        let bundle = try #require(Bundle(url: helper))
        #expect(bundle.bundleIdentifier == CommandLineToolInstallerService.name)
        // Without this it can't ask for a password (the hand-test).
        let service = bundle.object(forInfoDictionaryKey: "XPCService") as? [String: Any]
        #expect(service?["JoinExistingSession"] as? Bool == true)
    }

    // MARK: - Support

    private func run(
        _ link: CommandLineToolLink, answer: Bool,
        makeLink: @escaping () async -> CommandLineToolInstall.Outcome
    ) async -> [CommandLineToolAlert] {
        var shown: [CommandLineToolAlert] = []
        let install = CommandLineToolInstall(
            link: link,
            ask: {
                shown.append($0)
                return answer
            }, makeLink: makeLink)
        await install.run()
        return shown
    }

    /// An app with a `genea`, and a `bin/genea` to link it from, whose `bin` isn't there yet.
    private func makeLink(app: String = "GeneaLogic.app") throws -> CommandLineToolLink {
        let root = FileManager.default.temporaryDirectory
            .appending(path: "CommandLineToolTests-\(UUID().uuidString)")
        let link = CommandLineToolLink(
            app: root.appending(path: app), link: root.appending(path: "bin/genea"))
        try FileManager.default.createDirectory(
            at: link.tool.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data().write(to: link.tool)
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o755], ofItemAtPath: link.tool.path)
        return link
    }

    private func folder(of link: CommandLineToolLink) throws {
        try FileManager.default.createDirectory(
            at: link.link.deletingLastPathComponent(), withIntermediateDirectories: true)
    }

    private func point(_ link: CommandLineToolLink, at target: URL) throws {
        try folder(of: link)
        try FileManager.default.createSymbolicLink(
            atPath: link.link.path, withDestinationPath: target.path)
    }

    private func permissions(of url: URL) throws -> Int? {
        try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int
    }

    private func sh(_ command: String) throws -> Int32 {
        let shell = Process()
        shell.executableURL = URL(filePath: "/bin/sh")
        // A umask that would shut everyone else out of a folder it applied to.
        shell.arguments = ["-c", "umask 077; " + command]
        try shell.run()
        shell.waitUntilExit()
        return shell.terminationStatus
    }
}
