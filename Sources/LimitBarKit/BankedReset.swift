import Foundation

/// A banked credit expires independently of the provider's normal quota windows.
public struct BankedReset: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public var provider: String
    public var count: Int
    public var date: Date
    public var includesTime: Bool
    public var timeZoneID: String

    public init(id: UUID = UUID(), provider: String, count: Int = 1, date: Date,
                includesTime: Bool, timeZone: TimeZone) {
        self.id = id
        self.provider = provider.trimmingCharacters(in: .whitespacesAndNewlines)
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

    /// "41 h" under three days, else "5 d 3 h"; nil once expired.
    public func countdown(at now: Date) -> String? {
        let left = expiryBoundary.timeIntervalSince(now)
        guard left > 0 else { return nil }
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
                $0.provider.caseInsensitiveCompare(row.provider) == .orderedSame &&
                $0.includesTime == row.includesTime && $0.date == row.date &&
                (row.includesTime || $0.timeZoneID == row.timeZoneID)
            }) {
                row = Self(id: result[index].id, provider: row.provider, count: row.count,
                           date: row.date, includesTime: row.includesTime, timeZone: row.timeZone)
                result[index] = row
            } else {
                result.append(row)
            }
        }
        return result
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
