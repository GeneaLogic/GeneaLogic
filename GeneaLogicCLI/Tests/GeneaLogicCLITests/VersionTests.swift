import Testing

@testable import GeneaLogicCLI

/// Slice 102 — `genea --version`. The stamped wording is `scripts/version.sh`'s, which
/// `scripts/version-test.sh` checks; a test run is never stamped.
@Suite struct VersionTests {

    @Test func aBuildNobodyStampedSaysSo() throws {
        #expect(try message(for: ["--version"]) == "development build")
    }

    private func message(for arguments: [String]) throws -> String {
        let error = try #require(throws: (any Error).self) {
            _ = try GeneaLogicCLI.parseAsRoot(arguments)
        }
        return GeneaLogicCLI.message(for: error)
    }
}
