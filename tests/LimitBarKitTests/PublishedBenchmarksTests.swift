import Foundation
import Testing
@testable import LimitBarKit

struct PublishedBenchmarksTests {
    @Test func readsFreeAPICostPerTaskAndKeepsUnknownSeparateFromZero() throws {
        let payload = """
        {"intelligence_index_version":5.1,"pagination":{"page":1,"total_pages":1,"has_more":false},"data":[
        {"id":"priced","name":"Priced","slug":"priced","model_creator":{"id":"p","name":"Provider"},"evaluations":{},"pricing":{},"artificial_analysis_intelligence_index_cost":{"total_cost":3495.62,"cost_per_task":{"total_cost":5.01}}},
        {"id":"zero","name":"Zero","slug":"zero","model_creator":{"id":"p","name":"Provider"},"evaluations":{},"pricing":{},"artificial_analysis_intelligence_index_cost":{"cost_per_task":{"total_cost":0}}},
        {"id":"unknown","name":"Unknown","slug":"unknown","model_creator":{"id":"p","name":"Provider"},"evaluations":{},"pricing":{"price_1m_input_tokens":0,"price_1m_output_tokens":0},"artificial_analysis_intelligence_index_cost":{"total_cost":42}},
        {"id":"legacy","name":"Legacy","slug":"legacy","model_creator":{"id":"p","name":"Provider"},"evaluations":{},"pricing":{}}]}
        """
        let models = try JSONDecoder().decode(AAFreePage.self, from: Data(payload.utf8)).data
        #expect(models.map(\.publishedCostPerTask) == [5.01, 0, nil, nil])
        let restored = try JSONDecoder().decode([AAModel].self, from: JSONEncoder().encode(models))
        #expect(restored == models)
    }

    @Test func migratesAndPreservesExplicitEmptyPreferences() throws {
        let old = Data(#"{"roster":["alpha"],"favorites":["alpha"],"hiddenBenchmarks":["coding"],"rosterInitializedFromProviders":true}"#.utf8)
        var prefs = try JSONDecoder().decode(ModelIntelligencePreferences.self, from: old)
        #expect(prefs.roster == ["alpha"])
        #expect(prefs.favorites == ["alpha"])
        #expect(prefs.hiddenBenchmarks == ["coding"])
        #expect(prefs.publishedProviderIDs == nil)
        #expect(prefs.publishedComparisonIDs == nil)
        prefs.publishedProviderIDs = []
        prefs.publishedComparisonIDs = []
        prefs.publishedLens = .executor
        let restored = try JSONDecoder().decode(ModelIntelligencePreferences.self, from: JSONEncoder().encode(prefs))
        #expect(restored == prefs)
    }

    @Test func currentPickerAndInitialComparisonAreScoped() {
        let newer = model("alpha-high", name: "Alpha (High)", provider: "anthropic")
        let first = model("alpha-low", name: "Alpha (Low)", provider: "anthropic")
        let second = model("beta", name: "Beta", provider: "openai")
        let other = model("new", name: "New", provider: "other")
        let old = model("old", name: "Old", provider: "openai", speed: nil)
        let future = model("future", name: "Future", provider: "openai", release: "2030-01-01")
        let catalog = AACatalog(models: [newer, first, second, other, old, future],
                                fetchedAt: Date(timeIntervalSince1970: 1_800_000_000), indexVersion: 5.1)
        let current = PublishedBenchmarks.currentModels(in: catalog)
        #expect(current.map(\.id) == ["alpha-high", "alpha-low", "beta", "new"])
        var prefs = ModelIntelligencePreferences()
        #expect(PublishedBenchmarks.defaultComparison(from: current, providers: ["openai"], preferences: prefs).isEmpty)
        prefs.roster = ["alpha-high", "alpha-low", "beta", "new", "old"]
        prefs.baselineModelID = "alpha-low"
        #expect(PublishedBenchmarks.defaultComparison(from: current, providers: ["anthropic", "openai"], preferences: prefs)
                == ["alpha-low", "beta"])
    }

    @Test func tradeoffUsesSelectedLensAndOnlyComparablePublishedCosts() throws {
        let fast = model("fast", intelligence: 54, coding: 71, cost: 0)
        let strong = model("strong", intelligence: 60, coding: 65, cost: 2)
        let unknown = model("unknown", intelligence: 88, cost: nil)
        let models = [strong, fast, unknown]
        let tradeoff = try #require(PublishedBenchmarks.tradeoff(models, lens: .overall))
        #expect(tradeoff.value.id == "fast")
        #expect(tradeoff.strongest.id == "strong")
        #expect(tradeoff.scoreGap == 6)
        #expect(tradeoff.savedUSDPerTask == 2)
        #expect(PublishedBenchmarks.tradeoff(models, lens: .overall, minimumScore: 57)?.value.id == "strong")
        #expect(PublishedBenchmarks.tradeoff(models, lens: .overall, minimumScore: 61) == nil)
        #expect(PublishedBenchmarks.tradeoff(models, lens: .executor)?.strongest.id == "fast")
        #expect(PublishedBenchmarks.tradeoff(models, lens: .orchestrator) == nil)
    }

    private func model(
        _ id: String, name: String? = nil, provider: String = "test", release: String = "2026-12-01",
        speed: Double? = 25, intelligence: Double = 60, coding: Double? = nil, cost: Double? = nil
    ) -> AAModel {
        AAModel(id: id, name: name ?? id, slug: id, release_date: release,
                model_creator: .init(id: provider, name: provider),
                evaluations: ["artificial_analysis_intelligence_index": intelligence, "artificial_analysis_coding_index": coding],
                performance_v3: ["mean_output_tokens_per_second": speed],
                artificial_analysis_intelligence_index_cost: cost.map(AAModel.EvaluationCost.init(costPerTask:)))
    }
}
