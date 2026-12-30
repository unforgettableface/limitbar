import Darwin
import Foundation
import Testing
@testable import LimitBar
import LimitBarKit

@Suite("HostBudgetReader Read-Only Syscall & Lock Probe")
struct HostBudgetReaderTests {
    @Test("Counts exclusive flock slot locks strictly read-only without creating or mutating files")
    func countExclusiveSlotLocksReadOnly() throws {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("host-budget-lock-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let slot0 = dir.appendingPathComponent("slot-0.lock").path
        let slot1 = dir.appendingPathComponent("slot-1.lock").path
        FileManager.default.createFile(atPath: slot0, contents: Data())
        FileManager.default.createFile(atPath: slot1, contents: Data())

        #expect(HostBudgetReader.countLockedFilesReadOnly(in: dir.path) == 0)

        let fd0 = Darwin.open(slot0, O_RDWR)
        #expect(fd0 >= 0)
        defer { Darwin.close(fd0) }
        #expect(flock(fd0, LOCK_EX | LOCK_NB) == 0)

        #expect(HostBudgetReader.countLockedFilesReadOnly(in: dir.path) == 1)

        _ = flock(fd0, LOCK_UN)
        #expect(HostBudgetReader.countLockedFilesReadOnly(in: dir.path) == 0)
    }

    @Test("In-process Darwin fallback produces valid non-negative telemetry with zero subprocesses")
    func sampleLiveDarwinFallbackTelemetry() {
        let now = Date()
        let snap = HostBudgetReader.sampleLiveDarwinFallback(now: now)
        #expect(snap.schema == HostBudgetContract.schema)
        #expect(snap.version == HostBudgetContract.version)
        #expect(snap.host.ncpu >= 1)
        #expect(snap.host.internalFreeGiB > 0)
        #expect(snap.host.swapTotalGiB >= snap.host.swapUsedGiB)
        #expect(!snap.isStale(now: now))
    }
}
