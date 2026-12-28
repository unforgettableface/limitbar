import LimitBarKit
import SwiftUI

/// iOS Usage & Value tab mirroring Roomies Mac V23:
/// - Swapped headline cost ("$1", "$111", "$29") on top with "estimated" subtitle near the tokens.
/// - Duet promotional credit bar & details moved here from Limits (drops off automatically after Jan 8).
/// - Quota & plan value inferring $20/mo paid eq. for Free tiers (Muse Free) and $200/mo Max for weekly-only Devin.
struct UsageTabView: View {
    @EnvironmentObject private var store: CompanionStore
    @State private var range: Range = .week

    enum Range: String, Hashable { case today, week }

    private var readings: [ProviderReading] { store.trackedReadings }

    private var cliReadings: [ProviderReading] {
        readings.filter {
            $0.quota.kind == .cli || $0.id == .claude || $0.id == .codex || $0.id == .gemini
                || $0.id == .grok || $0.id == .copilot || $0.id == .kiro || $0.id == .amp
        }
    }

    private var webReadings: [ProviderReading] {
        readings.filter { $0.quota.kind == .web }
    }

    private func isStaleOrUnavailable(_ r: ProviderReading) -> Bool {
        !r.quota.hasReading || r.freshness(now: store.now) >= .stale
    }

    private func quotaWeeklyEstimate(for r: ProviderReading) -> (usd: Double, monthly: Double, inferred: Bool, isFreeQuota: Bool, inferredTierName: String?)? {
        guard !isStaleOrUnavailable(r) else { return nil }
        let q = r.quota
        let hasDaily = q.windows.contains(where: { $0.period == .day })
        if let weekWin = q.windows.first(where: { $0.period == .week }), !weekWin.resetPassed(at: store.now), let pct = weekWin.usedPercent {
            return UsageCost.quotaWeeklyShareUSD(
                vendorRaw: r.id.rawValue,
                plan: q.plan ?? "",
                weeklyUsedPercent: pct,
                hasDailyWindow: hasDaily
            )
        }
        if let monthWin = q.windows.first(where: { $0.period == .month }), !monthWin.resetPassed(at: store.now), let pct = monthWin.usedPercent,
           let val = UsageCost.planValuation(vendorRaw: r.id.rawValue, plan: q.plan ?? "", hasDailyWindow: hasDaily) {
            let scaled = (val.monthly * min(max(pct, 0), 100) / 100.0) * (7.0 / 30.4375)
            return (scaled, val.monthly, val.inferred, val.isFreeQuota, val.inferredTierName)
        }
        return nil
    }

    private func cliEstimate(for r: ProviderReading) -> (usd: Double, tokens: Int?, calls: Int?, planLine: String, isStale: Bool) {
        let q = r.quota
        let planText = q.plan ?? q.product ?? ""
        if isStaleOrUnavailable(r) {
            return (0, nil, nil, planText, true)
        }
        if let synced = SyncedUsageSummary.from(balances: q.balances) {
            let tokens = range == .week ? synced.weekTokens : synced.todayTokens
            let calls = range == .week ? synced.weekCalls : synced.todayCalls
            let usd = range == .week ? synced.weekUSD : synced.todayUSD
            return (usd, tokens, calls, planText, false)
        }
        // Fallback aligned with AmbientIntelligence.usageHistory: scale monthly pools by 7/30.4375
        let share = quotaWeeklyEstimate(for: r)
        let usd = (share?.usd ?? 0) * (range == .week ? 1.0 : 1.0 / 7.0)
        return (usd, nil, nil, planText, false)
    }

    private func webShare(for r: ProviderReading) -> (usd: Double, monthly: Double, inferred: Bool, isFreeQuota: Bool, inferredTierName: String?)? {
        quotaWeeklyEstimate(for: r)
    }

    private var totalValueUSD: Double {
        let cliSum = cliReadings.reduce(0.0) { $0 + cliEstimate(for: $1).usd }
        let webSum = webReadings.reduce(0.0) { sum, r in
            let wk = webShare(for: r)?.usd ?? 0
            return sum + (range == .week ? wk : wk / 7.0)
        }
        return cliSum + webSum
    }

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 12) {
                summaryCard

                ForEach(cliReadings) { r in
                    cliCard(r)
                }

                if !webReadings.isEmpty {
                    quotaCostsCard
                }

                if readings.isEmpty {
                    Text("No tracked providers yet")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(16)
                        .phoneGlassCard()
                }

                Color.clear.frame(height: 64)
            }
            .padding(.horizontal, 16)
            .padding(.top, 6)
        }
        .refreshable { await store.sync(reason: "pull") }
    }

    private var summaryCard: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(UsageCost.formatWholeUSD(totalValueUSD))
                        .font(.system(size: 24, weight: .bold, design: .rounded).monospacedDigit())
                        .tracking(-0.5)
                    Text("estimated")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Text(range == .week ? "Last 7 days · all providers" : "Today · all providers")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            PhoneSegmented(
                items: [(Range.today, "Today", nil), (Range.week, "7 days", nil)],
                selection: $range,
                height: 28,
                font: 12
            )
            .fixedSize()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .phoneGlassCard(cornerRadius: 20)
    }

    private func cliCard(_ r: ProviderReading) -> some View {
        let q = r.quota
        let est = cliEstimate(for: r)
        let duetBalance: QuotaBalance? = (r.id == .claude && store.now < ClaudeDuetMerge.promoCutoff)
            ? q.balances.first(where: ClaudeDuetMerge.isDuetPromoBalance)
            : nil
        let duetWindow: QuotaWindow? = (r.id == .claude && store.now < ClaudeDuetMerge.promoCutoff)
            ? q.windows.first(where: ClaudeDuetMerge.isDuetWindow)
            : nil

        let planSubtitle: String = {
            guard !est.planLine.isEmpty else { return q.product ?? "" }
            if let m = UsageCost.planMonthlyUSD(vendorRaw: r.id.rawValue, plan: q.plan ?? ""), m.monthly > 0, !m.inferred {
                return "\(est.planLine) · $\(Int(m.monthly))/mo"
            }
            return est.planLine
        }()

        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 10) {
                PhoneVendorMark(id: r.id, size: 22)
                VStack(alignment: .leading, spacing: 1) {
                    Text(q.name)
                        .font(.headline)
                    if !planSubtitle.isEmpty {
                        Text(planSubtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 8)
                VStack(alignment: .trailing, spacing: 1) {
                    Text(UsageCost.formatWholeUSD(est.usd))
                        .font(.system(size: 20, weight: .bold, design: .rounded).monospacedDigit())
                        .tracking(-0.4)
                    if let tokens = est.tokens {
                        Text("\(UsageCost.compactTokenCount(tokens)) · estimated")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    } else {
                        Text("estimated")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            if let calls = est.calls, calls > 0 {
                HStack {
                    Text(range == .week ? "7-day API activity" : "Today API activity")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text("\(calls.formatted()) calls")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }

            if duetBalance != nil || duetWindow != nil {
                Divider().opacity(0.45)
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Duet promotional credit")
                            .font(.caption.weight(.semibold))
                        Spacer()
                        if let pct = duetWindow?.usedPercent ?? duetBalance?.usedPercent {
                            Text("\(QuotaFormat.percent(pct)) used")
                                .font(.caption.weight(.semibold).monospacedDigit())
                                .foregroundStyle(Color.roomClaude)
                        }
                    }
                    if let pct = duetWindow?.usedPercent ?? duetBalance?.usedPercent {
                        PhoneQuotaTrack(fraction: pct / 100.0, providerID: .claude, hot: pct >= 90, height: 5)
                    }
                    if let b = duetBalance {
                        let detail = [b.value, b.footnote].compactMap { $0 }.joined(separator: " · ")
                        Text(detail)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 13)
        .phoneGlassCard(cornerRadius: 20)
    }

    private var quotaCostsCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Quota & plan value")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Text(range == .week ? "weekly share" : "daily share")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 8)

            ForEach(Array(webReadings.enumerated()), id: \.element.id) { idx, r in
                if idx > 0 {
                    Divider().opacity(0.4).padding(.leading, 46)
                }
                quotaRow(r)
            }
        }
        .padding(.bottom, 6)
        .phoneGlassCard(cornerRadius: 20)
    }

    private func quotaRow(_ r: ProviderReading) -> some View {
        let q = r.quota
        let share = webShare(for: r)
        let scaledUSD = (share?.usd ?? 0) * (range == .week ? 1.0 : 1.0 / 7.0)
        let dollarBalance = q.balances.first(where: { !SyncedUsageSummary.isInternalBalance($0) && $0.value.contains("$") })
        let nonDollarBalance = q.balances.first(where: { !SyncedUsageSummary.isInternalBalance($0) && !$0.value.contains("$") })

        var summaryParts: [String] = []
        if let plan = q.plan, !plan.isEmpty {
            summaryParts.append(plan)
        } else if let inferredTier = share?.inferredTierName {
            summaryParts.append("\(inferredTier) est.")
        }
        let winSummary = q.windows.prefix(2).compactMap { w -> String? in
            guard !w.resetPassed(at: store.now), let u = w.usedPercent else { return nil }
            let tag = w.period == .fiveHour ? "5h" : w.period == .day ? "day" : (w.period == .month ? "mo" : "wk")
            return "\(QuotaFormat.percent(u)) \(tag)"
        }.joined(separator: " · ")
        if !winSummary.isEmpty { summaryParts.append(winSummary) }
        if let b = nonDollarBalance { summaryParts.append(b.value) }

        let stale = isStaleOrUnavailable(r)
        let primaryCost: String
        let secondaryCost: String?
        if stale {
            primaryCost = "—"
            secondaryCost = r.quota.hasReading ? r.freshness(now: store.now).label : QuotaFormat.status(q)
        } else if let share {
            primaryCost = UsageCost.formatWholeUSD(scaledUSD)
            if let dollarBalance {
                secondaryCost = "estimated · \(dollarBalance.value)"
            } else if share.isFreeQuota {
                secondaryCost = "estimated · $\(Int(share.monthly))/mo eq."
            } else {
                secondaryCost = "estimated · $\(Int(share.monthly))/mo"
            }
        } else if let dollarBalance {
            primaryCost = dollarBalance.value
            secondaryCost = dollarBalance.label
        } else {
            primaryCost = "—"
            secondaryCost = q.status == .ok ? "Quota only" : QuotaFormat.status(q)
        }

        return HStack(alignment: .center, spacing: 10) {
            PhoneVendorMark(id: r.id, size: 20)
            VStack(alignment: .leading, spacing: 2) {
                Text(q.name)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Text(summaryParts.isEmpty ? (q.product ?? "") : summaryParts.joined(separator: " · "))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 1) {
                Text(primaryCost)
                    .font(.system(size: 18, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(stale ? Color.orange : Color.primary)
                    .lineLimit(1)
                if let sub = secondaryCost {
                    Text(sub)
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(stale ? Color.orange : Color.secondary)
                        .lineLimit(1)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 9)
    }
}
