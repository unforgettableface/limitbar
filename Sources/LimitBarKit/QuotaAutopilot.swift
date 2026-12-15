import Foundation

/// Task sizes are routing preferences, not provider billing rules.
public enum QuotaTask: String, CaseIterable, Codable, Sendable {
    case tiny, coding, research, overnight

    public var title: String { rawValue.capitalized }
    public var reserve: Int {
        switch self { case .tiny: 2; case .coding: 10; case .research: 8; case .overnight: 25 }
    }
    public var duration: TimeInterval {
        switch self { case .tiny: 600; case .coding: 3600; case .research: 2700; case .overnight: 8 * 3600 }
    }

    // A preference, not a claim about account access, pricing, or model benchmarks.
    func fit(_ provider: ProviderID) -> Int {
        let preferred: [ProviderID], secondary: [ProviderID]
        switch self {
        case .tiny:
            preferred = [.gemini, .geminiApp, .grok, .muse]
            secondary = [.claude, .codex]
        case .coding:
            preferred = [.codex, .claude, .gemini]
            secondary = [.devin, .grok]
        case .research:
            preferred = [.geminiApp, .claude, .muse]
            secondary = [.gemini, .codex, .grok]
        case .overnight:
            preferred = [.devin, .codex]
            secondary = [.claude, .gemini]
        }
        return preferred.contains(provider) ? 30 : secondary.contains(provider) ? 18 : 6
    }

    var roomWeight: Double {
        switch self { case .tiny: 12; case .coding, .research: 28; case .overnight: 52 }
    }
    var expiryWeight: Double {
        switch self { case .tiny: 50; case .coding, .research: 28; case .overnight: 4 }
    }
}

public struct RouteScore: Equatable, Encodable, Sendable {
    public let fit, headroom, expiry, evidence: Int
    public var total: Int { fit + headroom + expiry + evidence }

    /// Explain the largest advantage, using the same integer components as the actual ranking.
    func comparison(to winner: Self) -> String {
        let differences = [(winner.fit - fit, "weaker task fit"),
                           (winner.headroom - headroom, "less headroom"),
                           (winner.expiry - expiry, "less capacity at risk"),
                           (winner.evidence - evidence, "weaker evidence")]
        if winner.total == total { return "tied on points, then sorted by headroom and ID" }
        return differences.max { $0.0 < $1.0 }?.1 ?? "lower score"
    }
}

public struct QuotaRoute: Equatable, Sendable, Encodable, Identifiable {
    public enum ModelSource: String, Sendable, Encodable { case quotaGroup, recentUsage, providerDefault }

    public let id: String
    public let provider: ProviderID
    public let name: String
    public let model: String?
    public let modelSource: ModelSource
    public let measuredAt: Date?
    public let freshness: Freshness
    public let windows: [WindowForecast]
    public let confidence: ForecastConfidence
    public let score: RouteScore?
    public let exclusion: String?
    public var limiting: WindowForecast? { windows.min { $0.estimatedRemainingNow < $1.estimatedRemainingNow } }
    public var title: String { model.map { "\(name) · \($0)" } ?? name }

    public func whyNot(_ winner: QuotaRoute?) -> String {
        if let exclusion { return exclusion }
        guard let score, let first = winner?.score else { return "No comparable reading" }
        return "\(score.total) vs \(first.total) points · \(score.comparison(to: first))"
    }
}

public struct QuotaPlan: Equatable, Sendable, Encodable {
    public let task: QuotaTask
    public let now: Date
    public let origin: DataOrigin
    public let recommendation: QuotaRoute?
    public let alternatives: [QuotaRoute]
    public let timeline: [QuotaEvent]
    public let wasteRisk: QuotaEvent?
    public var routes: [QuotaRoute] { [recommendation].compactMap { $0 } + alternatives }
}

/// Pure, deterministic and advisory. No provider calls, spending, task dispatch or reset redemption.
public enum QuotaAutopilot {
    public static func plan(task: QuotaTask, readings: [ProviderReading], history: QuotaHistory,
                            manualResets: [BankedReset] = [], recentModels: [ProviderID: [String]] = [:],
                            now: Date) -> QuotaPlan {
        let origin = readings.contains { $0.origin.isReal } ? .collector : readings.first?.origin ?? history.origin
        var seen = Set<ProviderID>()
        let candidates = readings.filter {
            $0.origin == origin && $0.id != .duet && $0.quota.kind != .shared && $0.quota.sharedWith == nil
                && $0.quota.status != .disabled && seen.insert($0.id).inserted
        }
        let routes = candidates.flatMap { reading in
            groups(reading.quota).map { group in
                route(reading, group: group, task: task, history: history,
                      recent: recentModels[reading.id] ?? [], now: now)
            }
        }.sorted {
            let a = $0.score?.total ?? -1, b = $1.score?.total ?? -1
            if a != b { return a > b }
            let x = $0.limiting?.estimatedRemainingNow ?? -1, y = $1.limiting?.estimatedRemainingNow ?? -1
            return x != y ? x > y : $0.id < $1.id
        }
        let pick = routes.first { $0.score != nil }
        let events = QuotaEvent.timeline(routes: routes, readings: candidates, manual: manualResets, now: now)
        return QuotaPlan(task: task, now: now, origin: origin, recommendation: pick,
                         alternatives: routes.filter { $0.id != pick?.id }, timeline: events,
                         wasteRisk: events.filter { $0.urgency > 0 }.max { $0.urgency < $1.urgency })
    }

    private struct Group {
        let model: String?
        let windows: [QuotaWindow]
    }

    /// Independent model pools must not cap each other. A Claude model-specific weekly limit, on
    /// the other hand, is constrained by BOTH the overall week and session. Never count Duet twice.
    private static func groups(_ q: ProviderQuota) -> [Group] {
        if q.id == .gemini && !q.windows.isEmpty {
            let buckets = Dictionary(grouping: q.windows, by: \.label)
            return buckets.keys.sorted().map { Group(model: $0, windows: buckets[$0] ?? []) }
        }
        if q.id == .claude {
            let plan = q.windows.filter { !ClaudeDuetMerge.isDuetWindow($0) }
            let models = plan.filter { $0.period == .week && $0.label.lowercased().hasSuffix(" week") }
            if !models.isEmpty {
                let common = plan.filter { !models.contains($0) }
                return models.map { Group(model: String($0.label.dropLast(5)), windows: common + [$0]) }
            }
            return [Group(model: nil, windows: plan)]
        }
        return [Group(model: nil, windows: q.windows)]
    }

    private static func route(_ r: ProviderReading, group: Group, task: QuotaTask,
                              history: QuotaHistory, recent: [String], now: Date) -> QuotaRoute {
        let q = r.quota
        let freshness = r.freshness(now: now)
        let model = group.model ?? suggestedModel(recent, task: task)
        var windows: [WindowForecast] = []
        var confidence = ForecastConfidence.low
        func result(_ reason: String? = nil, score: RouteScore? = nil) -> QuotaRoute {
            QuotaRoute(id: "\(q.id)/\(group.model ?? "")", provider: q.id, name: q.name, model: model,
                       modelSource: group.model != nil ? .quotaGroup : model != nil ? .recentUsage : .providerDefault,
                       measuredAt: q.measuredAt, freshness: freshness, windows: windows,
                       confidence: confidence, score: score, exclusion: reason)
        }
        guard r.origin != .unknown, ProviderID.knownOrder.contains(q.id) else { return result("Unknown provider or source") }
        guard q.status == .ok else { return result(QuotaFormat.status(q)) }
        guard !q.isCarriedOver else { return result("Refresh failed · last known values only") }
        guard let measured = q.measuredAt else { return result("Missing measurement time") }
        guard measured <= now, r.generatedAt <= now else { return result("Clock ahead · check the source time") }
        guard freshness == .fresh else {
            if freshness == .unavailable { return result("No quota window reported") }
            if FreshnessPolicy.standard.macIsSilent(lastGeneratedAt: r.generatedAt, now: now) {
                return result("Mac offline · refresh before routing")
            }
            return result("Reading is \(QuotaFormat.age(measured, now: now)) · refresh first")
        }
        guard !group.windows.isEmpty else { return result("No plan quota reported") }
        var ids = Set<String>()
        for w in group.windows {
            guard ids.insert(w.id).inserted else { return result("Ambiguous quota windows") }
            guard !w.resetPassed(at: now) else { return result("\(w.label) reset since the reading · refresh first") }
            guard w.usedPercent.flatMap(QuotaWindow.validPercent) != nil else { return result("\(w.label) limit unknown") }
        }
        windows = group.windows.compactMap { w in
            w.usedPercent.map { WindowForecast(w, used: $0, reading: r, measured: measured, history: history, now: now) }
        }
        confidence = windows.map(\.confidence).min() ?? .low
        let left = windows.map(\.estimatedRemainingNow).min() ?? 0
        if let empty = windows.first(where: { $0.remaining == 0 }) { return result("\(empty.label) limit reached") }
        if let soon = windows.filter({ $0.exhaustion != nil }).min(by: {
            ($0.exhaustion ?? .distantFuture) < ($1.exhaustion ?? .distantFuture)
        }), let at = soon.exhaustion, at <= now.addingTimeInterval(task.duration) {
            return result(at <= now ? "\(soon.label) may already be empty · refresh first"
                          : "\(soon.label) may run out in \(QuotaFormat.duration(at.timeIntervalSince(now)))")
        }
        guard left >= Double(task.reserve) else {
            return result("\(Int(left))% available · needs \(task.reserve)% for \(task.rawValue)")
        }
        let urgency = windows.map { $0.urgency(at: now) }.max() ?? 0
        let score = RouteScore(fit: task.fit(q.id), headroom: Int((left * task.roomWeight / 100).rounded()),
                               expiry: Int((urgency * task.expiryWeight / 100).rounded()),
                               evidence: confidence.rawValue * 4)
        return result(score: score)
    }

    /// Suggest only names already seen in the local Usage index. No log scan or entitlement inference.
    private static func suggestedModel(_ models: [String], task: QuotaTask) -> String? {
        let names = models.filter {
            !$0.isEmpty && $0.count <= 60 && $0 != "unknown" &&
                $0.allSatisfy { $0.isLetter || $0.isNumber || "-._ ".contains($0) }
        }
        let fast = ["mini", "nano", "flash", "haiku", "fast"]
        func lightweight(_ name: String) -> Bool { fast.contains { name.lowercased().contains($0) } }
        return names.first { lightweight($0) == (task == .tiny) } ?? names.first
    }
}
