import Foundation
import Observation
import Sparkle

/// The app's updater: Sparkle, and what the menu and Settings show of it (slice 105).
///
/// **Only a build `scripts/version.sh` stamped has one.** A development build is `0.0.0 (0)`,
/// so it would offer to replace itself with whatever was released last. And the UI tests
/// must not have a question from Sparkle on top of the window they audit.
@Observable
final class AppUpdater {
    static let shared: AppUpdater = {
        guard isOn(version: .current, isUITest: UITestLaunch.isActive) else {
            return AppUpdater(updater: nil)
        }
        // Its `startUpdater` puts up an alert when the app is misconfigured, where
        // `SPUUpdater`'s only throws.
        let controller = SPUStandardUpdaterController(
            startingUpdater: false, updaterDelegate: nil, userDriverDelegate: nil)
        return AppUpdater(updater: controller.updater) { controller.startUpdater() }
    }()

    static func isOn(version: BuildVersion?, isUITest: Bool) -> Bool {
        version != nil && !isUITest
    }

    /// `nil` in a build that doesn't update itself.
    @ObservationIgnored private let updater: SPUUpdater?
    @ObservationIgnored private let startUpdater: () -> Void
    @ObservationIgnored private var observations: [NSKeyValueObservation] = []

    /// False while a check is already going.
    private(set) var canCheck = false
    private(set) var checksAutomatically = false
    private(set) var installsAutomatically = false
    /// Installing needs the checks, so this is false while they are off.
    private(set) var canInstallAutomatically = false

    var isOn: Bool { updater != nil }

    init(updater: SPUUpdater?, startUpdater: @escaping () -> Void = {}) {
        self.updater = updater
        self.startUpdater = startUpdater
        guard let updater else { return }
        // Sparkle keeps the settings, and changes them itself: when its question is
        // answered, and from a checkbox in its update window.
        observations = [
            updater.observe(\.canCheckForUpdates) { [weak self] _, _ in self?.readOnMain() },
            updater.observe(\.automaticallyChecksForUpdates) { [weak self] _, _ in
                self?.readOnMain()
            },
            updater.observe(\.automaticallyDownloadsUpdates) { [weak self] _, _ in
                self?.readOnMain()
            },
            updater.observe(\.allowsAutomaticUpdates) { [weak self] _, _ in self?.readOnMain() },
        ]
        read()
    }

    /// Begins the automatic checks, or has Sparkle ask about them on the second launch.
    func start() {
        startUpdater()
    }

    func checkNow() {
        updater?.checkForUpdates()
    }

    func setChecksAutomatically(_ checks: Bool) {
        updater?.automaticallyChecksForUpdates = checks
    }

    func setInstallsAutomatically(_ installs: Bool) {
        updater?.automaticallyDownloadsUpdates = installs
    }

    /// Sparkle changes its properties on the main thread only.
    private nonisolated func readOnMain() {
        MainActor.assumeIsolated { read() }
    }

    private func read() {
        guard let updater else { return }
        canCheck = updater.canCheckForUpdates
        checksAutomatically = updater.automaticallyChecksForUpdates
        canInstallAutomatically = updater.allowsAutomaticUpdates
        installsAutomatically = canInstallAutomatically && updater.automaticallyDownloadsUpdates
    }
}
