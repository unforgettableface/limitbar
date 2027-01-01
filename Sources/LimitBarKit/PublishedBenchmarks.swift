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

    /// Rank the current families for the configured providers. Preserve every
    /// explicitly selected variant (including two efforts of the same model).
    /// Unselected families contribute their saved reasoning preference, not a
    /// separate bar for every effort. Missing scores sort last, never as zero.
    public static func rankedModels(
        in catalog: AACatalog, providers: Set<String>,
        selectedIDs: [String], preferences: ModelIntelligencePreferences,
        lens: PublishedBenchmarkLens
    ) -> [AAModel] {
        let selected = Set(selectedIDs)
        let chosen = catalog.models.filter {
            selected.contains($0.id) && providers.contains(RosterHierarchyBuilder.creatorKey(for: $0))
        }
        let chosenFamilies = Set(chosen.map { $0.reasoningVariant.familyKey })
        let current = AACatalog(models: currentModels(in: catalog).filter {
            providers.contains(RosterHierarchyBuilder.creatorKey(for: $0))
        }, fetchedAt: catalog.fetchedAt, indexVersion: catalog.indexVersion)
        let families = RosterHierarchyBuilder.buildTree(catalog: current, activeReadings: [], preferences: preferences)
            .flatMap(\.families)
        let others = families.filter { !chosenFamilies.contains($0.id) }.map { family -> AAModel in
            if let saved = family.variants.first(where: { preferences.roster.contains($0.id) }),
               preferences.preferredReasoningTierByFamily[family.id] == nil { return saved }
            return RosterHierarchyBuilder.preferredVariant(in: family, preferences: preferences)
        }
        return (chosen + others).sorted { a, b in
            if let lhs = score(a, for: lens), let rhs = score(b, for: lens), lhs != rhs { return lhs > rhs }
            if (score(a, for: lens) != nil) != (score(b, for: lens) != nil) { return score(a, for: lens) != nil }
            let order = a.reasoningVariant.familyTitle.localizedCaseInsensitiveCompare(b.reasoningVariant.familyTitle)
            if order != .orderedSame { return order == .orderedAscending }
            return a.id < b.id
        }
    }

    /// Current AA 5.1 domain indices have a common 0...100 points scale.
    /// Older snapshots may instead contain the canonical coding/agentic/math indices.
    /// Use only one benchmark set per radar and only shared, finite measured axes.
    /// Do not mix prices, seconds or arbitrary dynamic evaluation units into a polygon.
    public static func radarAxes(for models: [AAModel]) -> [BenchmarkDescriptor] {
        guard !models.isEmpty else { return [] }
        let domainKeys = [
            ("engineering", "Engineering"), ("strategy_and_ops", "Strategy & ops"),
            ("economics", "Economics"), ("finance_and_accounting", "Finance"),
            ("legal", "Legal"), ("healthcare_and_medical", "Healthcare")
        ]
        let current = domainKeys.map { key, title in
            BenchmarkDescriptor(id: "eval:artificial_analysis_\(key)_index", title: title,
                                shortTitle: title, category: .quality, isDynamic: true)
        }
        let legacy = [IntelligenceMetric.intelligence, .coding, .agentic, .math].map(BenchmarkDescriptor.canonical)
        func shared(_ metrics: [BenchmarkDescriptor]) -> [BenchmarkDescriptor] {
            metrics.filter { metric in
                models.allSatisfy { model in
                    guard let score = model.value(for: metric.id), score.isFinite else { return false }
                    return (0...100).contains(score)
                }
            }
        }
        let domains = shared(current)
        if models.contains(where: { model in current.contains { model.value(for: $0.id) != nil } }) {
            return domains
        }
        return shared(legacy)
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
