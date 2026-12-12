import Foundation
import Testing
@testable import LimitBarKit

@Suite struct V20PanelFeaturesTests {
    @Test func antigravityHidesSingleGeminiGroupSubtitle() {
        #expect(!AntigravityWindowDisplay.showsModelGroups(labels: ["Gemini Models", "Gemini Models"]))
        #expect(!AntigravityWindowDisplay.showsModelGroups(labels: ["Gemini Models"]))
        #expect(AntigravityWindowDisplay.rowTitle(label: "Gemini Models", short: "w", showGroups: false) == "Week")
        #expect(AntigravityWindowDisplay.rowTitle(label: "Gemini Models", short: "5h", showGroups: false) == "5-hour")
    }

    @Test func antigravityShowsModelGroupsWhenClaudeOrGPTSpawns() {
        let withClaude = ["Gemini Models", "Gemini Models", "Claude Models"]
        #expect(AntigravityWindowDisplay.showsModelGroups(labels: withClaude))
        #expect(AntigravityWindowDisplay.rowTitle(label: "Gemini Models", short: "w", showGroups: true) == "Gemini Models")
        #expect(AntigravityWindowDisplay.rowTitle(label: "Claude Models", short: "w", showGroups: true) == "Claude Models")

        let withGPT = ["Gemini Models", "GPT Models"]
        #expect(AntigravityWindowDisplay.showsModelGroups(labels: withGPT))

        let multipleGemini = ["Gemini Pro", "Gemini Flash"]
        #expect(AntigravityWindowDisplay.showsModelGroups(labels: multipleGemini))
    }

    @Test func claudeCacheHeavyTokenCostEstimation() {
        // 300M cache read + 2M cache write + 1M input + 500k output on Opus 5.5:
        // (1 * 4.0) + (2 * 5.0) + (300 * 0.20) + (0.5 * 20.0) = 4 + 10 + 60 + 10 = $84.00
        let opus = TokenBreakdown(tokens: 303_500_000, inputTokens: 1_000_000,
                                  cacheWriteTokens: 2_000_000, cacheReadTokens: 300_000_000,
                                  outputTokens: 500_000)
        let opusCost = UsageCost.estimateTokensUSD(vendorRaw: "claude", model: "claude-opus-5-5", breakdown: opus)
        #expect(abs(opusCost - 84.0) < 0.01)

        // Sonnet 5.5: 300M cache read = $30.00 (not $600+)
        let sonnet = TokenBreakdown(tokens: 300_000_000, cacheReadTokens: 300_000_000)
        let sonnetCost = UsageCost.estimateTokensUSD(vendorRaw: "claude", model: "claude-sonnet-5-5", breakdown: sonnet)
        #expect(abs(sonnetCost - 30.0) < 0.01)

        // Haiku 5.5: 10M cache read + 1M output = 0.30 + 1.50 = $1.80
        let haiku = TokenBreakdown(tokens: 11_000_000, cacheReadTokens: 10_000_000, outputTokens: 1_000_000)
        let haikuCost = UsageCost.estimateTokensUSD(vendorRaw: "claude", model: "claude-haiku-5-5", breakdown: haiku)
        #expect(abs(haikuCost - 1.80) < 0.01)
    }

    @Test func codexGeminiAndGrokCostEstimation() {
        // GPT-6.3 Astra: 1M input ($8) + 10M cached ($4) + 0.5M output ($20) = $32
        let astra = TokenBreakdown(tokens: 11_500_000, inputTokens: 1_000_000, cacheReadTokens: 10_000_000, outputTokens: 500_000)
        #expect(abs(UsageCost.estimateTokensUSD(vendorRaw: "codex", model: "gpt-6.3-astra", breakdown: astra) - 32.0) < 0.01)

        // GPT-6.2 Sol: 2M input ($4) + 20M cached ($2) + 1M output ($10) = $16
        let sol = TokenBreakdown(tokens: 23_000_000, inputTokens: 2_000_000, cacheReadTokens: 20_000_000, outputTokens: 1_000_000)
        #expect(abs(UsageCost.estimateTokensUSD(vendorRaw: "codex", model: "gpt-6.2-sol", breakdown: sol) - 16.0) < 0.01)

        // Gemini 4 Carbon: 1M input ($4) + 5M cached ($1) + 0.25M output ($5) = $10
        let carbon = TokenBreakdown(tokens: 6_250_000, inputTokens: 1_000_000, cacheReadTokens: 5_000_000, outputTokens: 250_000)
        #expect(abs(UsageCost.estimateTokensUSD(vendorRaw: "gemini", model: "gemini-4-carbon", breakdown: carbon) - 10.0) < 0.01)

        // Cross-vendor model inside Antigravity uses Claude rates, not Gemini fallback
        let agyOpus = TokenBreakdown(tokens: 1_000_000, inputTokens: 1_000_000)
        #expect(abs(UsageCost.estimateTokensUSD(vendorRaw: "gemini", model: "claude-opus-5-5", breakdown: agyOpus) - 4.0) < 0.01)

        // Grok total-only fallback uses blended $5.00 / MTok
        let grok = TokenBreakdown(tokens: 2_000_000)
        #expect(abs(UsageCost.estimateTokensUSD(vendorRaw: "grok", model: "grok-4", breakdown: grok) - 10.0) < 0.01)
    }

    @Test func quotaWeeklyShareAndFormatting() throws {
        let pro = try #require(UsageCost.quotaWeeklyShareUSD(vendorRaw: "geminiapp", plan: "Google AI Pro", weeklyUsedPercent: 26.0))
        #expect(pro.monthly == 20)
        #expect(!pro.inferred)
        #expect(!pro.isFreeQuota)
        #expect(abs(pro.usd - (20.0 * 12.0 / 52.0 * 0.26)) < 0.001)

        // Muse Free infers out-of-pocket $20/mo paid equivalent instead of $0.00
        let free = try #require(UsageCost.quotaWeeklyShareUSD(vendorRaw: "muse", plan: "Muse Free", weeklyUsedPercent: 33.0))
        #expect(free.monthly == 20)
        #expect(free.inferred)
        #expect(free.isFreeQuota)
        #expect(abs(free.usd - (20.0 * 12.0 / 52.0 * 0.33)) < 0.001)

        // Devin blank plan without daily cap (weekly-only) infers $200/mo Max
        let devinMax = try #require(UsageCost.quotaWeeklyShareUSD(vendorRaw: "devin", plan: "", weeklyUsedPercent: 64.0, hasDailyWindow: false))
        #expect(devinMax.monthly == 200)
        #expect(devinMax.inferred)
        #expect(devinMax.inferredTierName == "Max")
        #expect(abs(devinMax.usd - (200.0 * 12.0 / 52.0 * 0.64)) < 0.001)

        // Devin blank plan with daily cap infers $20/mo Pro
        let devinPro = try #require(UsageCost.quotaWeeklyShareUSD(vendorRaw: "devin", plan: "", weeklyUsedPercent: 63.0, hasDailyWindow: true))
        #expect(devinPro.monthly == 20)
        #expect(devinPro.inferred)
        #expect(devinPro.inferredTierName == "Pro")
        #expect(abs(devinPro.usd - (20.0 * 12.0 / 52.0 * 0.63)) < 0.001)

        #expect(UsageCost.formatUSD(0) == "$0.00")
        #expect(UsageCost.formatUSD(0.002) == "$0.00")
        #expect(UsageCost.formatUSD(0.007) == "< $0.01")
        #expect(UsageCost.formatUSD(14.82) == "~$14.82")
        #expect(UsageCost.formatUSD(78.78, approximate: false) == "$78.78")
        #expect(UsageCost.formatUSD(1245.5) == "~$1246")
    }
}
