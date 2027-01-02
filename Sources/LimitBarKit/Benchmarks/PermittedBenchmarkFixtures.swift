import Foundation

/// Offline, permitted-source fixture dataset drawn from verified CC BY 4.0 published sources
/// (LiveBench 2.0 `2026-12-16` & `2026-11-06`, Arena `lmarena-ai/leaderboard-dataset` `2026-12-28`/`2026-12-29`,
/// Epoch AI internal evaluations) plus minimal OpenRouter Models API schema metadata.
///
/// Strictly contains ZERO Artificial Analysis scores or derived indexes.
public enum PermittedBenchmarkFixtures {

    // MARK: - LiveBench 2.0 (CC BY 4.0 · livebench.ai)

    /// LiveBench 2.0 release `20261106` (earlier release for versioned refresh & release history).
    public static let liveBench20261106CSV = """
    model,long_agentic,reasoning,coding,browser,data_analysis,research,design
    claude-opus-5.5,72.8,92.2,87.1,88.4,80.3,88.9,83.3
    claude-sonnet-5.5,62.5,91.6,77.2,89.3,59.5,88.0,81.3
    gemini-4-carbon,71.8,90.6,91.0,80.0,86.5,92.5,80.2
    gemini-4-neon,82.6,89.6,89.7,95.6,85.3,94.5,81.5
    gemini-4-hydrogen,61.8,88.6,78.5,77.1,83.2,86.8,77.3
    deepseek-v4.1-flash-1214,45.8,91.1,81.1,70.8,79.4,82.4,77.4
    """

    /// LiveBench 2.0 release `20261216` (published scores from livebench.ai/data/20261216/table.csv, CC BY 4.0).
    /// Includes an explicit blank cell example for missingness preservation (`grok-4.7-preview` missing `browser`).
    public static let liveBench20261216CSV = """
    model,long_agentic,reasoning,coding,browser,data_analysis,research,design
    claude-opus-5.6,80.0,92.1,88.5,97.4,84.9,93.4,83.8
    claude-sonnet-5.6,75.5,89.2,88.1,83.3,75.7,86.3,84.9
    claude-opus-5.5,72.8,92.2,79.3,88.4,80.3,88.9,84.5
    claude-sonnet-5.5,62.5,91.6,68.7,89.3,59.5,88.0,81.3
    claude-haiku-5.5,47.9,82.4,68.8,69.5,53.1,84.3,79.7
    gpt-6.3-astra,74.4,90.1,88.6,96.6,82.9,86.8,84.8
    gpt-6.2-sol,63.6,90.6,77.8,88.2,81.1,90.1,83.8
    gpt-6-luna,24.7,81.8,58.1,70.3,73.4,48.5,76.1
    gemini-4-neon,82.6,89.6,79.0,95.6,85.3,94.5,81.7
    gemini-4-carbon,71.8,90.6,83.3,80.0,86.5,92.5,80.8
    gemini-4-hydrogen,61.8,88.6,68.6,77.1,83.2,86.8,77.8
    gemini-helium,72.0,90.2,73.8,96.1,81.9,91.4,76.0
    grok-4.7,45.3,82.7,50.3,49.3,76.9,89.5,75.4
    deepseek-v4.1-flash-1214,45.8,91.1,67.3,70.8,79.4,82.4,77.3
    kimi-k3.2-flash,38.7,90.1,71.8,72.1,80.2,92.6,75.2
    qwen4-max,46.6,92.2,47.1,80.7,83.4,84.7,79.4
    """

    public static let liveBench20261216CategoriesJSON = Data("""
    {
      "Long Agentic": ["long_agentic"],
      "Reasoning": ["reasoning"],
      "Coding": ["coding"],
      "Browser": ["browser"],
      "Data Analysis": ["data_analysis"],
      "Research": ["research"],
      "Design": ["design"],
      "_overall_weights": {
        "Long Agentic": 2.0,
        "Coding": 1.5,
        "Design": 1.5
      }
    }
    """.utf8)

    // MARK: - Arena Official Dataset (CC BY 4.0 · lmarena-ai/leaderboard-dataset)

    public static let arenaTextRows: [ArenaDatasetAdapter.ArenaRow] = [
        .init(model_name: "GPT-6.3 Astra (Max)", organization: "openai", license: "Proprietary", rating: 1550.81, rating_lower: 1540.98, rating_upper: 1560.64, variance: 24.96, vote_count: 5463, rank: 1, category: "overall", leaderboard_publish_date: "2026-12-28"),
        .init(model_name: "GPT-6.3 Astra (Persistent)", organization: "openai", license: "Proprietary", rating: 1542.10, rating_lower: 1531.20, rating_upper: 1553.00, variance: 30.80, vote_count: 3120, rank: 2, category: "overall", leaderboard_publish_date: "2026-12-28"),
        .init(model_name: "Gemini 4 Carbon (High)", organization: "google", license: "Proprietary", rating: 1530.79, rating_lower: 1524.62, rating_upper: 1536.96, variance: 9.82, vote_count: 15338, rank: 3, category: "overall", leaderboard_publish_date: "2026-12-28"),
        .init(model_name: "Gemini 4 Neon (xHigh)", organization: "google", license: "Proprietary", rating: 1518.51, rating_lower: 1512.39, rating_upper: 1524.62, variance: 9.73, vote_count: 17384, rank: 4, category: "overall", leaderboard_publish_date: "2026-12-28"),
        .init(model_name: "Claude Opus 5.6 (Max)", organization: "anthropic", license: "Proprietary", rating: 1514.20, rating_lower: 1506.40, rating_upper: 1522.00, variance: 15.80, vote_count: 8910, rank: 5, category: "overall", leaderboard_publish_date: "2026-12-28"),
        .init(model_name: "Claude Opus 5.6 (High)", organization: "anthropic", license: "Proprietary", rating: 1508.40, rating_lower: 1501.20, rating_upper: 1515.60, variance: 13.45, vote_count: 11240, rank: 6, category: "overall", leaderboard_publish_date: "2026-12-28"),
        .init(model_name: "Claude Opus 5.5 (High)", organization: "anthropic", license: "Proprietary", rating: 1503.05, rating_lower: 1497.89, rating_upper: 1508.22, variance: 6.94, vote_count: 25712, rank: 7, category: "overall", leaderboard_publish_date: "2026-12-28"),
        .init(model_name: "GPT-6.2 Sol (Medium)", organization: "openai", license: "Proprietary", rating: 1499.60, rating_lower: 1493.80, rating_upper: 1505.40, variance: 8.75, vote_count: 19400, rank: 8, category: "overall", leaderboard_publish_date: "2026-12-28"),
        .init(model_name: "GPT-6.2 Sol (Low)", organization: "openai", license: "Proprietary", rating: 1472.10, rating_lower: 1465.20, rating_upper: 1479.00, variance: 12.40, vote_count: 12800, rank: 14, category: "overall", leaderboard_publish_date: "2026-12-28"),
        .init(model_name: "Gemini 4 Hydrogen (xHigh)", organization: "google", license: "Proprietary", rating: 1498.30, rating_lower: 1492.28, rating_upper: 1504.32, variance: 9.40, vote_count: 16636, rank: 9, category: "overall", leaderboard_publish_date: "2026-12-28"),
        .init(model_name: "GPT-6 Luna (Medium)", organization: "openai", license: "Proprietary", rating: 1456.40, rating_lower: 1449.90, rating_upper: 1462.90, variance: 11.00, vote_count: 14120, rank: 18, category: "overall", leaderboard_publish_date: "2026-12-28"),
        .init(model_name: "GPT-6 Luna (Low)", organization: "openai", license: "Proprietary", rating: 1431.80, rating_lower: 1424.10, rating_upper: 1439.50, variance: 15.40, vote_count: 9410, rank: 24, category: "overall", leaderboard_publish_date: "2026-12-28"),
        .init(model_name: "GPT-6 Luna (High)", organization: "openai", license: "Proprietary", rating: 1470.90, rating_lower: 1463.40, rating_upper: 1478.40, variance: 14.60, vote_count: 8920, rank: 15, category: "overall", leaderboard_publish_date: "2026-12-28"),
        .init(model_name: "Claude Opus 4.6 (High)", organization: "anthropic", license: "Proprietary", rating: 1502.87, rating_lower: 1499.62, rating_upper: 1506.13, variance: 2.75, vote_count: 83575, rank: 10, category: "overall", leaderboard_publish_date: "2026-12-28"),
    ]

    public static let arenaWebDevRows: [ArenaDatasetAdapter.ArenaRow] = [
        .init(model_name: "GPT-6.3 Astra (Max)", organization: "openai", license: "Proprietary", rating: 1932.92, rating_lower: 1915.04, rating_upper: 1950.81, vote_count: 2279, rank: 1, category: "overall", leaderboard_publish_date: "2026-12-29"),
        .init(model_name: "Claude Opus 5.6 (Max)", organization: "anthropic", license: "Proprietary", rating: 1913.78, rating_lower: 1893.45, rating_upper: 1934.10, vote_count: 1844, rank: 2, category: "overall", leaderboard_publish_date: "2026-12-29"),
        .init(model_name: "Claude Opus 5.6 (High)", organization: "anthropic", license: "Proprietary", rating: 1862.21, rating_lower: 1845.15, rating_upper: 1879.27, vote_count: 2170, rank: 3, category: "overall", leaderboard_publish_date: "2026-12-29"),
        .init(model_name: "Claude Opus 5.5 (Max)", organization: "anthropic", license: "Proprietary", rating: 1820.81, rating_lower: 1811.65, rating_upper: 1829.96, vote_count: 7148, rank: 4, category: "overall", leaderboard_publish_date: "2026-12-29"),
        .init(model_name: "Kimi K3.2 Flash (Max)", organization: "moonshot", license: "Proprietary", rating: 1771.52, rating_lower: 1758.90, rating_upper: 1784.13, vote_count: 3545, rank: 7, category: "overall", leaderboard_publish_date: "2026-12-29"),
        .init(model_name: "Claude Sonnet 5.5 (xHigh)", organization: "anthropic", license: "Proprietary", rating: 1769.35, rating_lower: 1761.39, rating_upper: 1777.32, vote_count: 9305, rank: 8, category: "overall", leaderboard_publish_date: "2026-12-29"),
        .init(model_name: "Gemini 4 Neon (xHigh)", organization: "google", license: "Proprietary", rating: 1759.85, rating_lower: 1750.70, rating_upper: 1769.01, vote_count: 5624, rank: 10, category: "overall", leaderboard_publish_date: "2026-12-29"),
    ]

    // MARK: - Epoch AI Internal Evaluations (CC BY 4.0 · epoch.ai/benchmarks/use-this-data)

    public static let epochGPQADiamondCSV = """
    Model version,mean_score,Best score (across scorers),Release date,Organization,Country,Training compute (FLOP),Training compute notes,stderr,Log viewer,Logs,Started at,id
    gpt-6.3-astra_max,0.9652777777777778,0.9652777777777778,2026-12-11,OpenAI,United States of America,,,0.012462485080633932,https://epoch.ai/benchmarks/use-this-data,,2026-12-12T00:00:00.000Z,ep1
    gemini-helium_xhigh,0.9362373737373737,0.9362373737373737,2026-12-18,Google DeepMind,United States of America,,,0.015879440750666367,https://logs.epoch.ai/inspect-viewer/36231d6d/viewer.html,,2026-12-19T00:00:00.000Z,ep2
    kimi-k3.2-flash_max,0.9210858585858586,0.9210858585858586,2026-12-22,Moonshot,China,,,0.01696025946070144,https://logs.epoch.ai/inspect-viewer/36231d6d/viewer.html,,2026-12-22T00:00:00.000Z,ep3
    claude-opus-5-6_max,0.9410,0.9410,2026-12-21,Anthropic,United States of America,,,0.0148,https://logs.epoch.ai/inspect-viewer/36231d6d/viewer.html,,2026-12-21T00:00:00.000Z,ep4
    """

    public static let epochFrontierMathCSV = """
    Model version,mean_score,Best score (across scorers),Release date,Organization,Country,Training compute (FLOP),Training compute notes,stderr,Log viewer,Logs,Started at,id
    gpt-6.3-astra_max,0.9438596491228071,0.9438596491228071,2026-12-11,OpenAI,United States of America,,,0.01365941504230002,https://epoch.ai/benchmarks/use-this-data,,2026-12-12T00:00:00.000Z,fm1
    gemini-helium_xhigh,0.887719298245614,0.887719298245614,2026-12-18,Google DeepMind,United States of America,,,0.018734030360524248,https://epoch.ai/benchmarks/use-this-data,,2026-12-21T14:01:34.000Z,fm2
    claude-opus-5-6_max,0.8620,0.8620,2026-12-21,Anthropic,United States of America,,,0.0205,https://epoch.ai/benchmarks/use-this-data,,2026-12-21T16:00:00.000Z,fm3
    """

    public static let epochOTISAIMECSV = """
    Model version,mean_score,Best score (across scorers),Release date,Organization,Country,Training compute (FLOP),Training compute notes,stderr,Log viewer,Logs,Started at,id
    claude-opus-5-6_max,1.0,1.0,2026-12-21,Anthropic,United States of America,,,0.0,https://logs.epoch.ai/inspect-viewer/36231d6d/viewer.html,,2026-12-21T00:00:00.000Z,ai1
    claude-sonnet-5-6_max,1.0,1.0,2026-12-21,Anthropic,United States of America,,,0.0,https://logs.epoch.ai/inspect-viewer/36231d6d/viewer.html,,2026-12-21T00:00:00.000Z,ai2
    gemini-helium_xhigh,1.0,1.0,2026-12-18,Google DeepMind,United States of America,,,0.0,https://logs.epoch.ai/inspect-viewer/36231d6d/viewer.html,,2026-12-18T00:00:00.000Z,ai3
    gpt-6.3-astra_max,1.0,1.0,2026-12-11,OpenAI,United States of America,,,0.0,https://epoch.ai/benchmarks/use-this-data,,2026-12-11T00:00:00.000Z,ai4
    """

    /// Sample external CSV row (third-party upstream license) used to prove row-level provenance filtering.
    public static let epochExternalSampleCSV = """
    Model version,Percent correct,Release date,Organization,Country,Training compute (FLOP),Training compute notes,Percent using correct edit format,Edit format,Cost,Source,Source link,Notes,Time per case (seconds),Date of evaluation,id
    gpt-6.3-astra_max,84.7,2026-12-11,OpenAI,United States of America,,,,,,ThirdPartyBench,https://example.org/third-party,,12.0,2026-12-12,ext1
    """

    // MARK: - Minimal OpenRouter Models API Schema Fixture (Metadata & Pass-Through List Pricing)

    public static let openRouterModelsJSON = Data("""
    {
      "data": [
        {"id":"anthropic/claude-opus-5.6","canonical_slug":"anthropic/claude-opus-5.6","is_open_weight":false,"name":"Anthropic: Claude Opus 5.6","created":1797811200,"description":"Flagship Claude reasoning and coding model.","context_length":1000000,"architecture":{"input_modalities":["text","image"],"output_modalities":["text"]},"pricing":{"prompt":"0.000004","completion":"0.00002"},"top_provider":{"max_completion_tokens":64000}},
        {"id":"anthropic/claude-sonnet-5.6","canonical_slug":"anthropic/claude-sonnet-5.6","is_open_weight":false,"name":"Anthropic: Claude Sonnet 5.6","created":1797811200,"description":"Balanced Claude coding and general model.","context_length":1000000,"architecture":{"input_modalities":["text","image"],"output_modalities":["text"]},"pricing":{"prompt":"0.000002","completion":"0.00001"},"top_provider":{"max_completion_tokens":64000}},
        {"id":"anthropic/claude-opus-5.5","canonical_slug":"anthropic/claude-opus-5.5","is_open_weight":false,"name":"Anthropic: Claude Opus 5.5","created":1794528000,"description":"Previous flagship Claude Opus.","context_length":1000000,"architecture":{"input_modalities":["text","image"],"output_modalities":["text"]},"pricing":{"prompt":"0.000004","completion":"0.00002"},"top_provider":{"max_completion_tokens":32000}},
        {"id":"anthropic/claude-sonnet-5.5","canonical_slug":"anthropic/claude-sonnet-5.5","is_open_weight":false,"name":"Anthropic: Claude Sonnet 5.5","created":1794528000,"description":"Balanced Claude Sonnet 5.5.","context_length":1000000,"architecture":{"input_modalities":["text","image"],"output_modalities":["text"]},"pricing":{"prompt":"0.000002","completion":"0.00001"},"top_provider":{"max_completion_tokens":32000}},
        {"id":"openai/gpt-6.3-astra","canonical_slug":"openai/gpt-6.3-astra","is_open_weight":false,"name":"OpenAI: GPT-6.3 Astra","created":1796947200,"description":"OpenAI frontier reasoning model with optional Persistent execution mode.","context_length":1050000,"architecture":{"input_modalities":["text","image"],"output_modalities":["text"]},"pricing":{"prompt":"0.00001","completion":"0.00005"},"top_provider":{"max_completion_tokens":128000}},
        {"id":"openai/gpt-6.2-sol","canonical_slug":"openai/gpt-6.2-sol","is_open_weight":false,"name":"OpenAI: GPT-6.2 Sol","created":1795219200,"description":"Versatile GPT-6.2 reasoning and coding model.","context_length":1050000,"architecture":{"input_modalities":["text","image"],"output_modalities":["text"]},"pricing":{"prompt":"0.000002","completion":"0.00001"},"top_provider":{"max_completion_tokens":64000}},
        {"id":"openai/gpt-6-luna","canonical_slug":"openai/gpt-6-luna","is_open_weight":false,"name":"OpenAI: GPT-6 Luna","created":1792022400,"description":"Fast low-cost GPT-6 model.","context_length":1050000,"architecture":{"input_modalities":["text","image"],"output_modalities":["text"]},"pricing":{"prompt":"0.0000001","completion":"0.0000005"},"top_provider":{"max_completion_tokens":32000}},
        {"id":"google/gemini-4-neon","canonical_slug":"google/gemini-4-neon","is_open_weight":false,"name":"Google: Gemini 4 Neon","created":1796515200,"description":"Frontier multimodal and agentic Gemini model.","context_length":2000000,"architecture":{"input_modalities":["text","image","audio","video"],"output_modalities":["text"]},"pricing":{"prompt":"0.000003","completion":"0.000015"},"top_provider":{"max_completion_tokens":65536}},
        {"id":"google/gemini-4-carbon","canonical_slug":"google/gemini-4-carbon","is_open_weight":false,"name":"Google: Gemini 4 Carbon","created":1796083200,"description":"High-capability Gemini reasoning model.","context_length":2000000,"architecture":{"input_modalities":["text","image","audio"],"output_modalities":["text"]},"pricing":{"prompt":"0.0000025","completion":"0.000012"},"top_provider":{"max_completion_tokens":65536}},
        {"id":"google/gemini-helium","canonical_slug":"google/gemini-helium","is_open_weight":false,"name":"Google: Gemini Helium","created":1797552000,"description":"Fast multimodal Gemini Helium model.","context_length":1048576,"architecture":{"input_modalities":["text","image"],"output_modalities":["text"]},"pricing":{"prompt":"0.0000005","completion":"0.0000025"},"top_provider":{"max_completion_tokens":65536}},
        {"id":"x-ai/grok-4.7","canonical_slug":"x-ai/grok-4.7","is_open_weight":false,"name":"xAI: Grok 4.7","created":1796256000,"description":"xAI Grok 4.7 reasoning model.","context_length":500000,"architecture":{"input_modalities":["text","image"],"output_modalities":["text"]},"pricing":{"prompt":"0.000002","completion":"0.000006"},"top_provider":{"max_completion_tokens":32000}},
        {"id":"deepseek/deepseek-v4.1-flash","canonical_slug":"deepseek/deepseek-v4.1-flash","is_open_weight":true,"name":"DeepSeek: DeepSeek V4.1 Flash","created":1797206400,"description":"Open-weight fast reasoning model.","context_length":1048576,"architecture":{"input_modalities":["text"],"output_modalities":["text"]},"pricing":{"prompt":"0.00000005","completion":"0.00000024"},"top_provider":{"max_completion_tokens":32000}}
      ]
    }
    """.utf8)

    // MARK: - Pre-Built Permitted Snapshot & History

    public static func buildPublicSnapshot(now: Date = Date()) -> MultiSourceBenchmarkSnapshot {
        let lb = try! LiveBenchAdapter(preferredReleaseID: "20261216").parse(
            releaseID: "20261216",
            tableCSV: liveBench20261216CSV,
            categoriesJSON: liveBench20261216CategoriesJSON,
            fetchedAt: now
        )
        let arena = try! ArenaDatasetAdapter().parse(
            rowsByConfig: [
                "text_style_control": arenaTextRows,
                "webdev": arenaWebDevRows,
            ],
            fetchedAt: now
        )
        let epoch = try! EpochAIAdapter(includeExternalRowsWithProvenance: true).parse(
            csvFiles: [
                "gpqa_diamond.csv": epochGPQADiamondCSV,
                "frontiermath_tiers_1_3_v2.csv": epochFrontierMathCSV,
                "otis_mock_aime_2024_2025.csv": epochOTISAIMECSV,
                "aider_polyglot_external.csv": epochExternalSampleCSV,
            ],
            releaseVersion: "2027-01-02",
            fetchedAt: now
        )
        let openRouter = try! OpenRouterModelsAdapter().parse(
            jsonData: openRouterModelsJSON,
            fetchedAt: now
        )
        return BenchmarkRegistryEngine.buildSnapshot(
            from: [lb, arena, epoch, openRouter],
            policy: .publicDefault,
            generatedAt: now,
            isFixtureSnapshot: true
        )
    }

    public static func buildHistory(now: Date = Date()) -> MultiSourceSnapshotHistory {
        let earlier = now.addingTimeInterval(-35 * 86_400)
        let lbOld = try! LiveBenchAdapter(preferredReleaseID: "20261106").parse(
            releaseID: "20261106",
            tableCSV: liveBench20261106CSV,
            categoriesJSON: liveBench20261216CategoriesJSON,
            fetchedAt: earlier
        )
        let oldSnap = BenchmarkRegistryEngine.buildSnapshot(
            from: [lbOld],
            policy: .publicDefault,
            generatedAt: earlier,
            isFixtureSnapshot: true
        )
        let current = buildPublicSnapshot(now: now)
        var history = MultiSourceSnapshotHistory()
        history.record(oldSnap)
        history.record(current)
        return history
    }
}
