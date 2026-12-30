import Foundation

/// Banked resets the providers report themselves (today: Codex), next to the ones typed in by hand.
extension BankedReset {
    private static func safeMinuteBucket(_ date: Date) -> Int64? {
        let m = (date.timeIntervalSince1970 / 60.0).rounded(.down)
        guard m.isFinite, m >= Double(Int64.min / 2), m <= Double(Int64.max / 2) else { return nil }
        return Int64(m)
    }

    /// One row per provider and expiry minute. The ids are derived from both, so a row stays itself across syncs.
    public static func reported(by quotas: [ProviderQuota]) -> [Self] {
        quotas.flatMap { q -> [Self] in
            let validDates = (q.bankedResets ?? []).compactMap { d -> (Int64, Date)? in
                guard let bucket = safeMinuteBucket(d) else { return nil }
                return (bucket, d)
            }
            return Dictionary(grouping: validDates, by: \.0)
                .map { minute, pairs in
                    let dates = pairs.map(\.1)
                    return Self(id: reportedID(q.selectionID, minute), provider: q.name, accountID: q.accountID, count: dates.count, date: dates.min()!,
                                includesTime: true, timeZone: .current)
                }
        }
        .sorted { ($0.date, $0.provider) < ($1.date, $1.provider) }
    }

    /// Hand-entered resets no provider reports. A reported one replaces its hand-entered copy, whatever its count:
    /// the provider knows how many are left.
    public static func unreported(_ manual: [Self], reported: [Self]) -> [Self] {
        manual.filter { m in !reported.contains { m.isSameDeadline(as: $0) } }
    }

    private func isSameDeadline(as reported: Self) -> Bool {
        if let accountID, let reportedAccount = reported.accountID {
            guard accountID == reportedAccount else { return false }
        } else {
            guard accountID?.slot == nil, reported.accountID?.slot == nil,
                  Self.family(provider) == Self.family(reported.provider) else { return false }
        }
        if includesTime { return abs(date.timeIntervalSince(reported.date)) < 120 }
        return reported.date >= date && reported.date < expiryBoundary
    }

    /// People call Codex's resets "ChatGPT" (the plan they come with).
    private static func family(_ name: String) -> String {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return ["chatgpt", "openai", "codex cli"].contains(n) ? "codex" : n
    }

    private static func reportedID(_ p: ProviderID, _ minute: Int64) -> UUID {
        var h: UInt64 = 0xcbf2_9ce4_8422_2325                    // FNV-1a: stable across launches, unlike Hasher
        for b in p.rawValue.utf8 { h = (h ^ UInt64(b)) &* 0x0000_0100_0000_01b3 }
        let b = withUnsafeBytes(of: h.bigEndian, Array.init) + withUnsafeBytes(of: minute.bigEndian, Array.init)
        return UUID(uuid: (b[0], b[1], b[2], b[3], b[4], b[5], b[6], b[7], b[8], b[9], b[10], b[11], b[12], b[13], b[14], b[15]))
    }
}

/// The shortest honest countdown, for the menu bar: "45m", "20h", "3d". Nil once passed.
public enum CompactCountdown {
    public static func text(to date: Date, now: Date) -> String? {
        let left = date.timeIntervalSince(now)
        guard left.isFinite, left > 0 else { return nil }
        let maxDays = 365_000
        if left >= Double(maxDays) * 86_400.0 { return "\(maxDays)+d" }
        if left < 3600 { return "\(max(1, Int(left / 60)))m" }
        if left < 48 * 3600 { return "\(Int(left / 3600))h" }
        return "\(Int(left / 86_400))d"
    }
}
