import Foundation

/// A normal refill, a projected cap and a banked-credit deadline are separate events.
/// Banked credits never multiply a window, extend it or make an ineligible route eligible.
public struct QuotaEvent: Equatable, Sendable, Encodable, Identifiable {
    public enum Kind: String, Encodable, Sendable { case exhaustion, reset, bankedExpiry }

    public let id: String
    public let kind: Kind
    public let provider: String
    public let window: String?
    public let date: Date
    public let dateOnly: Bool
    public let count: Int?
    public let unused: Double?
    public let confidence: ForecastConfidence?
    public let lastKnown: Bool
    public let urgency: Double
    public let timeZoneID: String?

    static func timeline(routes: [QuotaRoute], readings: [ProviderReading], manual: [BankedReset],
                         now: Date) -> [Self] {
        var events: [Self] = []
        var seen = Set<String>()
        for route in routes {
            for w in route.windows {
                // A common provider limit can occur on multiple model routes.
                let key = "\(route.provider)/\(w.id)"
                guard seen.insert(key).inserted else { continue }
                let model = route.modelSource == .quotaGroup ? route.model : nil
                let specific = route.provider == .gemini ||
                    (route.provider == .claude && model.map { w.id.hasPrefix(QuotaWindow.slug($0)) } == true)
                let label = specific ? [model, w.label].compactMap { $0 }.joined(separator: " ") : w.label
                if let empty = w.exhaustion, empty > now, w.remaining > 0 {
                    events.append(Self(id: "\(key)/empty", kind: .exhaustion, provider: route.name, window: label,
                                       date: empty, dateOnly: false, count: nil, unused: nil, confidence: w.confidence,
                                       lastKnown: false, urgency: 0, timeZoneID: nil))
                }
                if let reset = w.resetsAt {
                    events.append(Self(id: "\(key)/reset", kind: .reset, provider: route.name, window: label,
                                       date: reset, dateOnly: w.dateOnly, count: nil, unused: w.unusedAtReset,
                                       confidence: w.unusedAtReset != nil ? w.confidence : nil, lastKnown: false,
                                       urgency: w.urgency(at: now), timeZoneID: nil))
                }
            }
        }
        let reported = BankedReset.reported(by: readings.map(\.quota))
        let reportedIDs = Set(reported.map(\.id))
        let credits = BankedReset.unreported(manual, reported: reported) + reported
        for b in BankedReset.active(credits, at: now) {
            let uncertain = reportedIDs.contains(b.id) && !readings.contains {
                $0.quota.name == b.provider && $0.freshness(now: now) == .fresh &&
                    ($0.quota.measuredAt ?? .distantFuture) <= now && $0.generatedAt <= now
            }
            events.append(Self(id: "banked/\(b.id)", kind: .bankedExpiry, provider: b.provider, window: nil,
                               date: b.date, dateOnly: !b.includesTime, count: b.count, unused: nil, confidence: nil,
                               lastKnown: uncertain, urgency: 0, timeZoneID: b.timeZoneID))
        }
        return events.sorted { $0.date == $1.date ? $0.id < $1.id : $0.date < $1.date }
    }
}

extension QuotaPlan {
    /// Include the next likely cap, the most time-sensitive surplus and the next banked deadline;
    /// fill empty slots chronologically. Expanded details show the full timeline.
    public var highlights: [QuotaEvent] {
        var ids = Set([wasteRisk?.id, timeline.first { $0.kind == .exhaustion }?.id,
                       timeline.first { $0.kind == .bankedExpiry }?.id].compactMap { $0 })
        for event in timeline where ids.count < 3 { ids.insert(event.id) }
        return timeline.filter { ids.contains($0.id) }
    }
}
