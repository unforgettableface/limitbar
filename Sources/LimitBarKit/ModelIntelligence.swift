import Foundation

// MARK: - Metrics & Flexible Benchmark Descriptors

public enum IntelligenceMetric: String, Codable, CaseIterable, Sendable, Identifiable {
    case intelligence, coding, agentic, math, speed, firstAnswer, taskTime, inputPrice, outputPrice, blendedPrice
    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .intelligence: "Intelligence"
        case .coding: "Coding"
        case .agentic: "Agentic"
        case .math: "Math"
        case .speed: "Output tok/s"
        case .firstAnswer: "First answer (s)"
        case .taskTime: "Task time (s)"
        case .inputPrice: "Input $/1M"
        case .outputPrice: "Output $/1M"
        case .blendedPrice: "Blended $/1M"
        }
    }

    public var shortTitle: String {
        switch self {
        case .intelligence: "Intel"
        case .coding: "Code"
        case .agentic: "Agent"
        case .math: "Math"
        case .speed: "tok/s"
        case .firstAnswer: "TTFT"
        case .taskTime: "Task"
        case .inputPrice: "In $"
        case .outputPrice: "Out $"
        case .blendedPrice: "3:1 $"
        }
    }

    public var unit: String {
        switch self {
        case .intelligence, .coding, .agentic, .math: "pts"
        case .speed: "tok/s"
        case .firstAnswer, .taskTime: "s"
        case .inputPrice, .outputPrice, .blendedPrice: "$/1M"
        }
    }

    public var lowerIsBetter: Bool {
        switch self {
        case .firstAnswer, .taskTime, .inputPrice, .outputPrice, .blendedPrice: true
        case .intelligence, .coding, .agentic, .math, .speed: false
        }
    }

    public var category: BenchmarkDescriptor.Category {
        switch self {
        case .intelligence, .coding, .agentic, .math: .quality
        case .speed, .firstAnswer, .taskTime: .speed
        case .inputPrice, .outputPrice, .blendedPrice: .cost
        }
    }

    public var evaluationKey: String? {
        switch self {
        case .intelligence: "artificial_analysis_intelligence_index"
        case .coding: "artificial_analysis_coding_index"
        case .agentic: "artificial_analysis_agentic_index"
        case .math: "artificial_analysis_math_index"
        default: nil
        }
    }

    public static let defaultPriorityIDs: [String] = [
        IntelligenceMetric.intelligence.rawValue,
        IntelligenceMetric.coding.rawValue,
        IntelligenceMetric.agentic.rawValue,
        IntelligenceMetric.speed.rawValue,
    ]
}

public struct BenchmarkDescriptor: Identifiable, Codable, Equatable, Hashable, Sendable {
    public enum Category: String, Codable, CaseIterable, Sendable {
        case quality, speed, cost
        public var title: String {
            switch self {
            case .quality: "Quality"
            case .speed: "Speed"
            case .cost: "API Pricing"
            }
        }
    }

    public let id: String
    public let title: String
    public let shortTitle: String
    public let category: Category
    public let unit: String
    public let lowerIsBetter: Bool
    public let isDynamic: Bool

    public init(id: String, title: String, shortTitle: String, category: Category,
                unit: String = "pts", lowerIsBetter: Bool = false, isDynamic: Bool = false) {
        self.id = id
        self.title = title
        self.shortTitle = shortTitle
        self.category = category
        self.unit = unit
        self.lowerIsBetter = lowerIsBetter
        self.isDynamic = isDynamic
    }

    public static func canonical(_ metric: IntelligenceMetric) -> BenchmarkDescriptor {
        BenchmarkDescriptor(
            id: metric.rawValue,
            title: metric.title,
            shortTitle: metric.shortTitle,
            category: metric.category,
            unit: metric.unit,
            lowerIsBetter: metric.lowerIsBetter,
            isDynamic: false
        )
    }

    public static func dynamicEvaluation(key: String) -> BenchmarkDescriptor {
        let title = formatEvaluationKey(key)
        let short = title.count > 10 ? String(title.prefix(9)) + "…" : title
        return BenchmarkDescriptor(
            id: "eval:\(key)",
            title: title,
            shortTitle: short,
            category: .quality,
            unit: "pts",
            lowerIsBetter: false,
            isDynamic: true
        )
    }

    public static func resolve(_ id: String) -> BenchmarkDescriptor {
        if let m = IntelligenceMetric(rawValue: id) { return canonical(m) }
        if id.hasPrefix("eval:") {
            let key = String(id.dropFirst(5))
            return dynamicEvaluation(key: key)
        }
        return dynamicEvaluation(key: id)
    }

    public static func formatEvaluationKey(_ key: String) -> String {
        let known: [String: String] = [
            "gpqa": "GPQA",
            "gpqa_diamond": "GPQA Diamond",
            "swe_bench": "SWE-bench",
            "swe_bench_verified": "SWE-bench Verified",
            "livecodebench": "LiveCodeBench",
            "mmlu_pro": "MMLU-Pro",
            "aime": "AIME",
            "aime_25": "AIME 25",
            "humanitys_last_exam": "HLE",
            "scicode": "SciCode",
            "terminalbench_hard": "Terminal-Bench",
            "ifbench": "IFBench",
            "tau2": "Tau2",
            "math_500": "MATH-500",
            "artificial_analysis_strategy_and_ops_index": "Strategy & Operations Index",
            "artificial_analysis_engineering_index": "Engineering Index",
            "artificial_analysis_finance_and_accounting_index": "Finance & Accounting Index",
        ]
        if let hit = known[key.lowercased()] { return hit }
        let cleaned = key
            .replacingOccurrences(of: "artificial_analysis_", with: "")
            .replacingOccurrences(of: "_index", with: "")
        let words = cleaned.split(separator: "_").map { word -> String in
            let lower = word.lowercased()
            if ["gpqa", "mmlu", "aime", "hle", "swe", "api", "llm", "mcp", "sql", "os", "if"].contains(lower) {
                return lower.uppercased()
            }
            return lower.prefix(1).uppercased() + lower.dropFirst()
        }
        return words.isEmpty ? key : words.joined(separator: " ")
    }
}

// MARK: - Reasoning Variant Parser (never merges distinct model IDs)

public enum CanonicalReasoningTier: String, Codable, CaseIterable, Sendable, Identifiable {
    case standard, low, medium, high, xhigh, max
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .standard: "Standard"
        case .low: "Low"
        case .medium: "Medium"
        case .high: "High"
        case .xhigh: "XHigh"
        case .max: "Max"
        }
    }
    public var shortTitle: String {
        switch self {
        case .standard: "Std"
        case .low: "Low"
        case .medium: "Med"
        case .high: "High"
        case .xhigh: "XHigh"
        case .max: "Max"
        }
    }
}

public struct ReasoningVariantInfo: Equatable, Hashable, Sendable {
    public let familyKey: String
    public let familyTitle: String
    public let variantLabel: String?
    /// Ordered low-to-high where known (0=non-reasoning/minimal, 1=low, 2=medium, 3=high, 4=xhigh, 5=max/adaptive/ultra).
    public let effortRank: Int?

    public var isDistinctVariant: Bool { variantLabel != nil }

    public var canonicalTier: CanonicalReasoningTier {
        guard variantLabel != nil, let rank = effortRank else { return .standard }
        switch rank {
        case 0: return .standard
        case 1: return .low
        case 2: return .medium
        case 3: return .high
        case 4: return .xhigh
        case 5: return .max
        default: return .standard
        }
    }
}

// MARK: - Artificial Analysis Models

public struct AAModel: Codable, Identifiable, Equatable, Sendable {
    public struct Creator: Codable, Equatable, Sendable {
        public let id: String
        public let name: String
        public init(id: String, name: String) {
            self.id = id
            self.name = name
        }
    }

    public let id: String
    public let name: String
    public let slug: String
    public let release_date: String?
    public let model_creator: Creator
    public let evaluations: [String: Double?]
    public let pricing: [String: Double?]
    public let performance_v3: [String: Double?]?
    public let artificial_analysis_intelligence_index_cost: EvaluationCost?

    public struct EvaluationCost: Codable, Equatable, Sendable {
        public struct PerTask: Codable, Equatable, Sendable {
            public let total_cost: Double?
        }

        public let cost_per_task: PerTask?

        public init(costPerTask: Double) {
            self.cost_per_task = PerTask(total_cost: costPerTask)
        }
    }

    /// USD per Artificial Analysis Intelligence Index task, as reported by AA.
    public var publishedCostPerTask: Double? {
        guard let cost = artificial_analysis_intelligence_index_cost?.cost_per_task?.total_cost,
              cost.isFinite, cost >= 0 else { return nil }
        return cost
    }

    public init(id: String, name: String, slug: String, release_date: String? = nil,
                model_creator: Creator, evaluations: [String: Double?] = [:],
                pricing: [String: Double?] = [:], performance_v3: [String: Double?]? = nil,
                artificial_analysis_intelligence_index_cost: EvaluationCost? = nil) {
        self.id = id
        self.name = name
        self.slug = slug
        self.release_date = release_date
        self.model_creator = model_creator
        self.evaluations = evaluations
        self.pricing = pricing
        self.performance_v3 = performance_v3
        self.artificial_analysis_intelligence_index_cost = artificial_analysis_intelligence_index_cost
    }

    public func value(_ metric: IntelligenceMetric) -> Double? {
        switch metric {
        case .intelligence:
            return evaluations["artificial_analysis_intelligence_index"] ?? nil
        case .coding:
            return evaluations["artificial_analysis_coding_index"] ?? nil
        case .agentic:
            return evaluations["artificial_analysis_agentic_index"] ?? nil
        case .math:
            return evaluations["artificial_analysis_math_index"] ?? nil
        case .speed:
            return performance_v3?["mean_output_tokens_per_second"] ?? nil
        case .firstAnswer:
            return performance_v3?["mean_time_to_first_answer_token_seconds"] ?? nil
        case .taskTime:
            return performance_v3?["time_per_task_seconds"] ?? nil
        case .inputPrice:
            return pricing["price_1m_input_tokens"] ?? nil
        case .outputPrice:
            return pricing["price_1m_output_tokens"] ?? nil
        case .blendedPrice:
            if let explicit = pricing["price_1m_blended_3_to_1"] ?? nil { return explicit }
            guard let inp = pricing["price_1m_input_tokens"] ?? nil,
                  let out = pricing["price_1m_output_tokens"] ?? nil else { return nil }
            return (3.0 * inp + out) / 4.0
        }
    }

    /// Reads either a canonical `IntelligenceMetric.rawValue` or a dynamic `"eval:<key>"` benchmark ID.
    /// Unavailable (`nil`) values strictly remain `nil`, and genuine `0.0` remains `0.0`.
    public func value(for benchmarkID: String) -> Double? {
        if let m = IntelligenceMetric(rawValue: benchmarkID) {
            return value(m)
        }
        let key = benchmarkID.hasPrefix("eval:") ? String(benchmarkID.dropFirst(5)) : benchmarkID
        return evaluations[key] ?? nil
    }

    public var reasoningVariant: ReasoningVariantInfo {
        let qualifierMap: [(token: String, label: String, rank: Int)] = [
            ("non-reasoning", "Non-reasoning", 0),
            ("no reasoning", "Non-reasoning", 0),
            ("no thinking", "Non-reasoning", 0),
            ("minimal", "Minimal", 0),
            ("low", "Low", 1),
            ("medium", "Medium", 2),
            ("xhigh", "XHigh", 4),
            ("extra high", "XHigh", 4),
            ("high", "High", 3),
            ("max", "Max", 5),
            ("ultra", "Ultra", 5),
            ("adaptive", "Adaptive", 5),
            ("thinking", "Thinking", 3),
            ("reasoning", "Reasoning", 3),
        ]

        // Extract trailing parenthetical qualifiers like "Model Name (High)" or "Model Name (Max, Thinking)"
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if let open = trimmed.lastIndex(of: "("), trimmed.hasSuffix(")"), open < trimmed.index(before: trimmed.endIndex) {
            let inside = String(trimmed[trimmed.index(after: open)..<trimmed.index(before: trimmed.endIndex)])
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let insideLower = inside.lowercased()
            let base = String(trimmed[..<open]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !base.isEmpty {
                // AA publishes compound effort labels such as "Max, Default Fallback".
                // The first comma-delimited component is a real effort; the fallback
                // annotation is provenance, not a model family or an effort level.
                // Keep the complete upstream name on AAModel for evidence/details.
                let components = inside.split(separator: ",").map {
                    String($0).trimmingCharacters(in: .whitespacesAndNewlines)
                }
                if let first = components.first,
                   let entry = qualifierMap.first(where: { $0.token == first.lowercased() }),
                   components.count > 1,
                   components.dropFirst().allSatisfy({ $0.caseInsensitiveCompare("Default Fallback") == .orderedSame }) {
                    let key = Self.familySlug("\(model_creator.id)-\(base)")
                    return ReasoningVariantInfo(familyKey: key, familyTitle: base, variantLabel: entry.label, effortRank: entry.rank)
                }
                for entry in qualifierMap {
                    if insideLower == entry.token || insideLower.hasPrefix(entry.token + " ") || insideLower.contains(", " + entry.token) {
                        let key = Self.familySlug("\(model_creator.id)-\(base)")
                        return ReasoningVariantInfo(familyKey: key, familyTitle: base, variantLabel: inside, effortRank: entry.rank)
                    }
                }
            }
        }

        // Fallback: explicit slug suffix (-low, -medium, -high, -xhigh, -max, -minimal)
        let slugLower = slug.lowercased()
        let suffixMap: [(suffix: String, label: String, rank: Int)] = [
            ("-minimal", "Minimal", 0),
            ("-non-reasoning", "Non-reasoning", 0),
            ("-xhigh", "XHigh", 4),
            ("-low", "Low", 1),
            ("-medium", "Medium", 2),
            ("-high", "High", 3),
            ("-max", "Max", 5),
            ("-ultra", "Ultra", 5),
            ("-thinking", "Thinking", 3),
        ]
        for entry in suffixMap where slugLower.hasSuffix(entry.suffix) {
            let baseTitle = trimmed
                .replacingOccurrences(of: entry.label, with: "", options: [.caseInsensitive, .backwards])
                .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "-–—")))
            let cleanBase = baseTitle.isEmpty ? trimmed : baseTitle
            let key = Self.familySlug("\(model_creator.id)-\(slugLower.dropLast(entry.suffix.count))")
            return ReasoningVariantInfo(familyKey: key, familyTitle: cleanBase, variantLabel: entry.label, effortRank: entry.rank)
        }

        return ReasoningVariantInfo(
            familyKey: Self.familySlug("\(model_creator.id)-\(trimmed)"),
            familyTitle: trimmed,
            variantLabel: nil,
            effortRank: nil
        )
    }

    private static func familySlug(_ s: String) -> String {
        s.lowercased()
            .split { !($0.isLetter || $0.isNumber) }
            .joined(separator: "-")
    }

    public var parsedReleaseDate: Date? {
        guard let raw = release_date?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return nil }
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.timeZone = TimeZone(secondsFromGMT: 0)
        df.dateFormat = "yyyy-MM-dd"
        if let d = df.date(from: raw) { return d }
        let iso = ISO8601DateFormatter()
        return iso.date(from: raw)
    }
}

public struct AAFreePage: Decodable, Sendable {
    public struct Pagination: Decodable, Sendable {
        public let page: Int
        public let total_pages: Int
        public let has_more: Bool
    }
    public let intelligence_index_version: Double
    public let pagination: Pagination
    public let data: [AAModel]
}

public struct AACatalog: Codable, Equatable, Sendable {
    public let models: [AAModel]
    public let fetchedAt: Date
    public let indexVersion: Double

    public init(models: [AAModel], fetchedAt: Date, indexVersion: Double) {
        self.models = models
        self.fetchedAt = fetchedAt
        self.indexVersion = indexVersion
    }

    public func model(id: String) -> AAModel? {
        models.first { $0.id == id }
    }

    public func sorted(_ candidates: [AAModel], metric: IntelligenceMetric) -> [AAModel] {
        sorted(candidates, benchmarkID: metric.rawValue)
    }

    public func sorted(_ candidates: [AAModel], benchmarkID: String) -> [AAModel] {
        let desc = BenchmarkDescriptor.resolve(benchmarkID)
        return candidates.sorted { a, b in
            switch (a.value(for: benchmarkID), b.value(for: benchmarkID)) {
            case let (x?, y?) where x != y: return desc.lowerIsBetter ? x < y : x > y
            case (_?, nil): return true
            case (nil, _?): return false
            default: return a.name.localizedStandardCompare(b.name) == .orderedAscending
            }
        }
    }

    public func rosterDelta(for model: AAModel, roster: Set<String>, metric: IntelligenceMetric) -> Double? {
        rosterDelta(for: model, roster: roster, benchmarkID: metric.rawValue)
    }

    public func rosterDelta(for model: AAModel, roster: Set<String>, benchmarkID: String) -> Double? {
        let desc = BenchmarkDescriptor.resolve(benchmarkID)
        let scores = models.filter { roster.contains($0.id) && $0.id != model.id }.compactMap { $0.value(for: benchmarkID) }
        guard let value = model.value(for: benchmarkID),
              let best = desc.lowerIsBetter ? scores.min() : scores.max() else { return nil }
        return desc.lowerIsBetter ? best - value : value - best
    }

    /// Positive always means `model` is BETTER than `baseline` on `benchmarkID` (even for lower-is-better metrics).
    public static func directionalDelta(model: AAModel, vs baseline: AAModel, benchmarkID: String) -> Double? {
        let desc = BenchmarkDescriptor.resolve(benchmarkID)
        guard let mv = model.value(for: benchmarkID), let bv = baseline.value(for: benchmarkID) else { return nil }
        return desc.lowerIsBetter ? bv - mv : mv - bv
    }

    /// Discovers canonical metrics plus every non-canonical numeric evaluation key present in the catalog.
    public func availableBenchmarks() -> [BenchmarkDescriptor] {
        var descriptors = IntelligenceMetric.allCases.map(BenchmarkDescriptor.canonical)
        let canonicalKeys = Set(IntelligenceMetric.allCases.compactMap(\.evaluationKey))
        var extraKeys = Set<String>()
        for m in models {
            for (k, v) in m.evaluations where v != nil && !canonicalKeys.contains(k) {
                extraKeys.insert(k)
            }
        }
        for key in extraKeys.sorted() {
            descriptors.append(BenchmarkDescriptor.dynamicEvaluation(key: key))
        }
        return descriptors
    }
}

// MARK: - Saved Rosters, Comparisons & Personalization Preferences

public struct SavedModelComparison: Codable, Identifiable, Equatable, Sendable {
    public var id = UUID()
    public var name: String
    public var modelIDs: Set<String>
    public var metric: IntelligenceMetric
    public var benchmarkIDs: [String]? = nil

    public init(name: String, modelIDs: Set<String>, metric: IntelligenceMetric, benchmarkIDs: [String]? = nil) {
        self.name = name
        self.modelIDs = modelIDs
        self.metric = metric
        self.benchmarkIDs = benchmarkIDs
    }
}

public struct SavedModelRoster: Codable, Identifiable, Equatable, Sendable {
    public var id = UUID()
    public var name: String
    public var modelIDs: Set<String>
    public var baselineModelID: String? = nil

    public init(name: String, modelIDs: Set<String>, baselineModelID: String? = nil) {
        self.name = name
        self.modelIDs = modelIDs
        self.baselineModelID = baselineModelID
    }
}

public enum ModelAccessKind: String, Codable, CaseIterable, Sendable, Identifiable {
    case subscription, apiKey, freeOrLocal, evaluating
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .subscription: "Subscription"
        case .apiKey: "API Pay-as-you-go"
        case .freeOrLocal: "Free / Local"
        case .evaluating: "Evaluating"
        }
    }
    public var symbol: String {
        switch self {
        case .subscription: "checkmark.seal"
        case .apiKey: "creditcard"
        case .freeOrLocal: "laptopcomputer"
        case .evaluating: "eye"
        }
    }
}

public enum ModelChartMode: String, Codable, CaseIterable, Sendable, Identifiable {
    case valueFrontier, speedVsIntelligence, reasoningReturns, benchmarkBars
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .valueFrontier: "Frontier"
        case .speedVsIntelligence: "Speed"
        case .reasoningReturns: "Reasoning"
        case .benchmarkBars: "Benchmarks"
        }
    }
    public var subtitle: String {
        switch self {
        case .valueFrontier: "Score vs API $/mo"
        case .speedVsIntelligence: "Score vs output tok/s"
        case .reasoningReturns: "Diminishing returns by effort"
        case .benchmarkBars: "Prioritized benchmarks side by side"
        }
    }
    public var symbol: String {
        switch self {
        case .valueFrontier: "chart.xyaxis.line"
        case .speedVsIntelligence: "bolt.horizontal.fill"
        case .reasoningReturns: "point.topleft.down.curvedto.point.bottomright.up"
        case .benchmarkBars: "chart.bar.xaxis"
        }
    }
}

public enum ModelWorkspaceScope: String, Codable, CaseIterable, Sendable, Identifiable {
    case overview, compare, releases, value, discover, saved
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .overview: "Overview"
        case .compare: "Compare"
        case .releases: "Releases"
        case .value: "Value"
        case .discover: "Catalog"
        case .saved: "Saved"
        }
    }
    public var symbol: String {
        switch self {
        case .overview: "square.grid.2x2"
        case .compare: "rectangle.split.2x1"
        case .releases: "sparkles"
        case .value: "dollarsign.circle"
        case .discover: "magnifyingglass"
        case .saved: "bookmark"
        }
    }
}

public struct RepresentativeWorkload: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var name: String
    public var runsPerDay: Double
    public var inputTokensPerRun: Int
    public var outputTokensPerRun: Int
    public var daysPerMonth: Double

    public init(id: UUID = UUID(), name: String, runsPerDay: Double,
                inputTokensPerRun: Int, outputTokensPerRun: Int, daysPerMonth: Double = 30) {
        self.id = id
        self.name = name
        self.runsPerDay = max(0, runsPerDay)
        self.inputTokensPerRun = max(0, inputTokensPerRun)
        self.outputTokensPerRun = max(0, outputTokensPerRun)
        self.daysPerMonth = max(1, daysPerMonth)
    }

    public static let defaults: [RepresentativeWorkload] = [
        RepresentativeWorkload(
            id: UUID(uuidString: "11111111-1111-4111-8111-000000000001")!,
            name: "Daily Coding Agent",
            runsPerDay: 40,
            inputTokensPerRun: 35_000,
            outputTokensPerRun: 4_000
        ),
        RepresentativeWorkload(
            id: UUID(uuidString: "11111111-1111-4111-8111-000000000002")!,
            name: "Deep Research Briefs",
            runsPerDay: 12,
            inputTokensPerRun: 80_000,
            outputTokensPerRun: 8_000
        ),
        RepresentativeWorkload(
            id: UUID(uuidString: "11111111-1111-4111-8111-000000000003")!,
            name: "Fast Triage Batch",
            runsPerDay: 300,
            inputTokensPerRun: 4_000,
            outputTokensPerRun: 600
        ),
    ]

    public var summary: String {
        let r = runsPerDay == floor(runsPerDay) ? "\(Int(runsPerDay))" : String(format: "%.1f", runsPerDay)
        return "\(r)/day · \(UsageCost.compactTokenCount(inputTokensPerRun)) in / \(UsageCost.compactTokenCount(outputTokensPerRun)) out"
    }
}

public struct ModelIntelligencePreferences: Codable, Equatable, Sendable {
    public var roster: Set<String> = []
    public var savedRosters: [SavedModelRoster]? = nil
    public var watchlist: Set<String> = []
    public var comparisons: [SavedModelComparison] = []
    // Explicit user mapping, never infer reasoning level or identity from a similar name.
    public var councilLinks: [String: String] = [:]

    // V32 personalization preferences (all decoded optionally for full backward compatibility).
    public var baselineModelID: String? = nil
    public var favorites: Set<String> = []
    public var accessOverrides: [String: ModelAccessKind] = [:]
    public var prioritizedBenchmarks: [String] = IntelligenceMetric.defaultPriorityIDs
    public var hiddenBenchmarks: Set<String> = []
    public var defaultSortMetricID: String = IntelligenceMetric.intelligence.rawValue
    public var defaultChartMode: ModelChartMode = .valueFrontier
    public var chartViewports: [String: ChartViewport] = [:]
    public var defaultScope: ModelWorkspaceScope = .overview
    public var workloads: [RepresentativeWorkload] = RepresentativeWorkload.defaults
    public var selectedWorkloadID: UUID? = RepresentativeWorkload.defaults.first?.id
    public var providerLinks: [String: ProviderID] = [:]
    public var acknowledgedDigestIDs: Set<String> = []
    public var councilEndpointURL: String? = nil
    public var rosterInitializedFromProviders: Bool = false
    public var disabledReasoningTiers: Set<CanonicalReasoningTier> = [.xhigh, .max]
    public var rememberedProviderModels: [String: Set<String>] = [:]

    // A nil provider selection awaits confirmation. An empty set is an explicit choice.
    public var publishedProviderIDs: Set<String>? = nil
    public var publishedComparisonIDs: [String]? = nil
    public var publishedLens: PublishedBenchmarkLens = .overall
    /// Per-model-family preferred reasoning tier. One row per family by default;
    /// explicit extra variants can still be added for side-by-side effort comparisons.
    public var preferredReasoningTierByFamily: [String: CanonicalReasoningTier] = [:]

    // Independent multi-source benchmark dashboard preferences (all optional for full backward compatibility).
    public var selectedBenchmarkSourceID: String? = nil
    public var selectedBenchmarkMetricID: String? = nil
    public var enabledBenchmarkSourceIDs: Set<String>? = nil
    public var multiSourceComparisonIDs: [String]? = nil
    public var savedMultiSourceComparisons: [SavedMultiSourceComparison]? = nil
    public var savedPreferredRosters: [SavedPreferredRoster]? = nil
    public var activeReasoningFilterTiers: Set<CanonicalReasoningTier>? = nil
    public var includePersistentModeInFilter: Bool = false
    /// Strictly opt-in and ignored in public customer-facing builds until written AA reuse permission is granted.
    public var allowPrivateAAConnector: Bool = false

    public init() {}

    enum CodingKeys: String, CodingKey {
        case roster, savedRosters, watchlist, comparisons, councilLinks
        case baselineModelID, favorites, accessOverrides, prioritizedBenchmarks, hiddenBenchmarks
        case defaultSortMetricID, defaultChartMode, defaultScope, chartViewports
        case workloads, selectedWorkloadID, providerLinks, acknowledgedDigestIDs, councilEndpointURL
        case rosterInitializedFromProviders, disabledReasoningTiers, rememberedProviderModels
        case publishedProviderIDs, publishedComparisonIDs, publishedLens, preferredReasoningTierByFamily
        case selectedBenchmarkSourceID, selectedBenchmarkMetricID, enabledBenchmarkSourceIDs
        case multiSourceComparisonIDs, savedMultiSourceComparisons, savedPreferredRosters
        case activeReasoningFilterTiers, includePersistentModeInFilter, allowPrivateAAConnector
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        roster = try c.decodeIfPresent(Set<String>.self, forKey: .roster) ?? []
        savedRosters = try c.decodeIfPresent([SavedModelRoster].self, forKey: .savedRosters)
        watchlist = try c.decodeIfPresent(Set<String>.self, forKey: .watchlist) ?? []
        comparisons = try c.decodeIfPresent([SavedModelComparison].self, forKey: .comparisons) ?? []
        councilLinks = try c.decodeIfPresent([String: String].self, forKey: .councilLinks) ?? [:]
        baselineModelID = try c.decodeIfPresent(String.self, forKey: .baselineModelID)
        favorites = try c.decodeIfPresent(Set<String>.self, forKey: .favorites) ?? []
        accessOverrides = try c.decodeIfPresent([String: ModelAccessKind].self, forKey: .accessOverrides) ?? [:]
        let rawPriority = try c.decodeIfPresent([String].self, forKey: .prioritizedBenchmarks)
        prioritizedBenchmarks = (rawPriority?.isEmpty == false) ? rawPriority! : IntelligenceMetric.defaultPriorityIDs
        hiddenBenchmarks = try c.decodeIfPresent(Set<String>.self, forKey: .hiddenBenchmarks) ?? []
        defaultSortMetricID = try c.decodeIfPresent(String.self, forKey: .defaultSortMetricID) ?? IntelligenceMetric.intelligence.rawValue
        defaultChartMode = try c.decodeIfPresent(ModelChartMode.self, forKey: .defaultChartMode) ?? .valueFrontier
        chartViewports = (try? c.decode([String: ChartViewport].self, forKey: .chartViewports)) ?? [:]
        defaultScope = try c.decodeIfPresent(ModelWorkspaceScope.self, forKey: .defaultScope) ?? .overview
        let rawWorkloads = try c.decodeIfPresent([RepresentativeWorkload].self, forKey: .workloads)
        workloads = (rawWorkloads?.isEmpty == false) ? rawWorkloads! : RepresentativeWorkload.defaults
        selectedWorkloadID = try c.decodeIfPresent(UUID.self, forKey: .selectedWorkloadID) ?? workloads.first?.id
        providerLinks = try c.decodeIfPresent([String: ProviderID].self, forKey: .providerLinks) ?? [:]
        acknowledgedDigestIDs = try c.decodeIfPresent(Set<String>.self, forKey: .acknowledgedDigestIDs) ?? []
        councilEndpointURL = try c.decodeIfPresent(String.self, forKey: .councilEndpointURL)
        rosterInitializedFromProviders = try c.decodeIfPresent(Bool.self, forKey: .rosterInitializedFromProviders) ?? false
        disabledReasoningTiers = try c.decodeIfPresent(Set<CanonicalReasoningTier>.self, forKey: .disabledReasoningTiers) ?? [.xhigh, .max]
        rememberedProviderModels = try c.decodeIfPresent([String: Set<String>].self, forKey: .rememberedProviderModels) ?? [:]
        publishedProviderIDs = try c.decodeIfPresent(Set<String>.self, forKey: .publishedProviderIDs)
        publishedComparisonIDs = try c.decodeIfPresent([String].self, forKey: .publishedComparisonIDs)
        publishedLens = (try? c.decode(PublishedBenchmarkLens.self, forKey: .publishedLens)) ?? .overall
        preferredReasoningTierByFamily = try c.decodeIfPresent([String: CanonicalReasoningTier].self, forKey: .preferredReasoningTierByFamily) ?? [:]
        selectedBenchmarkSourceID = try c.decodeIfPresent(String.self, forKey: .selectedBenchmarkSourceID)
        selectedBenchmarkMetricID = try c.decodeIfPresent(String.self, forKey: .selectedBenchmarkMetricID)
        enabledBenchmarkSourceIDs = try c.decodeIfPresent(Set<String>.self, forKey: .enabledBenchmarkSourceIDs)
        multiSourceComparisonIDs = try c.decodeIfPresent([String].self, forKey: .multiSourceComparisonIDs)
        savedMultiSourceComparisons = try c.decodeIfPresent([SavedMultiSourceComparison].self, forKey: .savedMultiSourceComparisons)
        savedPreferredRosters = try c.decodeIfPresent([SavedPreferredRoster].self, forKey: .savedPreferredRosters)
        activeReasoningFilterTiers = try c.decodeIfPresent(Set<CanonicalReasoningTier>.self, forKey: .activeReasoningFilterTiers)
        includePersistentModeInFilter = try c.decodeIfPresent(Bool.self, forKey: .includePersistentModeInFilter) ?? false
        allowPrivateAAConnector = try c.decodeIfPresent(Bool.self, forKey: .allowPrivateAAConnector) ?? false
    }

    public var activeWorkload: RepresentativeWorkload {
        if let id = selectedWorkloadID, let hit = workloads.first(where: { $0.id == id }) {
            return hit
        }
        return workloads.first ?? RepresentativeWorkload.defaults[0]
    }

    public var visiblePrioritizedBenchmarks: [BenchmarkDescriptor] {
        let filtered = prioritizedBenchmarks.filter { !hiddenBenchmarks.contains($0) }
        let ids = filtered.isEmpty ? IntelligenceMetric.defaultPriorityIDs.filter { !hiddenBenchmarks.contains($0) } : filtered
        return (ids.isEmpty ? [IntelligenceMetric.intelligence.rawValue] : ids).map(BenchmarkDescriptor.resolve)
    }

    public func effectiveBaselineID(in catalog: AACatalog?) -> String? {
        guard let id = baselineModelID else { return nil }
        guard let catalog else { return id }
        return catalog.model(id: id) != nil ? id : nil
    }
}

// MARK: - Council Personal Benchmark Report & Live Standing Converter

public struct CouncilBenchmarkReport: Codable, Equatable, Sendable {
    public enum GateTier: String, Codable, Equatable, Sendable {
        case verified, emerging, exploratory, unobserved

        public var label: String {
            switch self {
            case .verified: "Verified"
            case .emerging: "Emerging"
            case .exploratory: "Early sign"
            case .unobserved: "No votes yet"
            }
        }
    }

    public struct Entry: Codable, Identifiable, Equatable, Sendable {
        public var id: String { contestant_id }
        public let contestant_id: String
        public let personal_index: Double
        public let index_ci_low: Double
        public let index_ci_high: Double
        public let n_raw: Int
        public let n_eff: Double
        public let gate: String
        public let category: String?
        public let wins: Int?
        public let losses: Int?
        public let ties: Int?
        public let ecao_usd: Double?
        public let etao_sec: Double?
        public let median_tok_s: Double?
        public let drift_status: String?

        public init(contestant_id: String, personal_index: Double, index_ci_low: Double,
                    index_ci_high: Double, n_raw: Int, n_eff: Double, gate: String,
                    category: String? = nil, wins: Int? = nil, losses: Int? = nil, ties: Int? = nil,
                    ecao_usd: Double? = nil, etao_sec: Double? = nil, median_tok_s: Double? = nil,
                    drift_status: String? = nil) {
            self.contestant_id = contestant_id
            self.personal_index = personal_index
            self.index_ci_low = index_ci_low
            self.index_ci_high = index_ci_high
            self.n_raw = n_raw
            self.n_eff = n_eff
            self.gate = gate
            self.category = category
            self.wins = wins
            self.losses = losses
            self.ties = ties
            self.ecao_usd = ecao_usd
            self.etao_sec = etao_sec
            self.median_tok_s = median_tok_s
            self.drift_status = drift_status
        }

        public var observedIndex: Double? { n_raw > 0 ? personal_index : nil }

        public var gateTier: GateTier {
            if n_raw <= 0 { return .unobserved }
            if gate.lowercased() == "verified" || n_eff >= 15 { return .verified }
            if n_raw >= 5 { return .emerging }
            return .exploratory
        }
    }

    public struct Board: Codable, Equatable, Sendable {
        public let entries: [Entry]
        public let statistical_tie_top2: Bool?
        public let p_leader_beats_runner_up: Double?

        public init(entries: [Entry], statistical_tie_top2: Bool? = nil, p_leader_beats_runner_up: Double? = nil) {
            self.entries = entries
            self.statistical_tie_top2 = statistical_tie_top2
            self.p_leader_beats_runner_up = p_leader_beats_runner_up
        }
    }

    public let generated_at: String
    public let total_comparisons: Int
    public let total_calls: Int?
    public let leaderboards: [String: Board]

    public init(generated_at: String, total_comparisons: Int, total_calls: Int? = nil, leaderboards: [String: Board]) {
        self.generated_at = generated_at
        self.total_comparisons = total_comparisons
        self.total_calls = total_calls
        self.leaderboards = leaderboards
    }

    public var global: [Entry] { leaderboards["__global__"]?.entries ?? [] }

    public var categories: [String] {
        leaderboards.keys.filter { $0 != "__global__" }.sorted()
    }

    /// Returns per-category entries for a specific contestant ID (excluding `__global__`).
    public func categoryEntries(for contestantID: String) -> [(category: String, entry: Entry)] {
        categories.compactMap { cat in
            guard let entry = leaderboards[cat]?.entries.first(where: { $0.contestant_id == contestantID }) else { return nil }
            return (cat, entry)
        }
    }
}

/// Decodes Council Host's live `GET /preferences?mode=equal` standing JSON and converts it
/// cleanly into a `CouncilBenchmarkReport` without parallel benchmark infrastructure.
public struct CouncilStandingResponse: Decodable, Sendable {
    public struct Row: Decodable, Sendable {
        public let id: String
        public let seat: String?
        public let name: String?
        public let compared: Int?
        public let preferred: Int?
        public let tied: Int?
        public let rejected: Int?
        public let index: Double?
        public let low: Double?
        public let high: Double?
        public let sample: Double?
        public let gate: String?
    }

    public let mode: String?
    public let votes: Int
    public let sure: Double?
    public let rows: [Row]

    public func toBenchmarkReport(generatedAt: Date = Date()) -> CouncilBenchmarkReport {
        let iso = ISO8601DateFormatter().string(from: generatedAt)
        let entries = rows.map { row in
            let nRaw = row.compared ?? ((row.preferred ?? 0) + (row.tied ?? 0) + (row.rejected ?? 0))
            return CouncilBenchmarkReport.Entry(
                contestant_id: row.id,
                personal_index: row.index ?? 0,
                index_ci_low: row.low ?? 0,
                index_ci_high: row.high ?? 0,
                n_raw: nRaw,
                n_eff: row.sample ?? Double(nRaw),
                gate: row.gate ?? "exploratory",
                wins: row.preferred,
                losses: row.rejected,
                ties: row.tied
            )
        }
        let board = CouncilBenchmarkReport.Board(entries: entries, statistical_tie_top2: nil, p_leader_beats_runner_up: sure)
        return CouncilBenchmarkReport(generated_at: iso, total_comparisons: votes, leaderboards: ["__global__": board])
    }
}
