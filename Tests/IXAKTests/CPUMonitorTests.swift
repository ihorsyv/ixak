import XCTest
@testable import IXAK

final class CPUMonitorTests: XCTestCase {
    private func ticks(_ cores: [(UInt32, UInt32)]) -> CPUTicks {
        CPUTicks(cores: cores.map { CPUTicks.Core(used: $0.0, total: $0.1) })
    }

    func testLoadIsDeltaNotSinceBoot() throws {
        // Since boot: 10% busy. During the interval: 100 of 200 ticks busy.
        let old = ticks([(1_000, 10_000), (1_000, 10_000)])
        let new = ticks([(1_100, 10_100), (1_000, 10_100)])
        XCTAssertEqual(try XCTUnwrap(CPUMonitor.loadPercent(from: old, to: new)), 50, accuracy: 0.001)
    }

    func testWrappedCounterStillGivesCorrectDelta() throws {
        let old = ticks([(UInt32.max - 9, UInt32.max - 19)])
        let new = ticks([(10, 20)])
        XCTAssertEqual(try XCTUnwrap(CPUMonitor.loadPercent(from: old, to: new)), 50, accuracy: 0.001)
    }

    func testLargeTotalsDoNotOverflow() throws {
        let cores = Array(repeating: (UInt32.max - 100, UInt32.max - 100), count: 64)
        let later = Array(repeating: (UInt32.max, UInt32.max), count: 64)
        XCTAssertEqual(try XCTUnwrap(CPUMonitor.loadPercent(from: ticks(cores), to: ticks(later))), 100, accuracy: 0.001)
    }

    func testNoElapsedTicksOrCoreChangeGivesNil() {
        let a = ticks([(5, 10)])
        XCTAssertNil(CPUMonitor.loadPercent(from: a, to: a))
        XCTAssertNil(CPUMonitor.loadPercent(from: a, to: ticks([(6, 11), (6, 11)])))
    }

    func testReadsThisMac() throws {
        let first = try XCTUnwrap(CPUMonitor.readTicks())
        XCTAssertEqual(first.cores.count, ProcessInfo.processInfo.processorCount)
    }
}
