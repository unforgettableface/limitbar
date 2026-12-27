import Foundation
import Testing
@testable import LimitBarKit

@Suite("Provider parsers (Copilot, Kiro, Cursor)")
struct ProviderParserTests {
    private let now = Date(timeIntervalSince1970: 1_798_267_800) // 2026-12-26T06:50:00Z

    @Test func copilotFreeLimitedDropsZeroEntitlementPremiumAndReadsChatAndCompletions() {
        let json = """
        {
          "access_type_sku": "free_limited_copilot",
          "copilot_plan": "individual",
          "quota_reset_date": "2027-01-01",
          "quota_reset_date_utc": "2027-01-01T00:00:00.000Z",
          "quota_snapshots": {
            "chat": { "has_quota": true, "unlimited": false, "entitlement": 200, "remaining": 150, "percent_remaining": 75.0, "timestamp_utc": "2026-12-26T06:49:00.000Z" },
            "completions": { "has_quota": true, "unlimited": false, "entitlement": 2000, "remaining": 1800, "percent_remaining": 90.0, "timestamp_utc": "2026-12-26T06:49:00.000Z" },
            "premium_interactions": { "has_quota": false, "unlimited": false, "entitlement": 0, "remaining": 0, "percent_remaining": 0.0, "timestamp_utc": "2026-12-26T06:49:00.000Z" }
          }
        }
        """
        let parsed = CopilotUsageParser.parse(Data(json.utf8), now: now)
        #expect(parsed.status == .ok)
        #expect(parsed.plan == "Copilot Free")
        #expect(parsed.windows.count == 2)
        #expect(parsed.windows.map(\.label) == ["Copilot Chat", "Code completions"])
        #expect(parsed.windows[0].usedPercent == 25.0)
        #expect(parsed.windows[1].usedPercent == 10.0)
        #expect(parsed.headlineIndex == 0)
        #expect(parsed.notes.contains { $0.contains("Premium requests") })
        #expect(parsed.windows[0].resetsAt != nil)
    }

    @Test func copilotUnlimitedShowsBalanceInsteadOfFakeZeroBar() {
        let json = """
        {
          "access_type_sku": "copilot_for_enterprise",
          "copilot_plan": "enterprise",
          "quota_reset_date_utc": "2027-01-01T00:00:00.000Z",
          "quota_snapshots": {
            "chat": { "has_quota": true, "unlimited": true },
            "premium_interactions": { "has_quota": true, "unlimited": false, "entitlement": 1000, "remaining": 400, "percent_remaining": 40.0 }
          }
        }
        """
        let parsed = CopilotUsageParser.parse(Data(json.utf8), now: now)
        #expect(parsed.status == .ok)
        #expect(parsed.plan == "Copilot Enterprise")
        #expect(parsed.windows.count == 1)
        #expect(parsed.windows[0].label == "Premium requests")
        #expect(parsed.windows[0].usedPercent == 60.0)
        #expect(parsed.balances.contains { $0.label == "Copilot Chat" && $0.value == "Unlimited" && $0.usedPercent == nil })
    }

    @Test func copilotSignedOutAndEmptyQuotaRefuseFakeAvailability() {
        let authErr = CopilotUsageParser.parse(Data("not logged into any GitHub hosts. Run: gh auth login".utf8), now: now)
        #expect(authErr.status == .signedOut)

        let noQuota = """
        { "copilot_plan": "individual", "quota_snapshots": { "premium_interactions": { "has_quota": false, "entitlement": 0 } } }
        """
        let emptyParsed = CopilotUsageParser.parse(Data(noQuota.utf8), now: now)
        #expect(emptyParsed.status == .failed)
        #expect(emptyParsed.windows.isEmpty)
    }

    @Test func kiroTextSeparatesMonthlyResetFromBonusCreditExpiry() {
        let text = """
        \u{1B}[1mKiro Pro\u{1B}[0m
        Monthly credits: 120 / 500 used
        Resets on Jan 1, 2027
        Bonus credits: 80 / 200 remaining · expires Jan 15, 2027
        Overage: $4.50
        """
        let parsed = KiroUsageParser.parse(text, now: now, timeZone: TimeZone(identifier: "UTC")!)
        #expect(parsed.status == .ok)
        #expect(parsed.plan == "Kiro Pro")
        #expect(parsed.windows.count == 2)
        #expect(parsed.windows[0].label == "Monthly credits")
        #expect(parsed.windows[0].period == .month)
        #expect(parsed.windows[0].usedPercent == 24.0)
        #expect(parsed.windows[1].label == "Bonus credits")
        #expect(parsed.windows[1].period == .credit)
        #expect(parsed.windows[1].usedPercent == 60.0)
        #expect(parsed.promoExpiresAt != nil)
        #expect(parsed.windows[0].resetsAt != parsed.promoExpiresAt)
        #expect(parsed.balances.contains { $0.label == "Overage spend" && $0.value == "$4.50" && $0.usedPercent == nil })
    }

    @Test func kiroUnknownOutputNeverReturnsZeroOrAvailable() {
        let unknown = KiroUsageParser.parse("Kiro Pro\nUsage unavailable right now", now: now)
        #expect(unknown.status == .failed)
        #expect(unknown.windows.isEmpty)

        let signedOut = KiroUsageParser.parse("Error: Not logged in. Please run kiro-cli login", now: now)
        #expect(signedOut.status == .signedOut)
    }

    @Test func cursorSeparatesIncludedPlanOnDemandAndSubscriptionRenewal() {
        let payload: [String: Any] = [
            "membershipType": "pro",
            "billingCycleEnd": "2027-01-10T00:00:00Z",
            "individualUsage": [
                "plan": [
                    "used": 800,
                    "limit": 2000,
                    "totalPercentUsed": 40.0,
                    "autoPercentUsed": 22.0,
                    "apiPercentUsed": 58.0,
                ],
                "onDemand": [
                    "enabled": true,
                    "used": 350,
                    "limit": 5000,
                ],
            ],
            "teamUsage": ["pooled": true],
        ]
        let parsed = CursorUsageParser.parse(payload, now: now)
        #expect(parsed.status == .ok)
        #expect(parsed.plan == "Cursor Pro")
        #expect(parsed.windows.count == 3)
        #expect(parsed.windows[0].usedPercent == 40.0)
        #expect(parsed.subscriptionRenewalAt != nil)
        #expect(parsed.balances.contains { $0.label == "On-demand spend" && $0.value == "$3.50 / $50" })
        #expect(parsed.notes.contains { $0.contains("Team pooled") })
    }

    @Test func cursorMissingLimitRefusesFakeZeroCapacity() {
        let payload: [String: Any] = [
            "membershipType": "pro",
            "individualUsage": ["plan": ["used": 0, "limit": 0]],
        ]
        let parsed = CursorUsageParser.parse(payload, now: now)
        #expect(parsed.status == .failed)
        #expect(parsed.windows.isEmpty)
    }

    @Test func grokV2UsageJSONParsesPlanUsageAndRefusesNoBillingData() {
        let json = """
        {"kind":"planUsage","plan":"SuperGrok","period":"weekly","usedPercent":37.5,"resetsAtMs":1798800000000,"isUnifiedBillingUser":true}
        """
        let parsed = GrokUsageParser.parse(Data(json.utf8), now: now)
        #expect(parsed.status == .ok)
        #expect(parsed.plan == "SuperGrok")
        #expect(parsed.windows.count == 1)
        #expect(parsed.windows[0].usedPercent == 37.5)
        #expect(parsed.notes.contains { $0.contains("Unified xAI billing") })

        let signedOut = GrokUsageParser.parse(Data("Error: Not signed in. Run `grok login` to authenticate.".utf8), now: now)
        #expect(signedOut.status == .signedOut)

        let noData = GrokUsageParser.parse(Data(#"{"kind":"noBillingData"}"#.utf8), now: now)
        #expect(noData.status == .failed)
    }

    @Test func grokBotSeparatesWeeklyUsageTrialExpiryRenewalAndBankedResets() {
        let payload: [String: Any] = [
            "grokPlanLabel": "SuperGrok",
            "usagePercent": 42.0,
            "nextResetTimestampUtc": "2027-01-01T00:00:00Z",
            "billingCycleEnd": "2027-01-15T00:00:00Z",
            "hasNonZeroIncludedLimit": true,
            "isUnified": true,
            "sandTrialCredits": [
                "totalCents": 2500,
                "remainingCents": 1500,
                "expiresAt": "2027-01-05T00:00:00Z",
            ],
            "spendLimitUsage": [
                "usedCents": 450,
                "limitCents": 5000,
            ],
            "bankedResets": [
                ["expiresAt": "2027-01-03T12:00:00Z"]
            ],
        ]
        let parsed = GrokBotUsageParser.parse(payload, now: now)
        #expect(parsed.status == .ok)
        #expect(parsed.plan == "SuperGrok")
        #expect(parsed.windows.count == 2)
        #expect(parsed.windows[0].usedPercent == 42.0)
        #expect(parsed.windows[1].period == .credit)
        #expect(parsed.promoExpiresAt != nil)
        #expect(parsed.subscriptionRenewalAt != nil)
        #expect(parsed.bankedResets?.count == 1)

        let pooled = GrokBotUsageParser.parse(["usesPooledEnterpriseAllowance": true, "usagePercent": 10.0], now: now)
        #expect(pooled.status == .failed)
    }

    @Test func ampAndOpenRouterEnforceVerifiedDenominatorAndSignedOut() {
        let ampOut = AmpUsageParser.parse("Amp Free\nDaily grant: $6.50 / $10.00 remaining\nPaid credits balance: $12.00", now: now)
        #expect(ampOut.status == .ok)
        #expect(ampOut.plan == "Amp Free")
        #expect(ampOut.windows.first?.usedPercent == 35.0)
        #expect(ampOut.balances.count == 2)

        let ampSignedOut = AmpUsageParser.parse("Error: Invalid or missing API key. Run 'amp login' to authenticate.", now: now)
        #expect(ampSignedOut.status == .signedOut)

        let orOk = OpenRouterUsageParser.parse(["data": ["total_credits": 50.0, "total_usage": 12.5]], now: now)
        #expect(orOk.status == .ok)
        #expect(orOk.windows.first?.usedPercent == 25.0)
        #expect(orOk.balances.first?.value == "$37.50 left of $50.00")

        let orEmpty = OpenRouterUsageParser.parse(["data": ["total_credits": 0.0, "total_usage": 0.0]], now: now)
        #expect(orEmpty.status == .failed)
    }

    @Test func popular2026ModelsHaveExplicitRates() {
        #expect(UsageCost.rates(vendorRaw: "openrouter", model: "deepseek-r1").output == 2.19)
        #expect(UsageCost.rates(vendorRaw: "openrouter", model: "qwen-3-coder").input == 0.40)
        #expect(UsageCost.rates(vendorRaw: "openrouter", model: "kimi-k2").output == 2.50)
        #expect(UsageCost.rates(vendorRaw: "grokbot", model: "grok-4-heavy").output == 30.00)
    }
}

@Suite("Ambient Intelligence & Hard Invariants")
struct AmbientIntelligenceTests {
    private let now = Date(timeIntervalSince1970: 1_798_267_800) // 2026-12-26T06:50:00Z
    private let src = SourceDevice(id: "mac-1", name: "Mac")

    private func reading(
        id: ProviderID, name: String, status: ProviderStatus = .ok, plan: String? = nil,
        windows: [QuotaWindow] = [], balances: [QuotaBalance] = [],
        measuredAgo: TimeInterval = 120, generatedAgo: TimeInterval = 60,
        carriedOver: Bool = false, sharedWith: ProviderID? = nil,
        renewalIn: TimeInterval? = nil, promoExpiresIn: TimeInterval? = nil,
        origin: DataOrigin = .collector
    ) -> ProviderReading {
        let q = ProviderQuota(
            id: id, name: name, kind: .cli, status: status, plan: plan,
            headlineWindowID: windows.first?.id, windows: windows, balances: balances,
            measuredAt: now.addingTimeInterval(-measuredAgo), isCarriedOver: carriedOver,
            sharedWith: sharedWith,
            subscriptionRenewalAt: renewalIn.map { now.addingTimeInterval($0) },
            promoExpiresAt: promoExpiresIn.map { now.addingTimeInterval($0) }
        )
        return ProviderReading(quota: q, source: src, generatedAt: now.addingTimeInterval(-generatedAgo), origin: origin)
    }

    @Test func unknownCapacityIsNeverZeroUnlimitedOrAvailable() {
        let nilPct = reading(id: .kiro, name: "Kiro", windows: [
            QuotaWindow(id: "m", label: "Monthly", shortLabel: "m", period: .month, usedPercent: nil, resetsAt: now.addingTimeInterval(86_400))
        ])
        let resetPassed = reading(id: .codex, name: "Codex", windows: [
            QuotaWindow(id: "5h", label: "5-hour", shortLabel: "5h", period: .fiveHour, usedPercent: 10, resetsAt: now.addingTimeInterval(-60))
        ])
        let signedOut = reading(id: .grok, name: "Grok", status: .signedOut)
        let verified = reading(id: .claude, name: "Claude", windows: [
            QuotaWindow(id: "5h", label: "5-hour", shortLabel: "5h", period: .fiveHour, usedPercent: 40, resetsAt: now.addingTimeInterval(3600))
        ])

        let report = AmbientIntelligence.availableNow(readings: [nilPct, resetPassed, signedOut, verified], now: now)
        #expect(report.verifiedReady.map(\.id) == [.claude])
        #expect(report.unavailable.count == 3)
        #expect(report.recommended?.id == .claude)

        // Fleet average MUST only average verified pools (60% remaining for Claude), never diluting with 0% or 100% from unknowns.
        let fleet = AmbientIntelligence.fleetHealth(readings: [nilPct, resetPassed, signedOut, verified], now: now)
        #expect(fleet.readyCount == 1)
        #expect(fleet.unavailableCount == 3)
        #expect(fleet.verifiedAverageRemainingPercent == 60.0)
    }

    @Test func sharedQuotaPoolsAreNeverDoubleCounted() {
        let claude = reading(id: .claude, name: "Claude", plan: "Max", windows: [
            QuotaWindow(id: "5h", label: "5-hour", shortLabel: "5h", period: .fiveHour, usedPercent: 30, resetsAt: now.addingTimeInterval(3600))
        ])
        let duet = reading(id: .duet, name: "Claude Duet", plan: "Max", windows: [
            QuotaWindow(id: "5h", label: "5-hour", shortLabel: "5h", period: .fiveHour, usedPercent: 30, resetsAt: now.addingTimeInterval(3600))
        ], sharedWith: .claude)

        let fleet = AmbientIntelligence.fleetHealth(readings: [claude, duet], now: now)
        #expect(fleet.pools.count == 1)
        #expect(fleet.readyCount == 1)
        #expect(fleet.pools[0].id == .claude)

        let subs = AmbientIntelligence.subscriptionIntelligence(readings: [claude, duet], now: now)
        #expect(subs.items.count == 1)
        #expect(subs.knownMonthlySpendUSD == 100.0) // Max counted ONCE, not $200
    }

    @Test func staleTelemetryNeverImpliesGuaranteedAvailability() {
        let staleReading = reading(id: .muse, name: "Muse", windows: [
            QuotaWindow(id: "w", label: "Week", shortLabel: "w", period: .week, usedPercent: 5, resetsAt: now.addingTimeInterval(86_400))
        ], measuredAgo: 4 * 3600)
        let carriedOver = reading(id: .devin, name: "Devin", windows: [
            QuotaWindow(id: "w", label: "Week", shortLabel: "w", period: .week, usedPercent: 10, resetsAt: now.addingTimeInterval(86_400))
        ], measuredAgo: 300, carriedOver: true)

        let report = AmbientIntelligence.availableNow(readings: [staleReading, carriedOver], now: now)
        #expect(report.recommended == nil)
        #expect(report.verifiedReady.isEmpty)
        #expect(report.staleUnverified.count == 2)
        #expect(report.staleUnverified.allSatisfy { !$0.isVerifiedAvailable && $0.confidence == .stale })

        // Silent Mac downgrades even fresh readings so they are never guaranteed available.
        let freshReading = reading(id: .claude, name: "Claude", windows: [
            QuotaWindow(id: "5h", label: "5-hour", shortLabel: "5h", period: .fiveHour, usedPercent: 10, resetsAt: now.addingTimeInterval(3600))
        ])
        let silentReport = AmbientIntelligence.availableNow(readings: [freshReading], now: now, macSilent: true)
        #expect(silentReport.recommended == nil)
        #expect(silentReport.staleUnverified.count == 1)
    }

    @Test func lifecycleEventsDistinguishQuotaResetRenewalAndPromoExpiry() {
        let cursor = reading(
            id: .cursor, name: "Cursor", plan: "Cursor Pro",
            windows: [QuotaWindow(id: "m", label: "Included plan", shortLabel: "m", period: .month, usedPercent: 40, resetsAt: now.addingTimeInterval(10 * 86_400))],
            renewalIn: 10 * 86_400
        )
        let kiro = reading(
            id: .kiro, name: "Kiro", plan: "Kiro Pro",
            windows: [QuotaWindow(id: "m", label: "Monthly credits", shortLabel: "m", period: .month, usedPercent: 25, resetsAt: now.addingTimeInterval(5 * 86_400))],
            promoExpiresIn: 2 * 86_400
        )
        let banked = [BankedReset(provider: "Codex", count: 1, date: now.addingTimeInterval(3600), includesTime: true, timeZone: .gmt)]

        let events = AmbientIntelligence.lifecycleEvents(readings: [cursor, kiro], banked: banked, now: now)
        let kinds = Set(events.map(\.kind))
        #expect(kinds.contains(.quotaReset))
        #expect(kinds.contains(.subscriptionRenewal))
        #expect(kinds.contains(.promoCreditExpiry))
        // Banked reset (1h) comes first, then Kiro promo (2d), then Kiro monthly reset (5d), then Cursor reset + renewal (10d)
        #expect(events.first?.kind == .promoCreditExpiry)
        #expect(events.filter { $0.kind == .subscriptionRenewal }.count == 1)

        let expiring = AmbientIntelligence.expiringSoon(readings: [cursor, kiro], banked: banked, now: now)
        #expect(expiring.count == 2)
        #expect(expiring.allSatisfy { $0.kind == .promoCreditExpiry })
    }

    @Test func kiroMatchingBonusWindowAndPromoExpiryDeduplicateAndStaleExcludedFromUsageTotals() {
        let bonusExp = now.addingTimeInterval(34 * 3600)
        let kiro = reading(
            id: .kiro, name: "Kiro", plan: "Kiro Pro",
            windows: [
                QuotaWindow(id: "m", label: "Monthly credits", shortLabel: "m", period: .month, usedPercent: 10, resetsAt: now.addingTimeInterval(9 * 86_400)),
                QuotaWindow(id: "b", label: "Bonus credits", shortLabel: "c", period: .credit, usedPercent: 35, resetsAt: bonusExp),
            ],
            promoExpiresIn: 34 * 3600
        )
        let staleMuse = reading(
            id: .muse, name: "Muse", plan: "Muse Free",
            windows: [QuotaWindow(id: "w", label: "Week", shortLabel: "w", period: .week, usedPercent: 42, resetsAt: now.addingTimeInterval(5 * 86_400))],
            measuredAgo: 4 * 3600, carriedOver: true
        )
        // Kiro bonus window + promoExpiresAt at same timestamp must emit ONLY ONE promoCreditExpiry event
        let events = AmbientIntelligence.lifecycleEvents(readings: [kiro], banked: [], now: now)
        #expect(events.filter { $0.kind == .promoCreditExpiry }.count == 1)

        // Stale Muse must NOT be folded into Usage History USD totals
        let history = AmbientIntelligence.usageHistory(readings: [staleMuse], now: now)
        #expect(history.totalWeekUSD == 0)
        #expect(history.items.first?.confidence == .stale)
    }

    @Test func historyCalibratesBurnRateAndResetsOnRedeemedDrop() {
        var history = QuotaHistoryStore()
        let resetAt = now.addingTimeInterval(4 * 3600)
        let t1 = now.addingTimeInterval(-3600)
        let r1 = ProviderReading(
            quota: ProviderQuota(id: .codex, name: "Codex", kind: .cli, status: .ok,
                                 windows: [QuotaWindow(id: "5h", label: "5-hour", shortLabel: "5h", period: .fiveHour, usedPercent: 20, resetsAt: resetAt)],
                                 measuredAt: t1),
            source: src, generatedAt: t1, origin: .collector
        )
        let r2 = ProviderReading(
            quota: ProviderQuota(id: .codex, name: "Codex", kind: .cli, status: .ok,
                                 windows: [QuotaWindow(id: "5h", label: "5-hour", shortLabel: "5h", period: .fiveHour, usedPercent: 60, resetsAt: resetAt)],
                                 measuredAt: now),
            source: src, generatedAt: now, origin: .collector
        )
        let ok1 = history.record(readings: [r1], now: t1)
        let ok2 = history.record(readings: [r2], now: now)
        #expect(ok1)
        #expect(ok2)

        let burn = history.observedBurnPerHour(providerID: .codex, windowID: "5h", currentReset: resetAt, now: now)
        #expect(burn != nil)
        #expect(abs((burn?.ratePerHour ?? 0) - 40.0) < 0.1)
        #expect(burn?.sampleCount == 2)

        // Forecast should predict exhaustion in 1 hour (40% remaining at 40%/hr) before 4h reset!
        let forecast = AmbientIntelligence.usageForecast(readings: [r2], history: history, now: now)
        #expect(forecast.first?.confidence == .estimated)
        #expect(forecast.first?.estimatedExhaustionAt != nil)

        // A redeemed reset drops usage to 5% -> series resets cleanly, never negative burn
        let t3 = now.addingTimeInterval(600)
        let r3 = ProviderReading(
            quota: ProviderQuota(id: .codex, name: "Codex", kind: .cli, status: .ok,
                                 windows: [QuotaWindow(id: "5h", label: "5-hour", shortLabel: "5h", period: .fiveHour, usedPercent: 5, resetsAt: resetAt)],
                                 measuredAt: t3),
            source: src, generatedAt: t3, origin: .collector
        )
        let ok3 = history.record(readings: [r3], now: t3)
        #expect(ok3)
        #expect(history.observedBurnPerHour(providerID: .codex, windowID: "5h", currentReset: resetAt, now: t3) == nil)
    }

    @Test func contractV1BackwardCompatibilityDecodesOlderPayloadAndRoundTripsNewFields() throws {
        // Older v1 JSON without subscriptionRenewalAt or promoExpiresAt
        let legacyJSON = """
        {"generatedAt":"2026-12-26T06:44:00Z","origin":"collector","providers":[{"balances":[],"id":"claude","isCarriedOver":false,"kind":"cli","name":"Claude","notes":[],"status":"ok","windows":[]}],"schema":"limitbar.quota","source":{"id":"mac","name":"Mac"},"version":1}
        """
        let decoded = try QuotaCodec.decode(Data(legacyJSON.utf8))
        #expect(decoded.version == 1)
        #expect(decoded.providers[0].subscriptionRenewalAt == nil)
        #expect(decoded.providers[0].promoExpiresAt == nil)

        // New v1 payload with renewal + promo expiry round-trips cleanly
        let r = reading(id: .cursor, name: "Cursor", plan: "Cursor Pro", renewalIn: 86_400, promoExpiresIn: 3600)
        let env = QuotaEnvelope(origin: .collector, generatedAt: now, source: src, providers: [r.quota])
        let rt = try QuotaCodec.decode(try QuotaCodec.encode(env))
        #expect(rt.providers[0].subscriptionRenewalAt != nil)
        #expect(rt.providers[0].promoExpiresAt != nil)
    }
}
