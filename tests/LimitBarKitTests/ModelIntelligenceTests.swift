import Foundation
import Testing
@testable import LimitBarKit

struct ModelIntelligenceTests {
    private func page() throws -> AAFreePage {
        try JSONDecoder().decode(AAFreePage.self, from: Data("""
        {"intelligence_index_version":5.1,"pagination":{"page":1,"total_pages":2,"has_more":true},"data":[
        {"id":"a","name":"A (High)","slug":"a","release_date":"2026-12-01","model_creator":{"id":"x","name":"X"},"evaluations":{"artificial_analysis_intelligence_index":0,"artificial_analysis_coding_index":null},"pricing":{"price_1m_input_tokens":2},"performance_v3":null},
        {"id":"b","name":"A (Low)","slug":"b","release_date":null,"model_creator":{"id":"x","name":"X"},"evaluations":{"artificial_analysis_intelligence_index":30},"pricing":{"price_1m_input_tokens":1},"performance_v3":{"mean_output_tokens_per_second":42}}]}
        """.utf8))
    }
    @Test func variantsAndMissing() throws {
        let p = try page()
        #expect(p.pagination.has_more)
        #expect(p.data[0].id != p.data[1].id)
        #expect(p.data[0].value(.intelligence) == 0)
        #expect(p.data[0].value(.coding) == nil)
        #expect(p.data[0].value(.speed) == nil)
        #expect(p.data[1].value(.speed) == 42)
        let c = AACatalog(models: p.data, fetchedAt: .now, indexVersion: p.intelligence_index_version)
        #expect(c.sorted(p.data, metric: .intelligence).map(\.id) == ["b","a"])
        #expect(c.sorted(p.data, metric: .inputPrice).map(\.id) == ["b","a"])
        #expect(c.rosterDelta(for: p.data[1], roster: ["a"], metric: .intelligence) == 30)
        #expect(c.rosterDelta(for: p.data[1], roster: ["a"], metric: .inputPrice) == 1)
        #expect(c.rosterDelta(for: p.data[1], roster: ["a"], metric: .coding) == nil)
    }
    @Test func preferencesRoundTrip() throws {
        var p = ModelIntelligencePreferences()
        p.roster = ["a"]; p.watchlist = ["b"]
        p.savedRosters = [.init(name: "Personal", modelIDs: ["a"])]
        p.comparisons = [.init(name: "Work", modelIDs: ["a","b"], metric: .coding)]
        p.councilLinks = ["a":"seat|model|cli"]
        let restored = try JSONDecoder().decode(ModelIntelligencePreferences.self, from: JSONEncoder().encode(p))
        #expect(restored.roster == p.roster)
        #expect(restored.watchlist == p.watchlist)
        #expect(restored.savedRosters?.first?.modelIDs == ["a"])
        #expect(restored.comparisons == p.comparisons)
        #expect(restored.councilLinks == p.councilLinks)
    }
    @Test func councilUnobservedIsNotScore() throws {
        let report = try JSONDecoder().decode(CouncilBenchmarkReport.self, from: Data("""
        {"generated_at":"2026-12-27","total_comparisons":0,"leaderboards":{"__global__":{"entries":[{"contestant_id":"seat|model|cli","personal_index":50,"index_ci_low":0,"index_ci_high":100,"n_raw":0,"n_eff":0,"gate":"exploratory"}]}}}
        """.utf8))
        #expect(report.global.first?.observedIndex == nil)
    }
}
