import Foundation

/// *Install Command Line Tool…*, from the click to the last alert (slice 104).
@MainActor
final class CommandLineToolInstall {
    static let shared = CommandLineToolInstall()

    /// What the helper replied.
    nonisolated enum Outcome: Equatable, Sendable {
        case done
        case cancelled
        case failed(String?)
    }

    private let link: CommandLineToolLink
    private let ask: (CommandLineToolAlert) async -> Bool
    private let makeLink: () async -> Outcome
    /// The password prompt belongs to another process, so the menu still works behind it.
    private var isRunning = false

    private convenience init() {
        self.init(
            link: CommandLineToolLink(app: Bundle.main.bundleURL),
            ask: { await $0.ask() }, makeLink: { await Self.makeLinkThroughHelper() })
    }

    init(
        link: CommandLineToolLink, ask: @escaping (CommandLineToolAlert) async -> Bool,
        makeLink: @escaping () async -> Outcome
    ) {
        self.link = link
        self.ask = ask
        self.makeLink = makeLink
    }

    func run() async {
        guard !isRunning else { return }
        isRunning = true
        defer { isRunning = false }

        guard await ask(.before(link)) else { return }
        let outcome = await makeLink()
        if outcome == .cancelled { return }
        // What is on disk decides, not the reply.
        if link.existing == .thisApp {
            _ = await ask(.installed(link))
        } else {
            var reason: String?
            if case .failed(let message) = outcome { reason = message }
            _ = await ask(.failed(link, reason: reason))
        }
    }

    @concurrent
    private nonisolated static func makeLinkThroughHelper() async -> Outcome {
        let connection = NSXPCConnection(serviceName: CommandLineToolInstallerService.name)
        connection.remoteObjectInterface = NSXPCInterface(with: CommandLineToolInstalling.self)
        connection.resume()
        defer { connection.invalidate() }
        // No timeout: it waits for someone to type a password. One of the two always comes,
        // and only one, also when the helper dies.
        return await withCheckedContinuation { continuation in
            let helper = connection.remoteObjectProxyWithErrorHandler { error in
                continuation.resume(returning: .failed(error.localizedDescription))
            }
            guard let helper = helper as? any CommandLineToolInstalling else {
                return continuation.resume(returning: .failed(nil))
            }
            helper.installCommandLineTool { number, message in
                switch number {
                case 0: continuation.resume(returning: .done)
                case CommandLineToolInstallerService.cancelled:
                    continuation.resume(returning: .cancelled)
                default: continuation.resume(returning: .failed(message))
                }
            }
        }
    }
}
