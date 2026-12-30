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

    @Test("Codec rejects nonfinite, negative, and out-of-range telemetry including 1e30")
    func codecRejectsOutOfRangeAndInvalidTelemetry() {
        func makePayload(
            activeSlots: String = "0",
            internalFreeGiB: String = "80.0",
            seagateFreeGiB: String = "240.0",
            swapUsedGiB: String = "1.2",
            ncpu: String = "12",
            poolBlock: String = "null"
        ) -> Data {
            Data("""
            {
              "schema": "limitbar.host-budget",
              "version": 1,
              "generatedAt": "2026-12-30T15:00:00Z",
              "tier": "normal",
              "reason": "ok_normal",
              "builds": {
                "activeSlots": \(activeSlots),
                "allowedSlots": 2,
                "activeTargets": 0,
                "compilerJobs": 4,
                "scratchTarget": "seagate"
              },
              "host": {
                "internalFreeGiB": \(internalFreeGiB),
                "seagateMounted": true,
                "seagateFreeGiB": \(seagateFreeGiB),
                "swapUsedGiB": \(swapUsedGiB),
                "swapTotalGiB": 2.0,
                "load1": 2.0,
                "ncpu": \(ncpu)
              },
              "mcpPool": \(poolBlock)
            }
            """.utf8)
        }

        #expect(throws: HostBudgetCodecError.invalidTelemetry("host.internalFreeGiB")) {
            _ = try HostBudgetCodec.decode(makePayload(internalFreeGiB: "1e30"))
        }
        #expect(throws: HostBudgetCodecError.invalidTelemetry("host.seagateFreeGiB")) {
            _ = try HostBudgetCodec.decode(makePayload(seagateFreeGiB: "1e30"))
        }
        #expect(throws: HostBudgetCodecError.invalidTelemetry("host.swapUsedGiB")) {
            _ = try HostBudgetCodec.decode(makePayload(swapUsedGiB: "1e30"))
        }
        #expect(throws: HostBudgetCodecError.invalidTelemetry("host.internalFreeGiB")) {
            _ = try HostBudgetCodec.decode(makePayload(internalFreeGiB: "-0.5"))
        }
        #expect(throws: HostBudgetCodecError.invalidTelemetry("host.ncpu")) {
            _ = try HostBudgetCodec.decode(makePayload(ncpu: "0"))
        }
        #expect(throws: HostBudgetCodecError.invalidTelemetry("builds.activeSlots")) {
            _ = try HostBudgetCodec.decode(makePayload(activeSlots: "-1"))
        }

        let hugePool = """
        {
          "totalBackends": 1,
          "activeBackends": 1,
          "hibernatedBackends": 0,
          "pinnedBrowserBackends": 0,
          "openBrowserPages": 0,
          "poolFootprintMiB": 1e30,
          "savedMiB": 0,
          "backends": []
        }
        """
        #expect(throws: HostBudgetCodecError.invalidTelemetry("mcpPool.poolFootprintMiB")) {
            _ = try HostBudgetCodec.decode(makePayload(poolBlock: hugePool))
        }

        let nanSnap = HostBudgetSnapshot(
            generatedAt: Date(),
            tier: .normal,
            reason: "ok_normal",
            builds: HostBudgetBuilds(activeSlots: 0, allowedSlots: 2, activeTargets: 0, compilerJobs: 4, scratchTarget: .internal),
            host: HostBudgetHost(internalFreeGiB: .nan, seagateMounted: false, seagateFreeGiB: 0, swapUsedGiB: 1, swapTotalGiB: 2, load1: 1, ncpu: 8)
        )
        #expect(throws: HostBudgetCodecError.invalidTelemetry("host.internalFreeGiB")) {
            _ = try HostBudgetCodec.encode(nanSnap)
        }
    }

    @Test("All numeric presentation labels and policy evaluations are nontrapping even for 1e30, NaN, and Infinity")
    func nontrappingLabelsForExtremeAndNonFiniteValues() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let extremeActive = HostBudgetSnapshot(
            generatedAt: Date(timeIntervalSince1970: -1e25),
            tier: .normal,
            reason: "ok_normal",
            builds: HostBudgetBuilds(activeSlots: 1, allowedSlots: 2, activeTargets: 1, compilerJobs: 4, scratchTarget: .internal),
            host: HostBudgetHost(
                internalFreeGiB: 1e30,
                seagateMounted: true,
                seagateFreeGiB: 1e30,
                swapUsedGiB: 1e30,
                swapTotalGiB: 1e30,
                load1: .infinity,
                ncpu: 12
            ),
            mcpPool: HostBudgetMCPPool(
                totalBackends: 2,
                activeBackends: 2,
                hibernatedBackends: 0,
                pinnedBrowserBackends: 0,
                openBrowserPages: 0,
                poolFootprintMiB: 1e30,
                savedMiB: 1e30
            )
        )
        #expect(extremeActive.storageSubtitleLabel == "Internal SSD · 1048576+ GB free")
        #expect(extremeActive.swapSummaryLabel == "Swap 1048576.0+ GB")
        #expect(extremeActive.mcpHeadlineLabel == "2 active · 1073741824+ MB")
        #expect(extremeActive.freshnessLabel(now: now) == "stale · 365000+ d ago")
        #expect(!extremeActive.accessibilitySummary(now: now).isEmpty)

        var extremeHibernated = extremeActive
        extremeHibernated.builds.scratchTarget = .seagate
        extremeHibernated.mcpPool = HostBudgetMCPPool(
            totalBackends: 2,
            activeBackends: 0,
            hibernatedBackends: 2,
            pinnedBrowserBackends: 0,
            openBrowserPages: 0,
            poolFootprintMiB: 0,
            savedMiB: 1e30
        )
        #expect(extremeHibernated.storageSubtitleLabel == "Seagate scratch · 1048576+ GB free")
        #expect(extremeHibernated.mcpHeadlineLabel == "2 hibernated · 1073741824+ MB freed")

        let nonFinite = HostBudgetSnapshot(
            generatedAt: now,
            tier: .pressured,
            reason: "ok_pressured",
            builds: HostBudgetBuilds(activeSlots: 1, allowedSlots: 1, activeTargets: 1, compilerJobs: 2, scratchTarget: .seagate),
            host: HostBudgetHost(
                internalFreeGiB: .nan,
                seagateMounted: true,
                seagateFreeGiB: .infinity,
                swapUsedGiB: .nan,
                swapTotalGiB: .infinity,
                load1: .nan,
                ncpu: 12
            ),
            mcpPool: HostBudgetMCPPool(
                totalBackends: 1,
                activeBackends: 1,
                hibernatedBackends: 0,
                pinnedBrowserBackends: 0,
                openBrowserPages: 0,
                poolFootprintMiB: .infinity,
                savedMiB: .nan
            )
        )
        #expect(nonFinite.storageSubtitleLabel == "Seagate scratch · — GB free")
        #expect(nonFinite.swapSummaryLabel == "Swap — GB")
        #expect(nonFinite.mcpHeadlineLabel == "1 active · — MB")

        let invalidEval = HostBudgetPolicy.evaluate(
            internalFreeGiB: .nan,
            seagateMounted: true,
            seagateFreeGiB: 200,
            swapUsedGiB: 1.0,
            load1: 1.0,
            ncpu: 12
        )
        #expect(invalidEval.tier == .held)
        #expect(invalidEval.reason == "defer_invalid_telemetry")
        #expect(invalidEval.allowedSlots == 0)
    }

    @Test("Surfaces self-host gateway 20/20 session saturation (503 despite valid OAuth) and idle-expiry recovery")
    func gatewaySessionSaturationAndIdleExpiryRecovery() throws {
        let saturatedJSON = """
        {
          "schema": "limitbar.host-budget",
          "version": 1,
          "generatedAt": "2026-12-30T19:17:32Z",
          "tier": "normal",
          "reason": "ok_normal",
          "builds": {
            "activeSlots": 0,
            "allowedSlots": 2,
            "activeTargets": 0,
            "compilerJobs": 4,
            "scratchTarget": "seagate"
          },
          "host": {
            "internalFreeGiB": 85.0,
            "seagateMounted": true,
            "seagateFreeGiB": 245.0,
            "swapUsedGiB": 2.4,
            "swapTotalGiB": 4.0,
            "load1": 3.1,
            "ncpu": 12
          },
          "gatewaySessions": {
            "name": "dc-all-gateway",
            "activeSessions": 20,
            "maxSessions": 20,
            "idleSessions": 14,
            "sessionTimeoutSeconds": 1800,
            "oldestIdleAgeSeconds": 1680,
            "recent503Count": 6,
            "last503At": "2026-12-30T19:17:31Z"
          }
        }
        """
        let now = ISO8601DateFormatter().date(from: "2026-12-30T19:17:40Z")!
        let saturated = try HostBudgetCodec.decode(Data(saturatedJSON.utf8))
        let gw = try #require(saturated.gatewaySessions)

        // Build admission remains normal (CPU/disk/swap healthy), while gateway session table saturation is distinct & explicit.
        #expect(saturated.tier == .normal)
        #expect(saturated.traySlotLabel == "0/2")
        #expect(gw.isSaturated == true)
        #expect(gw.isNearCapacity == false)
        #expect(gw.estimatedNextExpirySeconds == 120)
        #expect(saturated.gatewayHeadlineLabel == "20/20 full (503) · 14 idle (28m)")
        #expect(saturated.accessibilitySummary(now: now).contains("Gateway 20/20 full (503) · 14 idle (28m)"))

        // Round-trip preserves all gateway metadata identically.
        let roundTrip = try HostBudgetCodec.decode(try HostBudgetCodec.encode(saturated))
        #expect(roundTrip == saturated)

        // Near-capacity warning before full 20/20 refusal (18/20 = 90%).
        var nearCap = saturated
        nearCap.gatewaySessions = HostBudgetGatewaySessions(
            name: "dc-all-gateway",
            activeSessions: 18,
            maxSessions: 20,
            idleSessions: 10,
            sessionTimeoutSeconds: 1800,
            oldestIdleAgeSeconds: 1320,
            recent503Count: 0,
            last503At: nil
        )
        #expect(nearCap.gatewaySessions?.isSaturated == false)
        #expect(nearCap.gatewaySessions?.isNearCapacity == true)
        #expect(nearCap.gatewayHeadlineLabel == "18/20 near cap · 10 idle (22m)")

        // Recovery after idle sessions expire past 30m `sessionTimeout`: 6/20 active, 0 new 503 refusals.
        var recovered = saturated
        recovered.generatedAt = now.addingTimeInterval(180)
        recovered.gatewaySessions = HostBudgetGatewaySessions(
            name: "dc-all-gateway",
            activeSessions: 6,
            maxSessions: 20,
            idleSessions: 2,
            sessionTimeoutSeconds: 1800,
            oldestIdleAgeSeconds: 240,
            recent503Count: 0,
            last503At: nil
        )
        let recoveredRT = try HostBudgetCodec.decode(try HostBudgetCodec.encode(recovered))
        #expect(recoveredRT.gatewaySessions?.isSaturated == false)
        #expect(recoveredRT.gatewaySessions?.isNearCapacity == false)
        #expect(recoveredRT.gatewaySessions?.estimatedNextExpirySeconds == 1560)
        #expect(recoveredRT.gatewayHeadlineLabel == "6/20 active · 2 idle (4m)")

        var recoveredNoAge = recoveredRT
        recoveredNoAge.gatewaySessions?.oldestIdleAgeSeconds = nil
        #expect(recoveredNoAge.gatewayHeadlineLabel == "6/20 active · 2 idle")

        // Fail-closed telemetry validation for malformed gateway counts/ages.
        func invalidGateway(_ gwSnap: HostBudgetGatewaySessions) -> HostBudgetSnapshot {
            var bad = saturated
            bad.gatewaySessions = gwSnap
            return bad
        }

        #expect(throws: HostBudgetCodecError.invalidTelemetry("gatewaySessions.name")) {
            _ = try HostBudgetCodec.encode(invalidGateway(.init(name: "   ", activeSessions: 1, maxSessions: 20)))
        }
        #expect(throws: HostBudgetCodecError.invalidTelemetry("gatewaySessions.maxSessions")) {
            _ = try HostBudgetCodec.encode(invalidGateway(.init(name: "dc-all-gateway", activeSessions: 0, maxSessions: 0)))
        }
        #expect(throws: HostBudgetCodecError.invalidTelemetry("gatewaySessions.idleSessions")) {
            _ = try HostBudgetCodec.encode(invalidGateway(.init(name: "dc-all-gateway", activeSessions: 4, maxSessions: 20, idleSessions: 5)))
        }
        #expect(throws: HostBudgetCodecError.invalidTelemetry("gatewaySessions.oldestIdleAgeSeconds")) {
            _ = try HostBudgetCodec.encode(invalidGateway(.init(name: "dc-all-gateway", activeSessions: 4, maxSessions: 20, idleSessions: 2, oldestIdleAgeSeconds: -1)))
        }
        #expect(throws: HostBudgetCodecError.invalidTelemetry("gatewaySessions.recent503Count")) {
            _ = try HostBudgetCodec.encode(invalidGateway(.init(name: "dc-all-gateway", activeSessions: 20, maxSessions: 20, recent503Count: -1)))
        }
    }
}
