import Foundation
import Testing
@testable import LimitBarKit

@Suite("Grok, Grok Bot, Shared xAI Pool & Refill Alerts")
struct GrokAndRefillAlertTests {

    private let now = Date(timeIntervalSince1970: 1_798_530_000) // 2026-12-29T07:40:00Z

    @Test("Grok 2.x planUsage with nested onDemand and unified billing sets xai-unified pool")
    func grokPlanUsageWithOnDemandAndUnifiedPool() throws {
        let json: [String: Any] = [
            "kind": "planUsage",
            "plan": "SuperGrok",
            "period": "weekly",
            "usedPercent": 42.5,
            "resetsAtMs": (now.timeIntervalSince1970 + 3600 * 48) * 1000,
            "isUnifiedBillingUser": true,
            "onDemand": [
                "kind": "limited",
                "usedCents": 350,
                "limitCents": 2000,
            ],
        ]
        let data = try JSONSerialization.data(withJSONObject: json)
        let reading = GrokUsageParser.parse(data, now: now)
        #expect(reading.status == .ok)
        #expect(reading.plan == "SuperGrok")
        #expect(reading.billingPoolID == "xai-unified")
        #expect(reading.windows.count == 1)
        #expect(reading.windows[0].usedPercent == 42.5)
        #expect(reading.balances.contains { $0.label == "On-demand spend" && $0.value == "$3.50 / $20" })
    }

    @Test("Grok noBillingData / apiKey / selfMetered never fabricate 0%")
    func grokRefusesMissingQuota() throws {
        for kind in ["noBillingData", "apiKey", "modelEndpoint", "selfMetered"] {
            let data = try JSONSerialization.data(withJSONObject: ["kind": kind])
            let reading = GrokUsageParser.parse(data, now: now)
            #expect(reading.status == .failed)
            #expect(reading.windows.isEmpty)
        }
    }

    @Test("Grok Bot parses real Connect-RPC protobuf timestamps, individualUsed/Limit, prepaid & unified pool")
    func grokBotRealDashboardShape() {
        let resetSec = Int(now.timeIntervalSince1970 + 7200)
        let trialExpMs = (now.timeIntervalSince1970 + 86_400 * 10) * 1000
        let payload: [String: Any] = [
            "grokPlanLabel": "SuperGrok Heavy",
            "billingBrand": "xai",
            "isUnified": true,
            "hasNonZeroIncludedLimit": true,
            "usagePercent": 64.0,
            "nextResetTimestampUtc": ["seconds": resetSec, "nanos": 0],
            "billingCycleEndMs": (now.timeIntervalSince1970 + 86_400 * 20) * 1000,
            "prepaidAvailableCents": 1500,
            "sandTrialCredits": [
                "totalCents": 5000,
                "remainingCents": 3250,
                "expiresMs": trialExpMs,
            ],
            "spendLimitUsage": [
                "individualUsed": 420,
                "individualLimit": 2_147_483_647, // Int32.max sentinel -> unlimited cap, not fake %
            ],
        ]
        let reading = GrokBotUsageParser.parse(payload, now: now)
        #expect(reading.status == .ok)
        #expect(reading.plan == "SuperGrok Heavy")
        #expect(reading.billingPoolID == "xai-unified")
        #expect(reading.windows.first?.label == "Weekly usage")
        #expect(reading.windows.first?.usedPercent == 64.0)
        #expect(reading.windows.first?.resetsAt != nil)
        #expect(reading.promoExpiresAt != nil)
        #expect(reading.subscriptionRenewalAt != nil)
        #expect(reading.balances.contains { $0.label == "Prepaid credits" && $0.value == "$15.00" })
        // Int32.max sentinel must NOT fabricate a fake usedPercent bar on Additional usage.
        let extra = reading.balances.first { $0.label == "Additional usage" }
        #expect(extra?.value == "$4.20")
        #expect(extra?.usedPercent == nil)
    }

    @Test("Grok Bot pooled enterprise allowance refuses fake 0% capacity")
    func grokBotPooledEnterpriseRefused() {
        let reading = GrokBotUsageParser.parse(["usesPooledEnterpriseAllowance": true, "usagePercent": 0], now: now)
        #expect(reading.status == .failed)
        #expect(reading.windows.isEmpty)
    }

    @Test("Shared xAI billingPoolID deduplicates Grok Build and Grok Bot in AmbientIntelligence")
    func sharedXAIPoolDeduplication() {
        let src = SourceDevice(id: "mac-1", name: "Mac")
        let grokQuota = ProviderQuota(
            id: .grok, name: "Grok", product: "Grok Build", kind: .cli, status: .ok, plan: "SuperGrok",
            headlineWindowID: "weekly-credits",
            windows: [QuotaWindow(id: "weekly-credits", label: "Weekly credits", shortLabel: "w", period: .week,
                                  usedPercent: 40, resetsAt: now.addingTimeInterval(3600 * 24))],
            measuredAt: now.addingTimeInterval(-120),
            billingPoolID: "xai-unified"
        )
        let grokBotQuota = ProviderQuota(
            id: .grokBot, name: "Grok Bot", product: "Grok Bot", kind: .web, status: .ok, plan: "SuperGrok",
            headlineWindowID: "weekly-usage",
            windows: [QuotaWindow(id: "weekly-usage", label: "Weekly usage", shortLabel: "w", period: .week,
                                  usedPercent: 40, resetsAt: now.addingTimeInterval(3600 * 24))],
            measuredAt: now.addingTimeInterval(-10),
            billingPoolID: "xai-unified"
        )
        let readings = [
            ProviderReading(quota: grokQuota, source: src, generatedAt: now, origin: .collector),
            ProviderReading(quota: grokBotQuota, source: src, generatedAt: now, origin: .collector),
        ]
        let deduped = AmbientIntelligence.deduplicatedReadings(readings, now: now)
        #expect(deduped.count == 1)
        #expect(deduped[0].id == .grokBot) // fresher reading wins

        let pools = AmbientIntelligence.evaluatePools(readings: readings, now: now)
        #expect(pools.count == 1)
        #expect(pools[0].mergedSharedIDs.contains(.grok))
    }

    @Test("ProviderCommandBatch encodes, decodes, prunes expired, and catalog exposes Grok & Grok Bot")
    func providerCommandsAndCatalog() throws {
        let freshReq = ProviderActionRequest(providerID: .grokBot, accountID: "acct-1", action: .enable, requestedAt: now)
        let oldReq = ProviderActionRequest(providerID: .grok, action: .reconnect, requestedAt: now.addingTimeInterval(-10 * 86_400))
        let batch = ProviderCommandBatch(deviceID: "iphone-1", updatedAt: now, requests: [oldReq, freshReq])
        let data = try ProviderCommandCodec.encode(batch)
        let decoded = try ProviderCommandCodec.decode(data)
        let pruned = decoded.pruningExpired(now: now)
        #expect(pruned.requests.count == 1)
        #expect(pruned.requests[0].providerID == .grokBot)
        #expect(pruned.requests[0].accountID == "acct-1")
        #expect(ProviderCatalogEntry.entry(for: .grok) != nil)
        #expect(ProviderCatalogEntry.entry(for: .grokBot) != nil)
    }

    @Test("RefillAlertPlanner schedules independent before/at refill, respects quiet hours, stale guard, and dedupe")
    func refillAlertPlannerInvariants() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        // 2026-12-29 14:00:00 UTC
        let baseNow = cal.date(from: DateComponents(year: 2026, month: 12, day: 29, hour: 14, minute: 0))!
        let resetAt = baseNow.addingTimeInterval(2 * 3600) // 16:00 UTC
        let src = SourceDevice(id: "mac-1", name: "Mac")
        let codexQuota = ProviderQuota(
            id: .codex, name: "Codex", kind: .cli, status: .ok, plan: "ChatGPT Plus",
            headlineWindowID: "5-hour",
            windows: [QuotaWindow(id: "5-hour", label: "5-hour", shortLabel: "5h", period: .fiveHour,
                                  usedPercent: 35, resetsAt: resetAt)],
            measuredAt: baseNow.addingTimeInterval(-60)
        )
        let reading = ProviderReading(quota: codexQuota, source: src, generatedAt: baseNow, origin: .collector)
        let rule = RefillAlertRule(providerKey: "codex", windowID: "5-hour",
                                   beforeRefillEnabled: true, beforeRefillMinutes: 30,
                                   atRefillEnabled: true)

        // 1. Both before-refill (15:30) and at-refill (16:00) scheduled when fresh and outside quiet hours.
        let qh = QuietHoursPolicy(enabled: true, startMinuteOfDay: 22 * 60, endMinuteOfDay: 8 * 60)
        let plan1 = RefillAlertPlanner.plan(
            rules: [rule], readingsByKey: ["codex": reading],
            quietHours: qh, dedupe: RefillAlertDedupeLedger(),
            macIsSilent: false, now: baseNow, calendar: cal
        )
        #expect(plan1.schedule.count == 2)
        let beforeItem = plan1.schedule.first { $0.kind == .beforeRefill }
        let atItem = plan1.schedule.first { $0.kind == .atRefill }
        #expect(beforeItem?.fireDate == resetAt.addingTimeInterval(-1800))
        #expect(atItem?.fireDate == resetAt)
        #expect(atItem?.body.contains("confirm") == true)

        // 2. Dedupe ledger suppresses re-scheduling for same cycle even with 25-second reset jitter.
        var ledger = RefillAlertDedupeLedger()
        ledger.mark(beforeItem!.dedupeKey, at: baseNow)
        var jitteredQuota = codexQuota
        jitteredQuota.windows[0].resetsAt = resetAt.addingTimeInterval(25)
        let jitteredReading = ProviderReading(quota: jitteredQuota, source: src, generatedAt: baseNow, origin: .collector)
        let plan2 = RefillAlertPlanner.plan(
            rules: [rule], readingsByKey: ["codex": jitteredReading],
            quietHours: qh, dedupe: ledger,
            macIsSilent: false, now: baseNow, calendar: cal
        )
        #expect(plan2.schedule.count == 1)
        #expect(plan2.schedule[0].kind == .atRefill)

        // 3. Quiet hours suppresses notifications falling inside overnight window (22:00 -> 08:00).
        let nightNow = cal.date(from: DateComponents(year: 2026, month: 12, day: 29, hour: 22, minute: 0))!
        var nightQuota = codexQuota
        nightQuota.measuredAt = nightNow
        nightQuota.windows[0].resetsAt = nightNow.addingTimeInterval(3600) // 23:00 UTC (inside quiet hours)
        let nightReading = ProviderReading(quota: nightQuota, source: src, generatedAt: nightNow, origin: .collector)
        let planNight = RefillAlertPlanner.plan(
            rules: [rule], readingsByKey: ["codex": nightReading],
            quietHours: qh, dedupe: RefillAlertDedupeLedger(),
            macIsSilent: false, now: nightNow, calendar: cal
        )
        #expect(planNight.schedule.isEmpty)
        #expect(planNight.cancelIdentifiers.count == 2)

        // 4. Stale / silent Mac cancels all alerts (never falsely claims replenishment).
        let planSilent = RefillAlertPlanner.plan(
            rules: [rule], readingsByKey: ["codex": reading],
            quietHours: qh, dedupe: RefillAlertDedupeLedger(),
            macIsSilent: true, now: baseNow, calendar: cal
        )
        #expect(planSilent.schedule.isEmpty)
        #expect(planSilent.cancelIdentifiers.count == 2)
    }
}
