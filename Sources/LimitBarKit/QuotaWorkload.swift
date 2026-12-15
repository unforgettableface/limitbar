import Foundation

/// A bounded, advisory batch; never writes usage, redeems resets, or starts work.
public enum QuotaWorkload {
    public static let maxJobs = 12

    public struct Decision: Identifiable, Equatable, Sendable {
        public let id: Int
        public let task: QuotaTask
        public let route: QuotaRoute?
        public let reservedBefore: Int
        public let remainingAfter: Int?
        public let reason: String
    }

    /// Greedy in caller-supplied priority order. Reserve every job against every
    /// window under the provider family: conservative even when model pools
    /// might be independent. Percentages are never added across quota windows.
    public static func plan(_ jobs: [QuotaTask], readings: [ProviderReading],
                            history: QuotaHistory, now: Date) -> [Decision] {
        var reserved: [ProviderID: Int] = [:]
        var plans: [QuotaTask: QuotaPlan] = [:]
        return jobs.prefix(maxJobs).enumerated().map { index, task in
            let single = plans[task] ?? QuotaAutopilot.plan(
                task: task, readings: readings, history: history, now: now
            )
            plans[task] = single
            var firstReason: String?
            for route in single.routes where route.score != nil {
                // Antigravity and Gemini may use distinct products, but quota sharing
                // cannot be established from these readings. Fail conservative.
                let pool = route.provider == .geminiApp ? ProviderID.gemini : route.provider
                let before = reserved[pool, default: 0]
                let remaining = route.windows.map { window in
                    let projectedBurn = max(0, window.pace ?? 0) * task.duration / 3600
                    return max(0, window.estimatedRemainingNow - projectedBurn)
                }.min() ?? 0
                guard remaining >= Double(before + task.reserve) else {
                    if firstReason == nil {
                        firstReason = "\(route.title): \(Int(remaining)) pp after projected use; \(before) already held, \(task.reserve) needed."
                    }
                    continue
                }
                reserved[pool] = before + task.reserve
                let after = Int(remaining) - before - task.reserve
                return Decision(id: index, task: task, route: route, reservedBefore: before,
                                remainingAfter: after,
                                reason: "Hold \(task.reserve) pp · \(before) held earlier · \(after) pp left in the tightest window.")
            }
            return Decision(id: index, task: task, route: nil, reservedBefore: 0,
                            remainingAfter: nil,
                            reason: firstReason ?? single.routes.first?.exclusion ?? "No comparable provider reading.")
        }
    }
}
