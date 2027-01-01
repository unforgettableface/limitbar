// Offline, synthetic storage race checks. Run scripts/test-model-intelligence-store.sh.
import Foundation
import LimitBarKit

actor HistoryGate {
    private var continuation: CheckedContinuation<AACatalogHistory?, Never>?
    private var started = false
    func load() async -> AACatalogHistory? {
        started = true
        return await withCheckedContinuation { continuation = $0 }
    }
    func waitUntilStarted() async { while !started { await Task.yield() } }
    func release(_ history: AACatalogHistory?) { continuation?.resume(returning: history); continuation = nil }
}

@main
struct StoreRegression {
    @MainActor
    static func main() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("roomies-store-test-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        func snapshot(_ day: Int) -> AACatalog {
            AACatalog(models: [], fetchedAt: Date(timeIntervalSince1970: Double(day) * 86400), indexVersion: Double(day))
        }
        func write<T: Encodable>(_ value: T, _ name: String) throws {
            try JSONEncoder().encode(value).write(to: root.appendingPathComponent(name))
        }
        func diskHistory() throws -> AACatalogHistory {
            try JSONDecoder().decode(AACatalogHistory.self, from: Data(contentsOf: root.appendingPathComponent("history.json")))
        }
        let old = snapshot(1), cached = snapshot(2), fresh = snapshot(3)
        let saved = AACatalogHistory(snapshots: [old, cached])
        try write(saved, "history.json")
        try write(cached, "catalog.json")

        let gate = HistoryGate()
        let store = ModelIntelligenceStore(overrideDirectory: root, historyLoader: { await gate.load() })
        assert(store.history.snapshots == [cached], "first paint must not await history")
        await gate.waitUntilStarted()
        let refresh = Task { try await store.cacheCatalog(fresh) }
        for _ in 0..<10 { await Task.yield() }
        let pendingDisk = try diskHistory()
        assert(pendingDisk == saved, "pending refresh must not truncate stored history")
        await gate.release(saved)
        try await refresh.value
        await store.finishHistoryLoading()
        assert(store.history.snapshots == [old, cached, fresh], "refresh and background hydration must retain older snapshots")
        let refreshedDisk = try diskHistory()
        assert(refreshedDisk == store.history)
        print("PASS delayed hydration + refresh + late completion")

        let demoGate = HistoryGate()
        let demoStore = ModelIntelligenceStore(overrideDirectory: root, historyLoader: { await demoGate.load() })
        await demoGate.waitUntilStarted()
        demoStore.activateDemoCatalog()
        let demo = demoStore.history
        try await demoStore.cacheCatalog(snapshot(4))
        assert(demoStore.history == demo)
        demoStore.exitDemoCatalog()
        let restored = demoStore.history
        await demoGate.release(saved) // deliberately stale completion after demo exit
        await demoStore.finishHistoryLoading()
        for _ in 0..<10 { await Task.yield() }
        assert(demoStore.history == restored && restored.snapshots == [old, cached, fresh])
        let restoredDisk = try diskHistory()
        assert(restoredDisk == restored)
        print("PASS demo isolation + stale decode after exit")

        try FileManager.default.removeItem(at: root.appendingPathComponent("history.json"))
        let missing = ModelIntelligenceStore(overrideDirectory: root, historyLoader: { nil })
        try await missing.cacheCatalog(snapshot(4))
        assert(missing.history.snapshots == [fresh, snapshot(4)])
        let missingDisk = try diskHistory()
        assert(missingDisk == missing.history)
        print("PASS absent history preserves cached catalog")
    }
}
