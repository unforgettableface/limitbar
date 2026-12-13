import Foundation

/// Claude Duet shares the Claude plan's limits, so the iPhone shows one Claude card: Claude's own windows once,
/// plus Duet's own extras (its promotional credit). The Mac panel does the same with `mergedClaudeSnapshot`.
public enum ClaudeDuetMerge {
    /// Jan 8, 2027 11:59:59 PM PT (`2027-01-09T08:00:00Z`), matching Mac `DuetPromo.fallbackPromoCutoff`.
    public static let promoCutoff = Date(timeIntervalSince1970: 1_799_481_600)

    public static func isDuetPromoBalance(_ b: QuotaBalance) -> Bool {
        b.label.trimmingCharacters(in: .whitespacesAndNewlines)
            .caseInsensitiveCompare("Promotional credit") == .orderedSame
    }

    public static func isDuetWindow(_ w: QuotaWindow) -> Bool {
        w.period == .credit || w.label.trimmingCharacters(in: .whitespacesAndNewlines)
            .caseInsensitiveCompare("Duet") == .orderedSame
    }

    /// Folds a Duet reading into the Claude reading when both are present; Duet alone is shown as Claude.
    /// Automatically drops Duet windows and promotional credit balances once `promoCutoff` passes.
    /// The merged card has no fixed headline, so its ring shows the most-used window.
    public static func apply(_ readings: [ProviderReading], now: Date = Date()) -> [ProviderReading] {
        let promoActive = now < promoCutoff
        if !promoActive {
            return readings.compactMap { reading in
                if reading.id == .duet { return nil }
                guard reading.id == .claude else { return reading }
                var c = reading
                c.quota.windows.removeAll(where: isDuetWindow)
                c.quota.balances.removeAll(where: isDuetPromoBalance)
                if let h = c.quota.headlineWindowID, !c.quota.windows.contains(where: { $0.id == h }) {
                    c.quota.headlineWindowID = c.quota.windows.first?.id
                }
                return c
            }
        }
        guard let di = readings.firstIndex(where: { $0.id == .duet }) else { return readings }
        var out = readings
        let duet = out.remove(at: di)
        guard let ci = out.firstIndex(where: { $0.id == .claude }), out[ci].quota.hasReading else {
            if let ci = out.firstIndex(where: { $0.id == .claude }) {
                // Claude has nothing to show: Duet's reading takes its place under Claude's name.
                var d = duet
                d.quota.id = .claude
                d.quota.name = out[ci].quota.name
                out[ci] = duet.quota.hasReading ? d : out[ci]
                return out
            }
            var d = duet
            d.quota.id = .claude
            d.quota.name = "Claude"
            out.insert(d, at: min(di, out.count))
            return out
        }
        guard duet.quota.hasReading else { return out }
        var claude = out[ci]
        let periods = Set(claude.quota.windows.map(\.period))
        let extras = duet.quota.windows.filter { !periods.contains($0.period) }
        var ids = Set(claude.quota.windows.map(\.id))
        for var w in extras {
            if ids.contains(w.id) { w.id = "duet-\(w.id)" }
            ids.insert(w.id)
            claude.quota.windows.append(w)
        }
        var seenBalances = Set(claude.quota.balances.map { $0.label.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() })
        for b in duet.quota.balances {
            let key = b.label.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if seenBalances.insert(key).inserted {
                claude.quota.balances.append(b)
            }
        }
        if !extras.isEmpty { claude.quota.headlineWindowID = nil }
        out[ci] = claude
        return out
    }

    /// A tracked list may name Duet; on the merged dashboard that is the Claude card.
    public static func tracked(_ ids: [ProviderID]) -> [ProviderID] {
        var seen = Set<ProviderID>()
        return ids.map { $0 == .duet ? .claude : $0 }.filter { seen.insert($0).inserted }
    }
}
