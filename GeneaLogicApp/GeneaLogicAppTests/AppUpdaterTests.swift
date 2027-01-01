import Foundation
import Security
import Sparkle
import Testing

@testable import GeneaLogicApp

/// Slice 105 — when the app updates itself, and what a build needs for that to work.
@MainActor @Suite struct AppUpdaterTests {

    // MARK: - Which builds have an updater

    private let release = BuildVersion(info: [
        "CFBundleVersion": "236", "GeneaLogicVersion": "0.1.0", "GeneaLogicCommit": "183b864",
    ])

    @Test func onlyAStampedBuildUpdatesItself() {
        #expect(AppUpdater.isOn(version: release, isUITest: false))
        #expect(!AppUpdater.isOn(version: nil, isUITest: false))
        #expect(!AppUpdater.isOn(version: release, isUITest: true))
        // The test host is a development build.
        #expect(!AppUpdater.shared.isOn)
    }

    @Test func aBuildWithoutOneOffersNothing() {
        let updater = AppUpdater(updater: nil)
        updater.start()
        updater.checkNow()
        updater.setChecksAutomatically(true)
        updater.setInstallsAutomatically(true)
        #expect(!updater.canCheck)
        #expect(!updater.checksAutomatically)
        #expect(!updater.canInstallAutomatically)
        #expect(!updater.installsAutomatically)
    }

    // MARK: - The settings

    /// Sparkle on a bundle of its own, so it doesn't keep the settings with the app's.
    private func withUpdater(_ body: (AppUpdater, SPUUpdater) throws -> Void) throws {
        let id = "app.genealogic.GeneaLogicTests.\(UUID().uuidString)"
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(id).bundle", isDirectory: true)
        let contents = url.appendingPathComponent("Contents", isDirectory: true)
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(at: url)
            UserDefaults.standard.removePersistentDomain(forName: id)
        }
        let info = ["CFBundleIdentifier": id, "CFBundleName": "Test", "CFBundleVersion": "1"]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: contents.appendingPathComponent("Info.plist"))
        let bundle = try #require(Bundle(url: url))
        let sparkle = SPUUpdater(
            hostBundle: bundle, applicationBundle: bundle,
            userDriver: SPUStandardUserDriver(hostBundle: bundle, delegate: nil), delegate: nil)
        try body(AppUpdater(updater: sparkle), sparkle)
    }

    /// Until Sparkle has asked, nothing is checked.
    @Test func bothSettingsStartOff() throws {
        try withUpdater { updater, _ in
            #expect(updater.isOn)
            #expect(!updater.checksAutomatically)
            #expect(!updater.installsAutomatically)
            #expect(!updater.canInstallAutomatically)
        }
    }

    @Test func installingNeedsTheChecks() throws {
        try withUpdater { updater, sparkle in
            updater.setChecksAutomatically(true)
            #expect(sparkle.automaticallyChecksForUpdates)
            #expect(updater.checksAutomatically)
            #expect(updater.canInstallAutomatically)
            updater.setInstallsAutomatically(true)
            #expect(sparkle.automaticallyDownloadsUpdates)
            #expect(updater.installsAutomatically)

            updater.setChecksAutomatically(false)
            #expect(!updater.canInstallAutomatically)
            #expect(!updater.installsAutomatically)
        }
    }

    /// Sparkle's own windows change the same settings.
    @Test func aChangeMadeInSparkleShows() throws {
        try withUpdater { updater, sparkle in
            sparkle.automaticallyChecksForUpdates = true
            #expect(updater.checksAutomatically)
            sparkle.automaticallyDownloadsUpdates = true
            #expect(updater.installsAutomatically)
        }
    }

    // MARK: - What the build carries

    /// The address is in every copy ever shipped, so it can't change.
    @Test func theAppAsksOurOwnAddress() {
        #expect(info("SUFeedURL") as? String == "https://genealogic.app/appcast.xml")
    }

    @Test func updatesAndTheFeedAreSigned() throws {
        let key = try #require(info("SUPublicEDKey") as? String)
        #expect(Data(base64Encoded: key)?.count == 32, "There is no public key to check with")
        #expect(info("SUVerifyUpdateBeforeExtraction") as? Bool == true)
        #expect(info("SURequireSignedFeed") as? Bool == true)
    }

    /// Setting the first, either way, would answer Sparkle's question for the user.
    @Test func theAppAsksAndSendsNothingAboutTheMac() {
        #expect(info("SUEnableAutomaticChecks") == nil)
        #expect(info("SUAutomaticallyUpdate") == nil)
        #expect(info("SUEnableSystemProfiling") == nil)
    }

    /// Without these an update downloads and then can't be installed.
    @Test func theSandboxLetsTheInstallerIn() throws {
        #expect(info("SUEnableInstallerLauncherService") as? Bool == true)
        let task = try #require(SecTaskCreateFromSelf(nil))
        // A test build adds a few of its own.
        let names =
            SecTaskCopyValueForEntitlement(
                task, "com.apple.security.temporary-exception.mach-lookup.global-name" as CFString,
                nil) as? [String]
        let id = try #require(Bundle.main.bundleIdentifier)
        #expect(Set(names ?? []).isSuperset(of: ["\(id)-spks", "\(id)-spki"]))
    }

    private func info(_ key: String) -> Any? { Bundle.main.object(forInfoDictionaryKey: key) }
}
