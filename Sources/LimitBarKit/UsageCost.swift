import Foundation

/// Per-model token totals broken down by billing bucket so API-equivalent estimates
/// reflect cached input discounts rather than multiplying total tokens by uncached rates.
public struct TokenBreakdown: Codable, Equatable, Sendable {
    public var tokens: Int
    public var inputTokens: Int
    public var cacheWriteTokens: Int
    public var cacheReadTokens: Int
    public var outputTokens: Int

    public init(tokens: Int = 0, inputTokens: Int = 0, cacheWriteTokens: Int = 0,
                cacheReadTokens: Int = 0, outputTokens: Int = 0) {
        self.tokens = tokens
        self.inputTokens = inputTokens
        self.cacheWriteTokens = cacheWriteTokens
        self.cacheReadTokens = cacheReadTokens
        self.outputTokens = outputTokens
    }
}

/// USD per 1 million tokens for each token bucket, plus a blended fallback rate when a log
/// only records a single combined token total.
public struct ModelRates: Equatable, Sendable {
    public var input: Double
    public var cacheWrite: Double
    public var cacheRead: Double
    public var output: Double
    public var blended: Double

    public init(input: Double, cacheWrite: Double, cacheRead: Double, output: Double, blended: Double) {
        self.input = input
        self.cacheWrite = cacheWrite
        self.cacheRead = cacheRead
        self.output = output
        self.blended = blended
    }
}

/// Estimated API-equivalent costs for token-logged CLIs and weekly plan-share estimates
/// for quota-only subscription providers. All estimates are labeled approximately (`~`).
public enum UsageCost {
    /// Matches December 2026 and prior model families case-insensitively.
    /// Cross-vendor model checks run before vendor defaults so Claude/GPT models run inside
    /// Antigravity still use their actual model rates.
    public static func rates(vendorRaw: String, model: String) -> ModelRates {
        let m = model.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let v = vendorRaw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        // --- Claude family ---
        if m.contains("opus") {
            if hasGeneration(m, ["5", "6"]) {
                return ModelRates(input: 4.00, cacheWrite: 5.00, cacheRead: 0.20, output: 20.00, blended: 6.00)
            }
            return ModelRates(input: 5.00, cacheWrite: 6.25, cacheRead: 0.50, output: 25.00, blended: 7.50)
        }
        if m.contains("sonnet") {
            if hasGeneration(m, ["5", "6"]) {
                return ModelRates(input: 2.00, cacheWrite: 2.50, cacheRead: 0.10, output: 10.00, blended: 3.00)
            }
            return ModelRates(input: 3.00, cacheWrite: 3.75, cacheRead: 0.30, output: 15.00, blended: 4.50)
        }
        if m.contains("haiku") {
            if hasGeneration(m, ["5", "6"]) {
                return ModelRates(input: 0.30, cacheWrite: 0.375, cacheRead: 0.03, output: 1.50, blended: 0.45)
            }
            return ModelRates(input: 1.00, cacheWrite: 1.25, cacheRead: 0.10, output: 5.00, blended: 1.50)
        }

        // --- OpenAI / Codex family ---
        if m.contains("astra") {
            return ModelRates(input: 8.00, cacheWrite: 10.00, cacheRead: 0.40, output: 40.00, blended: 12.00)
        }
        if m.contains("sol") {
            return ModelRates(input: 2.00, cacheWrite: 2.50, cacheRead: 0.10, output: 10.00, blended: 3.00)
        }
        if m.contains("terra") {
            return ModelRates(input: 1.00, cacheWrite: 1.25, cacheRead: 0.05, output: 5.00, blended: 1.50)
        }
        if m.contains("luna") || m.contains("nano") {
            return ModelRates(input: 0.10, cacheWrite: 0.125, cacheRead: 0.01, output: 0.50, blended: 0.15)
        }
        if m.contains("mini") && (m.contains("gpt") || m.contains("o4") || m.contains("o3") || m.contains("o1") || m.contains("codex") || v == "codex") {
            return ModelRates(input: 0.25, cacheWrite: 0.30, cacheRead: 0.025, output: 2.00, blended: 0.50)
        }
        if m.contains("gpt-5") || m.contains("gpt-6") || m.contains("codex") || m.contains("o3") || m.contains("o1") || m.contains("gpt-4") {
            return ModelRates(input: 1.25, cacheWrite: 1.50, cacheRead: 0.125, output: 10.00, blended: 2.50)
        }

        // --- Google Gemini / Antigravity family ---
        if m.contains("carbon") || (m.contains("gemini-4") && m.contains("pro")) {
            return ModelRates(input: 4.00, cacheWrite: 5.00, cacheRead: 0.20, output: 20.00, blended: 6.00)
        }
        if m.contains("hydrogen") || (m.contains("gemini-4") && m.contains("flash")) {
            return ModelRates(input: 1.50, cacheWrite: 1.875, cacheRead: 0.075, output: 7.50, blended: 2.25)
        }
        if m.contains("gemini-3") && m.contains("flash") {
            return ModelRates(input: 0.75, cacheWrite: 0.95, cacheRead: 0.075, output: 3.75, blended: 1.20)
        }
        if m.contains("lite") {
            return ModelRates(input: 0.15, cacheWrite: 0.20, cacheRead: 0.015, output: 0.60, blended: 0.25)
        }
        if m.contains("flash") {
            return ModelRates(input: 0.30, cacheWrite: 0.375, cacheRead: 0.03, output: 2.50, blended: 0.60)
        }
        if m.contains("gemini") || (v == "gemini" && (m.contains("pro") || m.contains("ultra"))) {
            return ModelRates(input: 1.25, cacheWrite: 1.50, cacheRead: 0.125, output: 10.00, blended: 2.50)
        }

        // --- xAI Grok family ---
        if m.contains("grok") || v == "grok" {
            if m.contains("mini") || m.contains("fast") {
                return ModelRates(input: 0.30, cacheWrite: 0.375, cacheRead: 0.075, output: 0.50, blended: 0.38)
            }
            return ModelRates(input: 3.00, cacheWrite: 3.75, cacheRead: 0.75, output: 15.00, blended: 5.00)
        }

        // --- Vendor defaults for unknown future model IDs ---
        switch v {
        case "claude", "duet":
            return ModelRates(input: 2.00, cacheWrite: 2.50, cacheRead: 0.10, output: 10.00, blended: 3.00)
        case "codex":
            return ModelRates(input: 1.25, cacheWrite: 1.50, cacheRead: 0.125, output: 10.00, blended: 2.50)
        case "gemini":
            return ModelRates(input: 1.25, cacheWrite: 1.50, cacheRead: 0.125, output: 10.00, blended: 2.50)
        default:
            return ModelRates(input: 2.00, cacheWrite: 2.50, cacheRead: 0.20, output: 10.00, blended: 3.00)
        }
    }

    public static func estimateTokensUSD(vendorRaw: String, model: String, breakdown b: TokenBreakdown) -> Double {
        let r = rates(vendorRaw: vendorRaw, model: model)
        let partsSum = Double(max(0, b.inputTokens))
            + Double(max(0, b.cacheWriteTokens))
            + Double(max(0, b.cacheReadTokens))
            + Double(max(0, b.outputTokens))
        if partsSum > 0 {
            let cost = (Double(max(0, b.inputTokens)) * r.input
                + Double(max(0, b.cacheWriteTokens)) * r.cacheWrite
                + Double(max(0, b.cacheReadTokens)) * r.cacheRead
                + Double(max(0, b.outputTokens)) * r.output) / 1_000_000.0
            return cost.isFinite ? max(0, cost) : 0
        }
        if b.tokens > 0 {
            let cost = Double(b.tokens) * r.blended / 1_000_000.0
            return cost.isFinite ? max(0, cost) : 0
        }
        return 0
    }

    public static func planMonthlyUSD(vendorRaw: String, plan: String) -> (monthly: Double, inferred: Bool)? {
        let v = vendorRaw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let p = plan.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if p.contains("free") { return (0, false) }
        if p.contains("ultra") { return (250, false) }
        if p.contains("chatgpt pro") || (v == "codex" && p == "pro") { return (200, false) }
        if p.contains("max") && v == "devin" { return (200, false) }
        if p.contains("maximum") || (p.contains("max") && v == "muse") { return (100, false) }
        if p.contains("max") { return (100, false) }
        if p.contains("team") { return (80, false) }
        if p.contains("google ai plus") { return (10, false) }
        if p.contains("pro") || p.contains("plus") || p.contains("power") || p.contains("core") { return (20, false) }
        if p.isEmpty && v == "devin" { return (20, true) }
        return nil
    }

    public static func quotaWeeklyShareUSD(vendorRaw: String, plan: String, weeklyUsedPercent: Double?) -> (usd: Double, monthly: Double, inferred: Bool)? {
        guard let p = planMonthlyUSD(vendorRaw: vendorRaw, plan: plan),
              let pct = weeklyUsedPercent, pct.isFinite, pct >= 0 else { return nil }
        let weeklyBudget = p.monthly * 12.0 / 52.0
        let clamped = min(max(pct, 0), 100)
        return (weeklyBudget * clamped / 100.0, p.monthly, p.inferred)
    }

    public static func formatUSD(_ amount: Double, approximate: Bool = true) -> String {
        guard amount.isFinite, amount > 0 else { return "$0.00" }
        if amount < 0.005 { return "$0.00" }
        if amount < 0.01 { return "< $0.01" }
        let pfx = approximate ? "~" : ""
        if amount >= 1000 { return String(format: "%@$%.0f", pfx, amount) }
        return String(format: "%@$%.2f", pfx, amount)
    }

    private static func hasGeneration(_ model: String, _ gens: [String]) -> Bool {
        for g in gens {
            if model.contains("-\(g)") || model.contains(" \(g)") || model.contains("_\(g)") { return true }
        }
        return false
    }
}
