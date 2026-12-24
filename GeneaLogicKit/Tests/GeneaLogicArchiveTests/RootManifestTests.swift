import Foundation
import Testing

/// The root `Package.swift` repeats `GeneaLogicKit/Package.swift` so the package can be a
/// dependency by URL (slice 101). Nothing else we run reads the root one, so this compares
/// them: the same text, without comments, the test-only targets, or the root's path prefix.
@Suite struct RootManifestTests {

    private static let kitRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()  // …/Tests/GeneaLogicArchiveTests
        .deletingLastPathComponent()  // …/Tests
        .deletingLastPathComponent()  // …/GeneaLogicKit

    @Test func theRootManifestRepeatsThePackages() throws {
        let kit = try lines(of: Self.kitRoot)
        let root = try lines(of: Self.kitRoot.deletingLastPathComponent())

        // The tools version is a comment, so it is compared before comments go.
        #expect(kit.first?.hasPrefix("// swift-tools-version:") == true)
        #expect(root.first == kit.first)

        let expected = code(withoutTestTargets(kit))
        #expect(expected.contains(#"name: "GeneaLogicArchive","#), "the comparison is not empty")
        #expect(
            code(root).map {
                $0.replacingOccurrences(of: #"path: "GeneaLogicKit/"#, with: #"path: ""#)
            } == expected,
            "GeneaLogicKit/Package.swift and the root Package.swift must change together")
    }

    private func lines(of package: URL) throws -> [String] {
        try String(contentsOf: package.appendingPathComponent("Package.swift"), encoding: .utf8)
            .components(separatedBy: "\n")
    }

    private func code(_ lines: [String]) -> [String] {
        lines.map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("//") }
    }

    /// Drops each `.testTarget(…)` and the generators' target. A target's block opens and
    /// closes at the same indent, which `swift format` keeps.
    private func withoutTestTargets(_ lines: [String]) -> [String] {
        var kept: [String] = []
        var block: [String] = []
        for line in lines {
            if line == "        .target(" || line == "        .testTarget(" || !block.isEmpty {
                block.append(line)
                guard line == "        )," else { continue }
                let isForTests =
                    block[0].contains(".testTarget(")
                    || block.contains { $0.contains(#"name: "GeneaLogicTestSupport""#) }
                if !isForTests { kept += block }
                block = []
            } else {
                kept.append(line)
            }
        }
        return kept + block
    }
}
