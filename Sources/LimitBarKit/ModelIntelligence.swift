import Foundation

public enum IntelligenceMetric: String, Codable, CaseIterable, Sendable {
    case intelligence, coding, agentic, speed, firstAnswer, inputPrice, outputPrice
    public var title: String {
        switch self {
        case .intelligence: "Intelligence"
        case .coding: "Coding"
        case .agentic: "Agentic"
        case .speed: "Output tok/s"
        case .firstAnswer: "First answer (s)"
        case .inputPrice: "Input $/1M"
        case .outputPrice: "Output $/1M"
        }
    }
    public var lowerIsBetter: Bool {
        self == .firstAnswer || self == .inputPrice || self == .outputPrice
    }
}

public struct AAModel: Codable, Identifiable, Equatable, Sendable {
    public struct Creator: Codable, Equatable, Sendable { public let id: String; public let name: String }
    public let id: String
    public let name: String
    public let slug: String
    public let release_date: String?
    public let model_creator: Creator
    public let evaluations: [String: Double?]
    public let pricing: [String: Double?]
    public let performance_v3: [String: Double?]?
    public func value(_ metric: IntelligenceMetric) -> Double? {
        switch metric {
        case .intelligence: evaluations["artificial_analysis_intelligence_index"] ?? nil
        case .coding: evaluations["artificial_analysis_coding_index"] ?? nil
        case .agentic: evaluations["artificial_analysis_agentic_index"] ?? nil
        case .speed: performance_v3?["mean_output_tokens_per_second"] ?? nil
        case .firstAnswer: performance_v3?["mean_time_to_first_answer_token_seconds"] ?? nil
        case .inputPrice: pricing["price_1m_input_tokens"] ?? nil
        case .outputPrice: pricing["price_1m_output_tokens"] ?? nil
        }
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

public struct AACatalog: Codable, Sendable {
    public let models: [AAModel]
    public let fetchedAt: Date
    public let indexVersion: Double
    public init(models: [AAModel], fetchedAt: Date, indexVersion: Double) {
        self.models = models; self.fetchedAt = fetchedAt; self.indexVersion = indexVersion
    }
    public func sorted(_ candidates: [AAModel], metric: IntelligenceMetric) -> [AAModel] {
        candidates.sorted { a, b in
            switch (a.value(metric), b.value(metric)) {
            case let (x?, y?) where x != y: return metric.lowerIsBetter ? x < y : x > y
            case (_?, nil): return true
            case (nil, _?): return false
            default: return a.name.localizedStandardCompare(b.name) == .orderedAscending
            }
        }
    }
    public func rosterDelta(for model: AAModel, roster: Set<String>, metric: IntelligenceMetric) -> Double? {
        let scores = models.filter { roster.contains($0.id) && $0.id != model.id }.compactMap { $0.value(metric) }
        guard let value = model.value(metric), let best = metric.lowerIsBetter ? scores.min() : scores.max() else { return nil }
        return metric.lowerIsBetter ? best - value : value - best
    }
}

public struct SavedModelComparison: Codable, Identifiable, Equatable, Sendable {
    public var id = UUID()
    public var name: String
    public var modelIDs: Set<String>
    public var metric: IntelligenceMetric
    public init(name: String, modelIDs: Set<String>, metric: IntelligenceMetric) {
        self.name = name; self.modelIDs = modelIDs; self.metric = metric
    }
}

public struct CouncilBenchmarkReport: Codable, Sendable {
    public struct Entry: Codable, Identifiable, Sendable {
        public var id: String { contestant_id }
        public let contestant_id: String
        public let personal_index: Double
        public let index_ci_low: Double
        public let index_ci_high: Double
        public let n_raw: Int
        public let n_eff: Double
        public let gate: String
        public var observedIndex: Double? { n_raw > 0 ? personal_index : nil }
    }
    public struct Board: Codable, Sendable { public let entries: [Entry] }
    public let generated_at: String
    public let total_comparisons: Int
    public let leaderboards: [String: Board]
    public var global: [Entry] { leaderboards["__global__"]?.entries ?? [] }
}

public struct SavedModelRoster: Codable, Identifiable, Sendable {
    public var id = UUID()
    public var name: String
    public var modelIDs: Set<String>
    public init(name: String, modelIDs: Set<String>) { self.name = name; self.modelIDs = modelIDs }
}

public struct ModelIntelligencePreferences: Codable, Sendable {
    public var roster: Set<String> = []
    public var savedRosters: [SavedModelRoster]? = nil
    public var watchlist: Set<String> = []
    public var comparisons: [SavedModelComparison] = []
    // Explicit user mapping, never infer reasoning level or identity from a similar name.
    public var councilLinks: [String: String] = [:]
    public init() {}
}
