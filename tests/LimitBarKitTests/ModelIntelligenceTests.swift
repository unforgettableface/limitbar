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

    @Test func comparisonVariantSwitchKeepsDefaultsAndExistingColumns() {
        var prefs = ModelIntelligencePreferences()
        let defaults = ["high", "other"]
        let switched = PublishedComparisonSelection.replacing("high", with: "low", in: prefs.publishedComparisonIDs ?? defaults)
        #expect(switched == ["low", "other"])
        #expect(prefs.publishedComparisonIDs == nil)
        prefs.publishedComparisonIDs = switched
        #expect(PublishedComparisonSelection.replacing("low", with: "other", in: switched) == ["other", "low"])
        #expect(PublishedComparisonSelection.replacing("low", with: "low", in: switched) == switched)
        #expect(PublishedComparisonSelection.replacing("missing", with: "new", in: switched) == switched)
        #expect(prefs.roster.isEmpty && prefs.comparisons.isEmpty)
        #expect(!PublishedComparisonSelection.canReplace("guest", with: "low", in: switched, guestID: "guest"))
        #expect(!PublishedComparisonSelection.canReplace("low", with: "guest", in: switched, guestID: "guest"))
        #expect(PublishedComparisonSelection.canReplace("guest", with: "new", in: switched, guestID: "guest"))
        #expect(PublishedComparisonSelection.canReplace("low", with: "other", in: switched, guestID: "guest"))
    }

    @Test func compoundFallbackLabelsStayInOneModelFamily() throws {
        let creator = AAModel.Creator(id: "anthropic", name: "Anthropic")
        let variants = [("Low", "-low", 1), ("Medium", "-medium", 2),
                        ("High", "-high", 3), ("Xhigh", "-xhigh", 4), ("Max", "", 5)]
        for family in ["Opus", "Sonnet"] {
            let models = variants.map { effort, suffix, rank in
                AAModel(id: "\(family)-\(rank)", name: "Claude \(family) 5.6 (\(effort), Default Fallback)",
                        slug: "claude-\(family.lowercased())-5-6\(suffix)", release_date: "2026-12-01",
                        model_creator: creator, evaluations: ["artificial_analysis_intelligence_index": Double(rank)],
                        pricing: [:], performance_v3: [:])
            }
            #expect(Set(models.map { $0.reasoningVariant.familyKey }).count == 1)
            #expect(Set(models.map { $0.reasoningVariant.familyTitle }) == ["Claude \(family) 5.6"])
            #expect(models.map { $0.reasoningVariant.effortRank } == [1, 2, 3, 4, 5])
            #expect(models.map { $0.reasoningVariant.variantLabel } == ["Low", "Medium", "High", "XHigh", "Max"])
            #expect(models.allSatisfy { $0.name.contains("Default Fallback") })
            let catalog = AACatalog(models: models, fetchedAt: .now, indexVersion: 5.1)
            let tree = RosterHierarchyBuilder.buildTree(catalog: catalog, activeReadings: [], preferences: .init())
            #expect(tree.first?.families.count == 1)
            #expect(tree.first?.families.first?.variants.count == 5)
        }
    }

    @Test func rankedComparisonPreservesSelectedEffortsAndMissingValues() throws {
        let creator = AAModel.Creator(id: "anthropic", name: "Anthropic")
        func m(_ id: String, _ name: String, _ score: Double?) -> AAModel {
            AAModel(id: id, name: name, slug: id, release_date: "2026-12-01", model_creator: creator,
                    evaluations: ["artificial_analysis_intelligence_index": score], pricing: [:],
                    performance_v3: ["mean_output_tokens_per_second": 50])
        }
        let low = m("low", "A (Low)", 30), high = m("high", "A (High)", 60)
        let other = m("other", "B", 45), missing = m("missing", "C", nil)
        let catalog = AACatalog(models: [low, high, other, missing], fetchedAt: .now, indexVersion: 5.1)
        let ranked = PublishedBenchmarks.rankedModels(in: catalog, providers: ["anthropic"], selectedIDs: ["low", "high"], preferences: .init(), lens: .overall)
        #expect(ranked.map(\.id) == ["high", "other", "low", "missing"])
        let single = PublishedBenchmarks.rankedModels(in: catalog, providers: ["anthropic"], selectedIDs: ["low"], preferences: .init(), lens: .overall)
        #expect(single.map(\.id) == ["other", "low", "missing"])
        #expect(PublishedBenchmarks.score(missing, for: .overall) == nil)
    }

    @Test func radarUsesOnlySharedFinitePublishedDomainIndices() {
        let creator = AAModel.Creator(id: "anthropic", name: "Anthropic")
        func m(_ id: String, _ evaluations: [String: Double?]) -> AAModel {
            AAModel(id: id, name: id, slug: id, release_date: "2026-12-01", model_creator: creator,
                    evaluations: evaluations, pricing: [:], performance_v3: [:])
        }
        let a = m("a", ["artificial_analysis_engineering_index": 0,
                         "artificial_analysis_economics_index": 70,
                         "artificial_analysis_legal_index": 25,
                         "artificial_analysis_finance_and_accounting_index": 40])
        let b = m("b", ["artificial_analysis_engineering_index": 80,
                         "artificial_analysis_economics_index": 30,
                         "artificial_analysis_legal_index": nil,
                         "artificial_analysis_finance_and_accounting_index": 101])
        #expect(PublishedBenchmarks.radarAxes(for: [a, b]).map(\.title) == ["Engineering", "Economics"])
        #expect(PublishedBenchmarks.radarAxes(for: []).isEmpty)
    }

    @Test func variantsAndMissing() throws {
        let p = try page()
        #expect(p.pagination.has_more)
        #expect(p.data[0].id != p.data[1].id)
        #expect(p.data[0].value(.intelligence) == 0)
        #expect(p.data[0].value(.coding) == nil)
        #expect(p.data[0].value(.speed) == nil)
        #expect(p.data[1].value(.speed) == 42)
        // Missing output price means blendedPrice AND workload cost MUST stay nil (never fabricated).
        #expect(p.data[0].value(.blendedPrice) == nil)
        #expect(WorkloadCostEstimator.estimate(for: p.data[0], workload: RepresentativeWorkload.defaults[0]) == nil)

        let c = AACatalog(models: p.data, fetchedAt: .now, indexVersion: p.intelligence_index_version)
        #expect(c.sorted(p.data, metric: .intelligence).map(\.id) == ["b", "a"])
        #expect(c.sorted(p.data, metric: .inputPrice).map(\.id) == ["b", "a"])
        #expect(c.rosterDelta(for: p.data[1], roster: ["a"], metric: .intelligence) == 30)
        #expect(c.rosterDelta(for: p.data[1], roster: ["a"], metric: .inputPrice) == 1)
        #expect(c.rosterDelta(for: p.data[1], roster: ["a"], metric: .coding) == nil)
    }

    @Test func legacyPreferencesDecodeAndV32RoundTrip() throws {
        // Legacy ea5df93 preferences.json format without any V32 keys must load cleanly with defaults.
        let legacyJSON = Data(#"{"roster":["a"],"watchlist":["b"],"comparisons":[],"councilLinks":{"a":"seat|model|cli"}}"#.utf8)
        let decodedLegacy = try JSONDecoder().decode(ModelIntelligencePreferences.self, from: legacyJSON)
        #expect(decodedLegacy.roster == ["a"])
        #expect(decodedLegacy.watchlist == ["b"])
        #expect(decodedLegacy.councilLinks == ["a": "seat|model|cli"])
        #expect(decodedLegacy.defaultChartMode == .valueFrontier)
        #expect(decodedLegacy.defaultScope == .overview)
        #expect(decodedLegacy.prioritizedBenchmarks == IntelligenceMetric.defaultPriorityIDs)
        #expect(decodedLegacy.workloads.count == 3)

        var p = ModelIntelligencePreferences()
        p.roster = ["a", "b"]
        p.watchlist = ["c"]
        p.savedRosters = [.init(name: "Personal", modelIDs: ["a"], baselineModelID: "a")]
        p.comparisons = [.init(name: "Work", modelIDs: ["a", "b"], metric: .coding, benchmarkIDs: ["coding", "speed"])]
        p.councilLinks = ["a": "seat|model|cli"]
        p.baselineModelID = "a"
        p.favorites = ["a"]
        p.accessOverrides = ["a": .subscription, "b": .apiKey]
        p.prioritizedBenchmarks = ["coding", "agentic", "intelligence"]
        p.hiddenBenchmarks = ["math"]
        p.defaultSortMetricID = "coding"
        p.defaultChartMode = .reasoningReturns
        p.defaultScope = .value
        let customW = RepresentativeWorkload(name: "Custom Eval", runsPerDay: 10, inputTokensPerRun: 20_000, outputTokensPerRun: 5_000)
        p.workloads = [customW]
        p.selectedWorkloadID = customW.id
        p.providerLinks = ["a": .claude]
        p.councilEndpointURL = "https://example.com"

        let restored = try JSONDecoder().decode(ModelIntelligencePreferences.self, from: JSONEncoder().encode(p))
        #expect(restored == p)
        #expect(restored.visiblePrioritizedBenchmarks.map(\.id) == ["coding", "agentic", "intelligence"])
        #expect(restored.activeWorkload.name == "Custom Eval")
    }

    @Test func dynamicBenchmarksAndBlendedPricing() throws {
        let m = AAModel(
            id: "m1",
            name: "Demo (High)",
            slug: "demo-high",
            release_date: "2026-12-20",
            model_creator: .init(id: "anthropic", name: "Anthropic"),
            evaluations: [
                "artificial_analysis_intelligence_index": 64,
                "swe_bench": 72.5,
                "gpqa": 81.0,
            ],
            pricing: [
                "price_1m_input_tokens": 4.0,
                "price_1m_output_tokens": 20.0,
            ],
            performance_v3: ["mean_output_tokens_per_second": 60.0]
        )
        #expect(m.value(.blendedPrice) == 8.0) // (3*4 + 20) / 4
        #expect(m.value(for: "eval:swe_bench") == 72.5)
        #expect(BenchmarkDescriptor.resolve("eval:swe_bench").title == "SWE-bench")
        let cat = AACatalog(models: [m], fetchedAt: .now, indexVersion: 5.1)
        let extra = cat.availableBenchmarks().filter(\.isDynamic).map(\.id)
        #expect(extra == ["eval:gpqa", "eval:swe_bench"])
    }

    @Test func reasoningCurvesAndParetoFrontier() throws {
        let creator = AAModel.Creator(id: "acme", name: "Acme")
        let low = AAModel(
            id: "fam-low", name: "Nova 5 (Low)", slug: "nova-5-low", release_date: "2026-12-01",
            model_creator: creator,
            evaluations: ["artificial_analysis_intelligence_index": 50],
            pricing: ["price_1m_input_tokens": 1.0, "price_1m_output_tokens": 4.0],
            performance_v3: ["mean_output_tokens_per_second": 140]
        )
        let med = AAModel(
            id: "fam-med", name: "Nova 5 (Medium)", slug: "nova-5-med", release_date: "2026-12-01",
            model_creator: creator,
            evaluations: ["artificial_analysis_intelligence_index": 59],
            pricing: ["price_1m_input_tokens": 2.0, "price_1m_output_tokens": 8.0],
            performance_v3: ["mean_output_tokens_per_second": 95]
        )
        let high = AAModel(
            id: "fam-high", name: "Nova 5 (High)", slug: "nova-5-high", release_date: "2026-12-01",
            model_creator: creator,
            evaluations: ["artificial_analysis_intelligence_index": 61],
            pricing: ["price_1m_input_tokens": 6.0, "price_1m_output_tokens": 24.0],
            performance_v3: ["mean_output_tokens_per_second": 50]
        )
        let dominated = AAModel(
            id: "dom", name: "Old Model", slug: "old", release_date: "2026-01-01",
            model_creator: creator,
            evaluations: ["artificial_analysis_intelligence_index": 48],
            pricing: ["price_1m_input_tokens": 5.0, "price_1m_output_tokens": 20.0],
            performance_v3: ["mean_output_tokens_per_second": 40]
        )
        let unpriced = AAModel(
            id: "noprice", name: "Private Weights", slug: "priv", release_date: "2026-12-10",
            model_creator: creator,
            evaluations: ["artificial_analysis_intelligence_index": 70],
            pricing: [:],
            performance_v3: nil
        )

        let w = RepresentativeWorkload(name: "Test", runsPerDay: 10, inputTokensPerRun: 100_000, outputTokensPerRun: 0, daysPerMonth: 1)
        // 1M input tokens at $1/1M = $1.00
        let est = WorkloadCostEstimator.estimate(for: low, workload: w)
        #expect(est?.monthlyUSD == 1.0)
        #expect(WorkloadCostEstimator.estimate(for: unpriced, workload: w) == nil)

        let frontier = WorkloadCostEstimator.paretoFrontier(
            models: [low, med, high, dominated, unpriced],
            qualityMetricID: "intelligence",
            costEstimator: { WorkloadCostEstimator.estimate(for: $0, workload: w)?.monthlyUSD }
        )
        #expect(frontier == Set(["fam-low", "fam-med", "fam-high"]))
        #expect(!frontier.contains("dom"))
        #expect(!frontier.contains("noprice"))

        let curves = WorkloadCostEstimator.reasoningCurves(in: [high, low, med, dominated], metricID: "intelligence", workload: w)
        #expect(curves.count == 1)
        #expect(curves[0].steps.map(\.model.id) == ["fam-low", "fam-med", "fam-high"])
        #expect(curves[0].steps[1].deltaScoreFromPrevious == 9)
        #expect(curves[0].steps[1].costMultiplierFromPrevious == 2.0)
        #expect(curves[0].steps[2].deltaScoreFromPrevious == 2)
        #expect(abs((curves[0].steps[2].costMultiplierFromPrevious ?? 0) - 3.0) < 1e-9)
    }

    @Test func catalogDiffMethodologyAndReleaseClassification() throws {
        let t0 = Date(timeIntervalSince1970: 1_798_000_000)
        let now = t0.addingTimeInterval(3 * 86_400)
        let base = AAModel(
            id: "base", name: "Base (High)", slug: "base-high", release_date: "2026-11-01",
            model_creator: .init(id: "anthropic", name: "Anthropic"),
            evaluations: ["artificial_analysis_intelligence_index": 60, "artificial_analysis_coding_index": 58],
            pricing: ["price_1m_input_tokens": 4.0, "price_1m_output_tokens": 20.0],
            performance_v3: ["mean_output_tokens_per_second": 55]
        )
        let baseNew = AAModel(
            id: "base", name: "Base (High)", slug: "base-high", release_date: "2026-11-01",
            model_creator: .init(id: "anthropic", name: "Anthropic"),
            evaluations: ["artificial_analysis_intelligence_index": 62, "artificial_analysis_coding_index": 58],
            pricing: ["price_1m_input_tokens": 3.0, "price_1m_output_tokens": 15.0],
            performance_v3: ["mean_output_tokens_per_second": 55]
        )
        let upgrade = AAModel(
            id: "up", name: "Frontier X (Max)", slug: "fx-max", release_date: "2026-12-20",
            model_creator: .init(id: "openai", name: "OpenAI"),
            evaluations: ["artificial_analysis_intelligence_index": 66, "artificial_analysis_coding_index": 61],
            pricing: ["price_1m_input_tokens": 5.0, "price_1m_output_tokens": 25.0],
            performance_v3: ["mean_output_tokens_per_second": 48]
        )
        let valueAlt = AAModel(
            id: "val", name: "Flash Z", slug: "fz", release_date: "2026-12-22",
            model_creator: .init(id: "google", name: "Google"),
            evaluations: ["artificial_analysis_intelligence_index": 60.5],
            pricing: ["price_1m_input_tokens": 0.8, "price_1m_output_tokens": 4.0],
            performance_v3: ["mean_output_tokens_per_second": 140]
        )
        let famVar = AAModel(
            id: "base-med", name: "Base (Medium)", slug: "base-med", release_date: "2026-12-18",
            model_creator: .init(id: "anthropic", name: "Anthropic"),
            evaluations: ["artificial_analysis_intelligence_index": 55],
            pricing: ["price_1m_input_tokens": 3.0, "price_1m_output_tokens": 15.0],
            performance_v3: ["mean_output_tokens_per_second": 62]
        )
        let noise = AAModel(
            id: "old2", name: "Tiny", slug: "tiny", release_date: "2026-12-15",
            model_creator: .init(id: "other", name: "Other"),
            evaluations: ["artificial_analysis_intelligence_index": 32],
            pricing: ["price_1m_input_tokens": 2.8, "price_1m_output_tokens": 14.0],
            performance_v3: ["mean_output_tokens_per_second": 60]
        )

        let prev = AACatalog(models: [base], fetchedAt: t0, indexVersion: 5.0)
        let cur = AACatalog(models: [baseNew, upgrade, valueAlt, famVar, noise], fetchedAt: now, indexVersion: 5.1)
        var history = AACatalogHistory()
        #expect(history.record(prev) == true)
        #expect(history.record(prev) == false) // duplicate skipped
        #expect(history.record(cur) == true)
        #expect(history.previous(before: cur)?.indexVersion == 5.0)

        var prefs = ModelIntelligencePreferences()
        prefs.roster = ["base"]
        prefs.baselineModelID = "base"

        let diff = CatalogDiffEngine.analyze(current: cur, previous: prev, preferences: prefs, now: now)
        #expect(diff.methodologyChanged == MethodologyShift(fromVersion: 5.0, toVersion: 5.1))
        #expect(diff.priceChanges.contains { $0.model.id == "base" && $0.isDrop && $0.isInUserScope })
        #expect(diff.metricMovements.contains { $0.model.id == "base" && $0.isMethodologyShift })
        #expect(diff.frontierUpgrades.map(\.id) == ["up"])
        #expect(diff.valueAlternatives.map(\.id) == ["val"])
        #expect(diff.familyVariants.map(\.id) == ["base-med"])
        #expect(diff.belowFrontier.map(\.id) == ["old2"])
    }

    @Test func councilUnobservedAndStandingConversion() throws {
        let report = try JSONDecoder().decode(CouncilBenchmarkReport.self, from: Data("""
        {"generated_at":"2026-12-27","total_comparisons":0,"leaderboards":{"__global__":{"entries":[{"contestant_id":"seat|model|cli","personal_index":50,"index_ci_low":0,"index_ci_high":100,"n_raw":0,"n_eff":0,"gate":"exploratory"}]}}}
        """.utf8))
        #expect(report.global.first?.observedIndex == nil)
        #expect(report.global.first?.gateTier == .unobserved)

        let standing = try JSONDecoder().decode(CouncilStandingResponse.self, from: Data("""
        {"mode":"equal","votes":12,"sure":0.82,"rows":[{"id":"claude|claude-opus-5-5|cli","seat":"claude","name":"Claude Opus","compared":12,"preferred":9,"tied":1,"rejected":2,"index":68.4,"low":59.0,"high":77.2,"sample":10.5,"gate":"emerging"}]}
        """.utf8))
        let converted = standing.toBenchmarkReport()
        #expect(converted.total_comparisons == 12)
        #expect(converted.global.first?.observedIndex == 68.4)
        #expect(converted.global.first?.gateTier == .emerging)
        #expect(converted.global.first?.wins == 9)
    }

    @Test func roomiesBridgeRecommendsReadyAlternativeWhenPreferredIsLow() throws {
        let now = Date()
        let fresh = now.addingTimeInterval(-60)
        let source = SourceDevice(id: "mac", name: "Mac")
        let claude = ProviderReading(
            quota: ProviderQuota(
                id: .claude, name: "Claude", kind: .cli, status: .ok, plan: "Max",
                headlineWindowID: "5h",
                windows: [QuotaWindow(id: "5h", label: "5-hour", shortLabel: "5h", period: .fiveHour, usedPercent: 92, resetsAt: now.addingTimeInterval(3600))],
                balances: [SyncedUsageSummary(weekTokens: 1_000_000, weekCalls: 10, weekUSD: 42.5, todayTokens: 100_000, todayCalls: 2, todayUSD: 5.0).toBalance()],
                measuredAt: fresh
            ),
            source: source, generatedAt: fresh, origin: .collector
        )
        let gemini = ProviderReading(
            quota: ProviderQuota(
                id: .gemini, name: "Antigravity", kind: .cli, status: .ok, plan: "AI Pro",
                headlineWindowID: "5h",
                windows: [QuotaWindow(id: "5h", label: "Gemini Models", shortLabel: "5h", period: .fiveHour, usedPercent: 18, resetsAt: now.addingTimeInterval(7200))],
                measuredAt: fresh
            ),
            source: source, generatedAt: fresh, origin: .collector
        )

        let mClaude = AAModel(id: "c", name: "Claude Opus 5.5 (High)", slug: "c-high", model_creator: .init(id: "anthropic", name: "Anthropic"),
                              evaluations: ["artificial_analysis_intelligence_index": 66])
        let mGemini = AAModel(id: "g", name: "Gemini Pro (High)", slug: "g-high", model_creator: .init(id: "google", name: "Google"),
                              evaluations: ["artificial_analysis_intelligence_index": 63])
        let cat = AACatalog(models: [mClaude, mGemini], fetchedAt: now, indexVersion: 5.1)
        var prefs = ModelIntelligencePreferences()
        prefs.roster = ["c", "g"]
        prefs.baselineModelID = "c"

        let bridge = RoomiesModelBridge(readings: [claude, gemini], now: now)
        let cCtx = bridge.context(for: mClaude, preferences: prefs)
        #expect(cCtx.poolState == .verifiedLow)
        #expect(cCtx.isIncludedInActivePlan == true)
        #expect(cCtx.planMonthlyUSD == 100)
        #expect(cCtx.weekActualUsageUSD == 42.5)

        let rec = bridge.bestAvailableNow(in: cat, preferences: prefs)
        #expect(rec?.model.id == "g")
        #expect(rec?.preferredModelIsConstrained == true)
        #expect(rec?.constrainedReason?.contains("Claude") == true)
    }

    @Test func autoProviderSelectionAndHierarchicalFamilyAndReasoningToggles() throws {
        let now = Date()
        let src = SourceDevice(id: "mac", name: "Mac")
        func reading(_ id: ProviderID, _ name: String) -> ProviderReading {
            ProviderReading(quota: ProviderQuota(id: id, name: name, kind: .cli, status: .ok, measuredAt: now), source: src, generatedAt: now, origin: .collector)
        }
        let active = [reading(.claude, "Claude"), reading(.codex, "Codex"), reading(.gemini, "Gemini")]

        let ant = AAModel.Creator(id: "anthropic", name: "Anthropic")
        let oai = AAModel.Creator(id: "openai", name: "OpenAI")
        let goo = AAModel.Creator(id: "google", name: "Google")
        let dsk = AAModel.Creator(id: "deepseek", name: "DeepSeek")

        let models: [AAModel] = [
            .init(id: "opus-med", name: "Claude Opus 5.5 (Medium)", slug: "opus-med", release_date: "2026-12-01", model_creator: ant, evaluations: ["artificial_analysis_intelligence_index": 63.6]),
            .init(id: "opus-high", name: "Claude Opus 5.5 (High)", slug: "opus-high", release_date: "2026-12-01", model_creator: ant, evaluations: ["artificial_analysis_intelligence_index": 65.4]),
            .init(id: "fable", name: "Claude Fable 5.5", slug: "fable", release_date: "2026-12-10", model_creator: ant, evaluations: ["artificial_analysis_intelligence_index": 61.4]),
            .init(id: "sol-med", name: "GPT-6.2 Sol (Medium)", slug: "sol-med", release_date: "2026-12-05", model_creator: oai, evaluations: ["artificial_analysis_intelligence_index": 62.6]),
            .init(id: "sol-xhigh", name: "GPT-6.2 Sol (XHigh)", slug: "sol-xhigh", release_date: "2026-12-05", model_creator: oai, evaluations: ["artificial_analysis_intelligence_index": 66.4]),
            .init(id: "gem-pro", name: "Gemini 4 Pro (High)", slug: "gem-pro", release_date: "2026-12-04", model_creator: goo, evaluations: ["artificial_analysis_intelligence_index": 63.5]),
            .init(id: "gem-ultra", name: "Gemini 4 Ultra (High)", slug: "gem-ultra", release_date: "2026-12-08", model_creator: goo, evaluations: ["artificial_analysis_intelligence_index": 65.1]),
            .init(id: "ds-v4", name: "DeepSeek V4 (Thinking)", slug: "ds-v4", release_date: "2026-12-12", model_creator: dsk, evaluations: ["artificial_analysis_intelligence_index": 63.8]),
        ]
        let catalog = AACatalog(models: models, fetchedAt: now, indexVersion: 5.1)

        // 1. Auto-selection picks one preferred variant per family for Claude, ChatGPT, Gemini
        //    (excluding DeepSeek, Fable, Ultra, and the disabled XHigh tier)
        let auto = RosterHierarchyBuilder.autoSelectedRoster(catalog: catalog, activeReadings: active)
        #expect(auto.roster == ["opus-high", "sol-med", "gem-pro"])
        #expect(auto.baselineID == "opus-high")

        var prefs = ModelIntelligencePreferences()
        prefs.roster = auto.roster
        prefs.baselineModelID = auto.baselineID
        prefs.rosterInitializedFromProviders = true

        // 2. Toggle XHigh ON adds GPT-6.2 Sol (XHigh) across active families; OFF removes it cleanly
        RosterHierarchyBuilder.toggleReasoningTier(.xhigh, in: catalog, activeReadings: active, preferences: &prefs)
        #expect(prefs.roster.contains("sol-xhigh"))
        #expect(!prefs.disabledReasoningTiers.contains(.xhigh))

        RosterHierarchyBuilder.toggleReasoningTier(.xhigh, in: catalog, activeReadings: active, preferences: &prefs)
        #expect(!prefs.roster.contains("sol-xhigh"))
        #expect(prefs.disabledReasoningTiers.contains(.xhigh))

        // 3. Toggle Fable family ON and OFF
        let tree = RosterHierarchyBuilder.buildTree(catalog: catalog, activeReadings: active, preferences: prefs)
        let claude = try #require(tree.first(where: { $0.id == "anthropic" }))
        #expect(claude.displayName == "Claude")
        let fable = try #require(claude.families.first(where: { $0.title.contains("Fable") }))
        RosterHierarchyBuilder.toggleFamily(fable, preferences: &prefs)
        #expect(prefs.roster.contains("fable"))
        RosterHierarchyBuilder.toggleFamily(fable, preferences: &prefs)
        #expect(!prefs.roster.contains("fable"))

        // 4. Toggle Gemini provider OFF and back ON restores prior selection
        let gemini = try #require(tree.first(where: { $0.id == "google" }))
        #expect(gemini.displayName == "Gemini")
        RosterHierarchyBuilder.toggleProvider(gemini, preferences: &prefs)
        #expect(!prefs.roster.contains("gem-pro"))
        RosterHierarchyBuilder.toggleProvider(gemini, preferences: &prefs)
        #expect(prefs.roster.contains("gem-pro"))

        // 5. Codable round-trip preserves new hierarchy fields
        let decoded = try JSONDecoder().decode(ModelIntelligencePreferences.self, from: JSONEncoder().encode(prefs))
        #expect(decoded.rosterInitializedFromProviders == true)
        #expect(decoded.disabledReasoningTiers == prefs.disabledReasoningTiers)
        #expect(decoded.rememberedProviderModels == prefs.rememberedProviderModels)
        #expect(decoded.preferredReasoningTierByFamily == prefs.preferredReasoningTierByFamily)
    }
}
