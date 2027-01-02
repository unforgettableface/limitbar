# Roomies Model Intelligence — Source, Dependency & License Receipts

Verified on: `2027-01-02` (zero paid inference or paid API calls; published datasets and public metadata endpoints only).

## 1. Dependencies

- **Zero new third-party Swift packages added.**
- Uses only Apple system frameworks already linked by `LimitBarKit` (`Foundation`, `CryptoKit`, `Compression` for zero-dependency RFC 1951 Deflate ZIP extraction of Epoch AI's published archive).

## 2. Benchmark & Metadata Sources

| Source | Role | Verified License / Terms | Endpoint / Artifact | Public Mode Status | Attribution & Governance |
| --- | --- | --- | --- | --- | --- |
| **LiveBench 2.0** | Primary agentic & capability benchmarks (0–100 pts per suite) | **CC BY 4.0** for published leaderboard scores & release files (`https://github.com/LiveBench/LiveBench#license`); code/harness Apache-2.0 | `https://livebench.ai/data/<release>/table.csv`, `categories.json`, `cost.csv`, `notes.json` (releases `20261014`–`20261216`) | **Enabled (Default)** | Credit LiveBench and link to `https://livebench.ai`. Blank cells stay `nil` (never `0`); overall weighted mean omitted if any suite is missing. |
| **Arena Official Dataset** | Primary pairwise human preference ratings (Bradley-Terry rating + 95% CI + votes) | **CC BY 4.0** (`cardData.license = cc-by-4.0` on Hugging Face) | `https://datasets-server.huggingface.co/rows?dataset=lmarena-ai/leaderboard-dataset&config=<subset>&split=latest` (`text_style_control`, `webdev`, etc.) | **Enabled (Default)** | Credit Arena (`https://arena.ai/leaderboard`) & `https://huggingface.co/datasets/lmarena-ai/leaderboard-dataset`. Strictly uses unit `bradleyTerryRating` — never averaged with 0–100 scales. |
| **Epoch AI** | Science, coding & frontier math benchmarks (% accuracy + `stderr` + Inspect logs) | **CC BY 4.0** for Epoch AI's own internal runs (`https://epoch.ai/benchmarks/use-this-data`); external runs retain upstream licenses | `https://epoch.ai/data/benchmark_data.zip` (internal CSVs: `gpqa_diamond.csv`, `swe_bench_verified.csv`, `frontiermath_tiers_1_3_v2.csv`, `otis_mock_aime_2024_2025.csv`, `simpleqa_verified.csv`) | **Enabled (Epoch internal rows only)** | Row-level `RowProvenance` tags every internal row `.firstParty(..., licenseID: "CC-BY-4.0")` and every `*_external.csv` row `.thirdPartyExternal(..., verifiedForPublicDisplay: false)`. `BenchmarkGovernancePolicy.publicDefault` strictly excludes unverified third-party rows. Required citation: `Epoch AI, 'Capabilities & benchmarking'. Published online at epoch.ai. Retrieved from 'https://epoch.ai/benchmarks/use-this-data'`. |
| **OpenRouter Models API** | Live model metadata (context length, modalities, open-weight flag, pass-through list prices) | **OpenRouter Terms of Service** (`https://openrouter.ai/terms`) — prohibits scraping the website; provides documented public `GET /api/v1/models` endpoint (`https://openrouter.ai/docs/api_reference/models`) | `https://openrouter.ai/api/v1/models` (public unauthenticated GET, ETag incremental refresh) | **Enabled (Metadata only)** | Metadata & list pricing only (zero benchmark scores). Not redistributed as a static dataset bundle; strictly separated from Roomies observed provider usage & flat-rate subscriptions; independently toggleable/removable in Model Settings. |
| **Artificial Analysis** | Isolated connector preserved for potential future authorized use | **Restricted — written permission required** for public/customer-facing reuse | `Sources/LimitBarKit/Benchmarks/ArtificialAnalysisConnector.swift` | **DISABLED & SCRUBBED in public mode** | `BenchmarkGovernancePolicy.publicDefault` enforces `allowPrivateArtificialAnalysis == false` and `MultiSourceBenchmarkSnapshot.isPublicSafe` verifies zero AA observations or derived indexes exist in any public/customer-facing snapshot. |

## 3. Fixture Provenance (`PermittedBenchmarkFixtures.swift`)

- **LiveBench 2.0 (`20261106` & `20261216`)**: Verbatim published scores from `https://livebench.ai/data/20261106/table.csv` and `https://livebench.ai/data/20261216/table.csv` (CC BY 4.0).
- **Arena (`2026-12-28` text & `2026-12-29` webdev)**: Verbatim rows from `lmarena-ai/leaderboard-dataset` (CC BY 4.0), preserving `rating`, `rating_lower`, `rating_upper`, `variance`, `vote_count`, and `rank`.
- **Epoch AI internal runs**: Verbatim rows from `gpqa_diamond.csv`, `frontiermath_tiers_1_3_v2.csv`, and `otis_mock_aime_2024_2025.csv` inside `https://epoch.ai/data/benchmark_data.zip` (CC BY 4.0), plus one synthetic external row (`aider_polyglot_external.csv`) strictly for testing row-level provenance filtering.
- **OpenRouter metadata fixture**: Minimal schema-representative JSON payload for unit tests & offline UI previews (not a catalog redistribution).
- **Zero Artificial Analysis data** exists in `PermittedBenchmarkFixtures.swift`.
