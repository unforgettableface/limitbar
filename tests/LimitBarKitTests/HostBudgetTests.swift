import Foundation
import Testing
@testable import LimitBarKit

@Suite("Host Budget Contract & Presentation")
struct HostBudgetTests {
    @Test("Decodes MultiBackendMCPPool host-budget.v1.json and preserves active browser session state")
    func decodeActiveBrowserPinnedSnapshot() throws {
        let json = """
        {
          "schema": "limitbar.host-budget",
          "version": 1,
          "generatedAt": "2026-12-30T04:30:00Z",
          "tier": "pressured",
          "reason": "ok_pressured",
          "builds": {
            "activeSlots": 1,
            "allowedSlots": 1,
            "activeTargets": 1,
            "compilerJobs": 2,
            "scratchTarget": "seagate"
          },
          "host": {
            "internalFreeGiB": 62.4,
            "seagateMounted": true,
            "seagateFreeGiB": 256.1,
            "swapUsedGiB": 12.8,
            "swapTotalGiB": 14.0,
            "load1": 9.4,
            "ncpu": 12
          },
          "mcpPool": {
            "totalBackends": 3,
            "activeBackends": 1,
            "hibernatedBackends": 2,
            "pinnedBrowserBackends": 1,
            "openBrowserPages": 2,
            "poolFootprintMiB": 184.5,
            "savedMiB": 306.0,
            "backends": [
              {
                "name": "chrome-devtools",
                "kind": "browser",
                "state": "pinned_browser",
                "physFootprintMiB": 168.2,
                "openBrowserPages": 2
              },
              {
                "name": "sourcekit-lsp",
                "kind": "replayable",
                "state": "hibernated",
                "physFootprintMiB": 0.0,
                "openBrowserPages": 0
              },
              {
                "name": "xcodebuildmcp",
                "kind": "replayable",
                "state": "hibernated",
                "physFootprintMiB": 0.0,
                "openBrowserPages": 0
              }
            ]
          }
        }
        """
        let snap = try HostBudgetCodec.decode(Data(json.utf8))
        let now = ISO8601DateFormatter().date(from: "2026-12-30T04:30:20Z")!

        #expect(snap.tier == .pressured)
        #expect(!snap.isStale(now: now))
        #expect(snap.freshnessLabel(now: now) == "updated just now")
        #expect(snap.traySlotLabel == "1/1")
        #expect(snap.nonNormalBadgeLabel == "Pressured")
        #expect(snap.headerBadgeLabel == "Pressured")
        #expect(snap.slotsDetailLabel == "1 of 1 active")
        #expect(snap.storageSubtitleLabel == "Seagate scratch · 256 GB free")
        #expect(snap.swapSummaryLabel == "Swap 12.8 GB")
        #expect(snap.mcpPool?.hasActiveBrowserSession == true)
        #expect(snap.mcpPool?.allHibernated == false)
        #expect(snap.mcpHeadlineLabel == "Browser awake (2 tabs) · 2 hibernated")
    }

    @Test("All-hibernated MCP pool reports 0M footprint and memory saved")
    func allHibernatedPoolSummary() throws {
        let now = ISO8601DateFormatter().date(from: "2026-12-30T04:35:00Z")!
        let snap = HostBudgetSnapshot(
            generatedAt: now.addingTimeInterval(-120),
            tier: .normal,
            reason: "ok_normal",
            builds: HostBudgetBuilds(
                activeSlots: 0,
                allowedSlots: 2,
                activeTargets: 0,
                compilerJobs: 4,
                scratchTarget: .seagate
            ),
            host: HostBudgetHost(
                internalFreeGiB: 64.0,
                seagateMounted: true,
                seagateFreeGiB: 257.0,
                swapUsedGiB: 8.3,
                swapTotalGiB: 10.0,
                load1: 3.4,
                ncpu: 12
            ),
            mcpPool: HostBudgetMCPPool(
                totalBackends: 3,
                activeBackends: 0,
                hibernatedBackends: 3,
                pinnedBrowserBackends: 0,
                openBrowserPages: 0,
                poolFootprintMiB: 0,
                savedMiB: 496.0
            )
        )
        let roundTrip = try HostBudgetCodec.decode(try HostBudgetCodec.encode(snap))
        #expect(roundTrip == snap)
        #expect(!roundTrip.isStale(now: now))
        #expect(roundTrip.freshnessLabel(now: now) == "updated 2 min ago")
        #expect(roundTrip.traySlotLabel == "0/2")
        #expect(roundTrip.nonNormalBadgeLabel == nil)
        #expect(roundTrip.headerBadgeLabel == "Seagate .noindex")
        #expect(roundTrip.slotsDetailLabel == "0 of 2 active")
        #expect(roundTrip.mcpHeadlineLabel == "3 hibernated · 496 MB freed")
    }

    @Test("Stale and future-skewed snapshots never masquerade as live")
    func staleAndClockSkewGuards() {
        let base = ISO8601DateFormatter().date(from: "2026-12-30T05:00:00Z")!
        let staleSnap = HostBudgetSnapshot(
            generatedAt: base.addingTimeInterval(-18 * 60),
            tier: .normal,
            reason: "ok_normal",
            builds: HostBudgetBuilds(activeSlots: 0, allowedSlots: 2, activeTargets: 0, compilerJobs: 4, scratchTarget: .seagate),
            host: HostBudgetHost(internalFreeGiB: 60, seagateMounted: true, seagateFreeGiB: 250, swapUsedGiB: 8.0, swapTotalGiB: 10.0, load1: 2.0, ncpu: 12)
        )
        #expect(staleSnap.isStale(now: base))
        #expect(staleSnap.freshnessLabel(now: base) == "stale · 18 min ago")

        let futureSnap = HostBudgetSnapshot(
            generatedAt: base.addingTimeInterval(5 * 60),
            tier: .normal,
            reason: "ok_normal",
            builds: HostBudgetBuilds(activeSlots: 0, allowedSlots: 2, activeTargets: 0, compilerJobs: 4, scratchTarget: .seagate),
            host: HostBudgetHost(internalFreeGiB: 60, seagateMounted: true, seagateFreeGiB: 250, swapUsedGiB: 8.0, swapTotalGiB: 10.0, load1: 2.0, ncpu: 12)
        )
        #expect(futureSnap.isFutureSkewed(now: base))
        #expect(futureSnap.isStale(now: base))
        #expect(futureSnap.freshnessLabel(now: base) == "clock skew")
    }

    @Test("Schema, version, and admission policy boundaries fail closed")
    func codecAndPolicyBoundaries() {
        let wrongSchema = Data(#"{"schema":"limitbar.quota","version":1}"#.utf8)
        #expect(throws: HostBudgetCodecError.wrongSchema("limitbar.quota")) {
            _ = try HostBudgetCodec.decode(wrongSchema)
        }
        let futureVersion = Data(#"{"schema":"limitbar.host-budget","version":99}"#.utf8)
        #expect(throws: HostBudgetCodecError.unsupportedVersion(99)) {
            _ = try HostBudgetCodec.decode(futureVersion)
        }

        let heldDisk = HostBudgetPolicy.evaluate(
            internalFreeGiB: 9.4,
            seagateMounted: true,
            seagateFreeGiB: 200,
            swapUsedGiB: 6.0,
            load1: 2.0,
            ncpu: 12
        )
        #expect(heldDisk.tier == .held)
        #expect(heldDisk.allowedSlots == 0)

        let heldSwap = HostBudgetPolicy.evaluate(
            internalFreeGiB: 50.0,
            seagateMounted: true,
            seagateFreeGiB: 200,
            swapUsedGiB: 16.2,
            load1: 4.0,
            ncpu: 12
        )
        #expect(heldSwap.tier == .held)
        #expect(heldSwap.reason == "defer_critical_swap")

        let heldFinishing = HostBudgetSnapshot(
            generatedAt: Date(),
            tier: .held,
            reason: "defer_critical_swap",
            builds: HostBudgetBuilds(activeSlots: 1, allowedSlots: 0, activeTargets: 1, compilerJobs: 0, scratchTarget: .seagate),
            host: HostBudgetHost(internalFreeGiB: 50.0, seagateMounted: true, seagateFreeGiB: 256.0, swapUsedGiB: 16.4, swapTotalGiB: 18.0, load1: 9.0, ncpu: 12)
        )
        #expect(heldFinishing.nonNormalBadgeLabel == "Held")
        #expect(heldFinishing.traySlotLabel == "Held")
        #expect(heldFinishing.slotsDetailLabel == "1 finishing · held")
    }
}
