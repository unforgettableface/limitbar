import Foundation

/// A banked credit expires independently of the provider's normal quota windows.
public struct BankedReset: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public var provider: String
    public var accountID: ProviderAccountID?
    public var count: Int
    public var date: Date
    public var includesTime: Bool
    public var timeZoneID: String

    public init(id: UUID = UUID(), provider: String, accountID: ProviderAccountID? = nil, count: Int = 1, date: Date,
                includesTime: Bool, timeZone: TimeZone) {
        self.id = id
        self.provider = provider.trimmingCharacters(in: .whitespacesAndNewlines)
        self.accountID = accountID
        self.count = count
        self.date = includesTime ? date : Self.calendar(timeZone).startOfDay(for: date)
        self.includesTime = includesTime
        self.timeZoneID = timeZone.identifier
    }

    public var timeZone: TimeZone { TimeZone(identifier: timeZoneID) ?? .gmt }
    public var expiryBoundary: Date {
        if includesTime { return date }
        return Self.calendar(timeZone).dateInterval(of: .day, for: date)?.end ?? date
    }

    public static func active(_ resets: [Self], at now: Date) -> [Self] {
        resets.filter { $0.count > 0 && $0.expiryBoundary > now }.sorted {
            if $0.expiryBoundary != $1.expiryBoundary { return $0.expiryBoundary < $1.expiryBoundary }
            if $0.provider != $1.provider { return $0.provider < $1.provider }
            return $0.id.uuidString < $1.id.uuidString
        }
    }

    /// When to spend it. Each banked reset needs time to be used, so the lead time grows with the count:
    /// start using (yellow) within 3 days per reset of the deadline, running out (red) within 1 day per reset.
    public enum UseTiming: Equatable, Sendable { case later, startUsing, runningOut }

    public func useTiming(at now: Date) -> UseTiming {
        let left = expiryBoundary.timeIntervalSince(now), n = Double(max(1, count))
        guard left > 0 else { return .later }
        if left <= 86_400 * n { return .runningOut }
        if left <= 3 * 86_400 * n { return .startUsing }
        return .later
    }

    /// Four-color dot pacing for banked resets:
    /// - `.far` (white): still far away (> 6 days per reset)
    /// - `.goodTime` (green): ok time to use it (3–6 days per reset)
    /// - `.getReady` (yellow): start getting ready (1–3 days per reset)
    /// - `.useNow` (red): use it now to get the most out of it (≤ 1 day per reset)
    public enum Readiness: String, Codable, Equatable, Sendable {
        case far
        case goodTime
        case getReady
        case useNow

        public var accessibilityDescription: String {
            switch self {
            case .far: return "Far away"
            case .goodTime: return "Good time to use"
            case .getReady: return "Get ready to use"
            case .useNow: return "Use now"
            }
        }
    }

    public func readiness(at now: Date) -> Readiness {
        let left = expiryBoundary.timeIntervalSince(now)
        guard left > 0 else { return .far }
        let n = Double(max(1, count))
        if left <= 86_400 * n { return .useNow }
        if left <= 3 * 86_400 * n { return .getReady }
        if left <= 6 * 86_400 * n { return .goodTime }
        return .far
    }

    /// "41 h" under three days, else "5 d 3 h"; nil once expired.
    public func countdown(at now: Date) -> String? {
        let left = expiryBoundary.timeIntervalSince(now)
        guard left.isFinite, left > 0 else { return nil }
        let maxDays = 365_000
        if left >= Double(maxDays) * 86_400.0 { return "\(maxDays)+ d" }
        let hours = Int(left / 3600)
        if hours < 72 { return hours == 0 ? "\(max(1, Int(left / 60))) min" : "\(hours) h" }
        return "\(hours / 24) d \(hours % 24) h"
    }

    public func isUrgent(at now: Date) -> Bool {
        includesTime && expiryBoundary > now && expiryBoundary.timeIntervalSince(now) <= 86_400
    }

    /// Paste one line per deadline: Provider | YYYY-MM-DD [HH:mm] | Count.
    /// The caller supplies the timezone explicitly; a missing time remains unknown.
    public static func parse(_ input: String, timeZone: TimeZone) throws -> [Self] {
        var out: [Self] = []
        for (index, line) in input.components(separatedBy: .newlines).enumerated() {
            if line.trimmingCharacters(in: .whitespaces).isEmpty { continue }
            let parts = line.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
            guard parts.count == 3, (1...40).contains(parts[0].count),
                  let count = Int(parts[2]), (1...99).contains(count),
                  parts[1].range(of: #"^\d{4}-\d{2}-\d{2}( \d{2}:\d{2})?$"#, options: .regularExpression) != nil else {
                throw ImportError(line: index + 1)
            }
            let timed = parts[1].contains(" ")
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.calendar = calendar(timeZone)
            f.timeZone = timeZone
            f.dateFormat = timed ? "yyyy-MM-dd HH:mm" : "yyyy-MM-dd"
            f.isLenient = false
            guard let date = f.date(from: parts[1]), f.string(from: date) == parts[1] else {
                throw ImportError(line: index + 1)
            }
            out.append(Self(provider: parts[0], count: count, date: date, includesTime: timed, timeZone: timeZone))
        }
        return out
    }

    /// Import a copied schedule idempotently, updating the count for an exact matching deadline.
    public static func merging(_ incoming: [Self], into existing: [Self]) -> [Self] {
        var result = existing
        for var row in incoming {
            if let index = result.firstIndex(where: {
                Self.sameAccount($0, row) &&
                $0.includesTime == row.includesTime && $0.date == row.date &&
                (row.includesTime || $0.timeZoneID == row.timeZoneID)
            }) {
                row = Self(id: result[index].id, provider: row.provider, accountID: row.accountID, count: row.count,
                           date: row.date, includesTime: row.includesTime, timeZone: row.timeZone)
                result[index] = row
            } else {
                result.append(row)
            }
        }
        return result
    }

    private static func sameAccount(_ lhs: Self, _ rhs: Self) -> Bool {
        if let left = lhs.accountID, let right = rhs.accountID { return left == right }
        return lhs.accountID?.slot == nil && rhs.accountID?.slot == nil &&
            lhs.provider.caseInsensitiveCompare(rhs.provider) == .orderedSame
    }

    public struct ImportError: LocalizedError {
        public let line: Int
        public var errorDescription: String? { "Check line \(line): Provider | YYYY-MM-DD [HH:mm] | Count." }
    }

    private static func calendar(_ timeZone: TimeZone) -> Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        return cal
    }
}

public enum ResetDashboardRow: Identifiable {
    case provider(ProviderReading)
    case banked(BankedReset)

    public enum Key: Hashable { case provider(ProviderID), banked(UUID) }
    public var id: Key {
        switch self {
        case .provider(let r): .provider(r.id)
        case .banked(let r): .banked(r.id)
        }
    }

    /// Puts upcoming banked expiries among the trackers without changing the trackers' own order.
    public static func ordered(_ readings: [ProviderReading], banked: [BankedReset],
                               sort: ProviderSort, now: Date) -> [Self] {
        BankedReset.interleave(sort.apply(to: readings, now: now), banked: banked, sort: sort, now: now) { $0.quota }
            .map { row in
                switch row {
                case .card(let r): .provider(r)
                case .banked(let b): .banked(b)
                }
            }
    }
}

extension BankedReset {
    public enum Slot<Card> { case card(Card), banked(BankedReset) }

    /// Banked resets as rows of their own in an already sorted list. One that is running out ("Use now") leads the
    /// list; any other sits before the first card that resets after it expires.
    public static func interleave<Card>(_ cards: [Card], banked: [Self], sort: ProviderSort, now: Date,
                                        quota: (Card) -> ProviderQuota) -> [Slot<Card>] {
        let upcoming = active(banked, at: now)
        func leads(_ b: Self) -> Bool {
            b.useTiming(at: now) == .runningOut || b.expiryBoundary.timeIntervalSince(now) <= 86_400
        }
        var rows = upcoming.filter(leads).map(Slot<Card>.banked)
        var waiting = upcoming.filter { !leads($0) }[...]
        for card in cards {
            let q = quota(card)
            let anchor = q.nextReset(after: now, period: sort.period) ?? q.nextReset(after: now)
            while let b = waiting.first, b.expiryBoundary <= (anchor ?? .distantFuture) {
                rows.append(.banked(waiting.removeFirst()))
            }
            rows.append(.card(card))
        }
        return rows + waiting.map(Slot<Card>.banked)
    }
}

/// Multi-select reminder offsets before a banked reset expires.
public enum ResetReminderLead: Int, CaseIterable, Codable, Hashable, Sendable {
    case fiveMin = 5
    case fifteenMin = 15
    case thirtyMin = 30
    case oneHour = 60

    public var title: String {
        switch self {
        case .fiveMin: return "5 min"
        case .fifteenMin: return "15 min"
        case .thirtyMin: return "30 min"
        case .oneHour: return "1 hr"
        }
    }

    public var leadDescription: String {
        switch self {
        case .fiveMin: return "5 min"
        case .fifteenMin: return "15 min"
        case .thirtyMin: return "30 min"
        case .oneHour: return "1 hour"
        }
    }

    public func fireDate(for expiryBoundary: Date) -> Date {
        expiryBoundary.addingTimeInterval(-Double(rawValue) * 60)
    }
}

/// Per-reset multi-select reminder configuration shared by Mac and iPhone.
public struct ResetReminderSelections: Codable, Equatable, Sendable {
    public var byResetID: [String: Set<Int>]

    public init(byResetID: [String: Set<Int>] = [:]) {
        self.byResetID = byResetID
    }

    public func leads(for id: UUID) -> Set<ResetReminderLead> {
        let raw = byResetID[id.uuidString] ?? []
        return Set(raw.compactMap(ResetReminderLead.init(rawValue:)))
    }

    public func isSelected(_ lead: ResetReminderLead, for id: UUID) -> Bool {
        byResetID[id.uuidString]?.contains(lead.rawValue) == true
    }

    public mutating func toggle(_ lead: ResetReminderLead, for id: UUID) {
        let key = id.uuidString
        var set = byResetID[key] ?? []
        if set.contains(lead.rawValue) {
            set.remove(lead.rawValue)
        } else {
            set.insert(lead.rawValue)
        }
        if set.isEmpty {
            byResetID.removeValue(forKey: key)
        } else {
            byResetID[key] = set
        }
    }

    public mutating func set(_ leads: Set<ResetReminderLead>, for id: UUID) {
        let key = id.uuidString
        if leads.isEmpty {
            byResetID.removeValue(forKey: key)
        } else {
            byResetID[key] = Set(leads.map(\.rawValue))
        }
    }

    public mutating func prune(keeping activeIDs: Set<UUID>) {
        let keep = Set(activeIDs.map(\.uuidString))
        byResetID = byResetID.filter { keep.contains($0.key) && !$0.value.isEmpty }
    }

    public var isEmpty: Bool {
        byResetID.values.allSatisfy(\.isEmpty)
    }
}
