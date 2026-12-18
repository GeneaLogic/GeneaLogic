import Foundation
import Testing

@testable import GeneaLogicApp

/// Slice 94 — one scan at a time, and what a request during one does. The scan here waits
/// for the test, so "during" is certain rather than likely.
@MainActor
@Suite struct CoalescedScanTests {
    /// A scan that ends when told to, with the number of its run as its answer.
    @MainActor
    private final class Gate {
        var applied: [Int] = []
        var overtaken: [Bool] = []
        private var runs = 0
        private var waiting: CheckedContinuation<Void, Never>?

        func scan() async -> Int? {
            runs += 1
            let run = runs
            await withCheckedContinuation { waiting = $0 }
            return run
        }

        /// Lets the scan under way answer, once it has begun.
        func finishOne() async {
            let began = await AppTestSupport.poll { waiting != nil }
            #expect(began, "no scan began")
            waiting?.resume()
            waiting = nil
        }
    }

    private func make() -> (CoalescedScan<Int>, Gate) {
        let gate = Gate()
        let scan = CoalescedScan(scan: gate.scan) {
            gate.applied.append($0)
            gate.overtaken.append($1)
        }
        return (scan, gate)
    }

    @Test func requestsInOneTurnShareAScan() async {
        let (scan, gate) = make()
        scan.request()
        scan.request()
        scan.request()
        #expect(scan.isRunning)
        #expect(!scan.hasAnswered)

        await gate.finishOne()
        await scan.task?.value

        #expect(scan.started == 1)
        #expect(gate.applied == [1])
        #expect(gate.overtaken == [false])
        #expect(scan.hasAnswered)
        #expect(!scan.isRunning)
        #expect(scan.task == nil)
    }

    /// The overtaken answer is shown rather than discarded, so requests that keep coming
    /// faster than a scan ends still see answers (#111).
    @Test func requestsDuringAScanRunItOnceMoreAndLoseNoAnswer() async {
        let (scan, gate) = make()
        scan.request()
        for run in 1...3 {
            #expect(await AppTestSupport.poll { scan.started == run })
            scan.request()
            scan.request()
            await gate.finishOne()
            #expect(await AppTestSupport.poll { gate.applied.count == run })
            #expect(scan.isRunning)
        }
        await gate.finishOne()
        await scan.task?.value

        #expect(scan.started == 4)
        #expect(gate.applied == [1, 2, 3, 4])
        #expect(gate.overtaken == [true, true, true, false])
        #expect(!scan.isRunning)
    }

    @Test func aCancelledScanAppliesNothingAndLeavesTheNextAlone() async {
        let (scan, gate) = make()
        scan.request()
        #expect(await AppTestSupport.poll { scan.started == 1 })
        let first = scan.task
        scan.cancel()
        #expect(!scan.isRunning)
        await gate.finishOne()
        await first?.value
        #expect(gate.applied.isEmpty)

        scan.request()
        await gate.finishOne()
        await scan.task?.value
        #expect(gate.applied == [2])
    }
}
