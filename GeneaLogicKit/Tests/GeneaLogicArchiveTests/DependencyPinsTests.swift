import Foundation
import Testing

/// The engine, the CLI and the app each have a lockfile, and nothing in a build compares them
/// (slice 106): one can fall behind, and then we test one version and ship another.
@Suite struct DependencyPinsTests {

    private struct Lockfile: Decodable {
        struct Pin: Decodable {
            struct State: Decodable { var version: String? }
            var identity: String
            var state: State
        }
        var pins: [Pin]
    }

    @Test func theLockfilesAgree() throws {
        let repository = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()  // …/Tests/GeneaLogicArchiveTests
            .deletingLastPathComponent()  // …/Tests
            .deletingLastPathComponent()  // …/GeneaLogicKit
            .deletingLastPathComponent()

        var versions: [String: [String: String?]] = [:]
        for folder in [
            "GeneaLogicKit", "GeneaLogicCLI",
            "GeneaLogicApp/GeneaLogicApp.xcodeproj/project.xcworkspace/xcshareddata/swiftpm",
        ] {
            let file = repository.appendingPathComponent("\(folder)/Package.resolved")
            let lockfile = try JSONDecoder().decode(Lockfile.self, from: Data(contentsOf: file))
            for pin in lockfile.pins {
                versions[pin.identity, default: [:]][folder] = pin.state.version
            }
        }

        #expect(versions["swift-crypto"]?.count == 3, "all three were read")
        for (package, pinned) in versions {
            #expect(
                Set(pinned.values).count == 1,
                "\(package) is at \(pinned). Run scripts/dependencies.sh --update")
        }
    }
}
