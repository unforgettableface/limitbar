import Foundation

public enum PublishedBenchmarkLens: String, Codable, CaseIterable, Identifiable, Sendable {
    case overall, orchestrator, executor

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .overall: "Overall"
        case .orchestrator: "Orchestrator"
        case .executor: "Executor"
        }
    }

    public var scoreMetric: IntelligenceMetric {
        switch self {
        case .overall: .intelligence
        case .orchestrator: .agentic
        case .executor: .coding
        }
    }

    public var scoreTitle: String {
        switch self {
        case .overall: "Intelligence Index"
        case .orchestrator: "Agentic Index"
        case .executor: "Model Coding Index"
        }
    }
}

public enum PublishedBenchmarks {
    public struct Tradeoff: Equatable, Sendable {
        public let value: AAModel
        public let strongest: AAModel
        public let savedUSDPerTask: Double
        public let scoreGap: Double
    }

    /// The Free API supplies release date and recent endpoint measurements, but no retirement
    /// status. Use that evidence for the quick picker. The full catalog retains other entries.
    public static func currentModels(in catalog: AACatalog) -> [AAModel] {
        catalog.models.filter { model in
            guard let date = model.parsedReleaseDate, date <= catalog.fetchedAt,
                  let speed = model.value(.speed) else { return false }
            return speed.isFinite && speed > 0
        }
    }

    public static func defaultComparison(
        from models: [AAModel],
        providers: Set<String>,
        preferences: ModelIntelligencePreferences
    ) -> [String] {
        let eligible = models.filter {
            preferences.roster.contains($0.id) && providers.contains(RosterHierarchyBuilder.creatorKey(for: $0))
        }
        let ranked = eligible.sorted { a, b in
            func priority(_ model: AAModel) -> Int {
                if model.id == preferences.baselineModelID { return 0 }
                if preferences.favorites.contains(model.id) { return 1 }
                return 2
            }
            if priority(a) != priority(b) { return priority(a) < priority(b) }
            if a.parsedReleaseDate != b.parsedReleaseDate {
                return (a.parsedReleaseDate ?? .distantPast) > (b.parsedReleaseDate ?? .distantPast)
            }
            let aEffort = abs((a.reasoningVariant.effortRank ?? 2) - 2)
            let bEffort = abs((b.reasoningVariant.effortRank ?? 2) - 2)
            if aEffort != bEffort { return aEffort < bEffort }
            return a.id < b.id
        }
        guard let first = ranked.first else { return [] }
        let second = ranked.first {
            RosterHierarchyBuilder.creatorKey(for: $0) != RosterHierarchyBuilder.creatorKey(for: first)
        } ?? ranked.first { $0.reasoningVariant.familyKey != first.reasoningVariant.familyKey }
        return [first.id] + (second.map { [$0.id] } ?? [])
    }

    public static func score(_ model: AAModel, for lens: PublishedBenchmarkLens) -> Double? {
        guard let score = model.value(lens.scoreMetric), score.isFinite else { return nil }
        return score
    }

    /// Uses a single cost basis for all lenses: the AA Intelligence Index task mix.
    public static func tradeoff(
        _ models: [AAModel], lens: PublishedBenchmarkLens, minimumScore: Double? = nil
    ) -> Tradeoff? {
        let comparable = models.compactMap { model -> (model: AAModel, score: Double, cost: Double)? in
            guard let score = score(model, for: lens), let cost = model.publishedCostPerTask else { return nil }
            return (model, score, cost)
        }
        guard comparable.count > 1, let strongest = comparable.min(by: { a, b in
            if a.score != b.score { return a.score > b.score }
            if a.cost != b.cost { return a.cost < b.cost }
            return a.model.id < b.model.id
        }) else { return nil }
        let eligible = comparable.filter { $0.score >= (minimumScore ?? -.infinity) }
        guard let value = eligible.min(by: { a, b in
            if a.cost != b.cost { return a.cost < b.cost }
            if a.score != b.score { return a.score > b.score }
            return a.model.id < b.model.id
        }) else { return nil }
        return Tradeoff(value: value.model, strongest: strongest.model,
                        savedUSDPerTask: strongest.cost - value.cost, scoreGap: strongest.score - value.score)
    }
}
