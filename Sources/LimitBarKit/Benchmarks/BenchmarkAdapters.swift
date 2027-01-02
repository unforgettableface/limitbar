import CryptoKit
import Foundation

// MARK: - Independent Adapter Contract

public struct BenchmarkModelEntry: Equatable, Sendable {
    public let identity: ModelVariantIdentity
    public let observations: [BenchmarkObservation]
    public let metadata: ModelMetadataRecord?
    public let isFamilyLevelMetadata: Bool
    public let legacyAAModelID: String?

    public init(
        identity: ModelVariantIdentity,
        observations: [BenchmarkObservation] = [],
        metadata: ModelMetadataRecord? = nil,
        isFamilyLevelMetadata: Bool = false,
        legacyAAModelID: String? = nil
    ) {
        self.identity = identity
        self.observations = observations
        self.metadata = metadata
        self.isFamilyLevelMetadata = isFamilyLevelMetadata
        self.legacyAAModelID = legacyAAModelID
    }
}

public struct BenchmarkSourceIngestResult: Equatable, Sendable {
    public let sourceID: BenchmarkSourceID
    public let release: BenchmarkReleaseMetadata
    public let metrics: [BenchmarkMetricDefinition]
    public let entries: [BenchmarkModelEntry]

    public init(
        sourceID: BenchmarkSourceID,
        release: BenchmarkReleaseMetadata,
        metrics: [BenchmarkMetricDefinition],
        entries: [BenchmarkModelEntry]
    ) {
        self.sourceID = sourceID
        self.release = release
        self.metrics = metrics
        self.entries = entries
    }
}

public enum BenchmarkSourceFetchOutcome: Equatable, Sendable {
    case notModified(sourceID: BenchmarkSourceID, checkedAt: Date)
    case updated(BenchmarkSourceIngestResult)
}

public enum BenchmarkAdapterError: LocalizedError, Equatable, Sendable {
    case invalidPayload(String)
    case httpStatus(source: BenchmarkSourceID, status: Int)
    case unauthorizedRestrictedSource(BenchmarkSourceID)
    case emptyDataset(BenchmarkSourceID)

    public var errorDescription: String? {
        switch self {
        case .invalidPayload(let msg): "Invalid benchmark payload: \(msg)"
        case .httpStatus(let src, let code): "\(src.rawValue) returned HTTP \(code). Cached snapshot retained."
        case .unauthorizedRestrictedSource(let src): "\(src.rawValue) is disabled in public mode until written reuse permission is granted."
        case .emptyDataset(let src): "\(src.rawValue) returned no usable rows. Cached snapshot retained."
        }
    }
}

public protocol BenchmarkSourceAdapter: Sendable {
    var sourceID: BenchmarkSourceID { get }
    var displayName: String { get }
    var license: BenchmarkLicenseReceipt { get }
    var isMetadataOnly: Bool { get }
    var isEnabledInPublicMode: Bool { get }

    func fetchLatest(
        session: URLSession,
        previousRelease: BenchmarkReleaseMetadata?
    ) async throws -> BenchmarkSourceFetchOutcome
}

// MARK: - Shared Helpers

enum BenchmarkAdapterSupport {
    static func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    static func parseISODate(_ raw: String?) -> Date? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.timeZone = TimeZone(secondsFromGMT: 0)
        df.dateFormat = "yyyy-MM-dd"
        if let d = df.date(from: trimmed) { return d }
        df.dateFormat = "yyyyMMdd"
        if let d = df.date(from: trimmed) { return d }
        return ISO8601DateFormatter().date(from: trimmed)
    }

    static func parseOptionalFiniteDouble(_ raw: String?) -> Double? {
        guard let s = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
              !s.isEmpty, s != "-", s != "—", s.lowercased() != "n/a", s.lowercased() != "nan", s.lowercased() != "null"
        else { return nil }
        guard let v = Double(s), v.isFinite else { return nil }
        return v
    }
}

// MARK: - 1. LiveBench 2.0 Adapter (CC BY 4.0)

public struct LiveBenchAdapter: BenchmarkSourceAdapter, Sendable {
    public let sourceID: BenchmarkSourceID = .liveBench
    public let displayName: String = "LiveBench 2.0"
    public let isMetadataOnly: Bool = false
    public let isEnabledInPublicMode: Bool = true
    public let preferredReleaseID: String

    public static let knownV2Releases: [String] = ["20261014", "20261025", "20261106", "20261216"]

    public static let licenseReceipt = BenchmarkLicenseReceipt(
        sourceID: .liveBench,
        sourceName: "LiveBench 2.0",
        licenseID: "CC-BY-4.0",
        licenseURL: URL(string: "https://creativecommons.org/licenses/by/4.0/"),
        attributionText: "LiveBench published leaderboard results (livebench.ai)",
        sourceURL: URL(string: "https://livebench.ai")!,
        policy: .publicAttributed,
        termsSummary: "Published scores on livebench.ai and their release files are licensed under CC BY 4.0; code/harness is Apache-2.0. Credit LiveBench and link to livebench.ai."
    )

    public var license: BenchmarkLicenseReceipt { Self.licenseReceipt }

    public init(preferredReleaseID: String = "20261216") {
        self.preferredReleaseID = preferredReleaseID
    }

    public func fetchLatest(
        session: URLSession,
        previousRelease: BenchmarkReleaseMetadata?
    ) async throws -> BenchmarkSourceFetchOutcome {
        let releaseID = preferredReleaseID
        let base = "https://livebench.ai/data/\(releaseID)"
        guard let tableURL = URL(string: "\(base)/table.csv") else {
            throw BenchmarkAdapterError.invalidPayload("Malformed LiveBench release ID \(releaseID)")
        }
        var req = URLRequest(url: tableURL)
        if let etag = previousRelease?.etag, previousRelease?.releaseVersion == Self.formattedReleaseDate(releaseID) {
            req.setValue(etag, forHTTPHeaderField: "If-None-Match")
        }
        let (tableData, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse else {
            throw BenchmarkAdapterError.invalidPayload("Missing HTTP response from LiveBench")
        }
        if http.statusCode == 304 {
            return .notModified(sourceID: .liveBench, checkedAt: Date())
        }
        guard http.statusCode == 200 else {
            throw BenchmarkAdapterError.httpStatus(source: .liveBench, status: http.statusCode)
        }
        let etag = http.value(forHTTPHeaderField: "ETag")
        let digest = BenchmarkAdapterSupport.sha256Hex(tableData)
        if previousRelease?.releaseVersion == Self.formattedReleaseDate(releaseID),
           previousRelease?.contentDigest == digest {
            return .notModified(sourceID: .liveBench, checkedAt: Date())
        }

        let categoriesData = (try? await session.data(from: URL(string: "\(base)/categories.json")!).0)
        let costData = (try? await session.data(from: URL(string: "\(base)/cost.csv")!).0)
        let notesData = (try? await session.data(from: URL(string: "\(base)/notes.json")!).0)

        let result = try parse(
            releaseID: releaseID,
            tableCSV: String(decoding: tableData, as: UTF8.self),
            categoriesJSON: categoriesData,
            costCSV: costData.map { String(decoding: $0, as: UTF8.self) },
            notesJSON: notesData,
            etag: etag,
            fetchedAt: Date()
        )
        return .updated(result)
    }

    public func parse(
        releaseID: String,
        tableCSV: String,
        categoriesJSON: Data? = nil,
        costCSV: String? = nil,
        notesJSON: Data? = nil,
        etag: String? = nil,
        fetchedAt: Date = Date()
    ) throws -> BenchmarkSourceIngestResult {
        let table = StrictCSVParser.parse(tableCSV)
        guard !table.headers.isEmpty, table.headers.first?.lowercased() == "model", !table.rows.isEmpty else {
            throw BenchmarkAdapterError.emptyDataset(.liveBench)
        }

        let suiteColumns = Array(table.headers.dropFirst())
        let formattedRelease = Self.formattedReleaseDate(releaseID)
        let publishedDate = BenchmarkAdapterSupport.parseISODate(formattedRelease)
        let methodologyURL = URL(string: "https://livebench.ai")!
        let notesText: String = {
            if let notesJSON, let arr = try? JSONDecoder().decode([String].self, from: notesJSON), !arr.isEmpty {
                return arr.first ?? ""
            }
            return "LiveBench 2.0 evaluates models as autonomous agents in Linux sandboxes across contamination-free tasks (0–100 points per suite). Blank cells remain unavailable."
        }()

        // Parse optional published suite weights from LiveBench's categories.json
        var suiteWeights: [String: Double] = [:]
        if let categoriesJSON,
           let raw = try? JSONSerialization.jsonObject(with: categoriesJSON) as? [String: Any],
           let weightsObj = raw["_overall_weights"] as? [String: Double] {
            for (catName, colsAny) in raw where catName != "_overall_weights" {
                if let cols = colsAny as? [String], let w = weightsObj[catName] {
                    for col in cols { suiteWeights[col] = w }
                }
            }
        }

        var metrics: [BenchmarkMetricDefinition] = []
        let suiteMeta: [(col: String, title: String, short: String, cat: BenchmarkMetricCategory, order: Int)] = [
            ("long_agentic", "Long Agentic", "Agentic", .agentic, 10),
            ("coding", "Coding", "Coding", .coding, 11),
            ("reasoning", "Reasoning", "Reason", .reasoning, 12),
            ("browser", "Browser Use", "Browser", .agentic, 13),
            ("data_analysis", "Data Analysis", "Data", .reasoning, 14),
            ("research", "Research", "Research", .capability, 15),
            ("design", "Design", "Design", .capability, 16),
        ]

        // LiveBench's own published overall weighted average (only computed when ALL published suites are present)
        if !suiteColumns.isEmpty {
            metrics.append(BenchmarkMetricDefinition(
                id: "livebench:overall",
                sourceID: .liveBench,
                name: "LiveBench 2.0 Overall",
                shortName: "LB 2.0",
                category: .capability,
                unit: .points0To100,
                methodologySummary: "LiveBench 2.0 published weighted mean across all \(suiteColumns.count) suites (only populated when every suite is measured; never averages partial suites).",
                methodologyURL: methodologyURL,
                displayOrder: 1
            ))
        }

        for (idx, col) in suiteColumns.enumerated() {
            let meta = suiteMeta.first { $0.col == col }
            let title = meta?.title ?? col.replacingOccurrences(of: "_", with: " ").capitalized
            let short = meta?.short ?? String(title.prefix(8))
            let cat = meta?.cat ?? .capability
            let order = meta?.order ?? (20 + idx)
            metrics.append(BenchmarkMetricDefinition(
                id: "livebench:\(col)",
                sourceID: .liveBench,
                name: "LiveBench · \(title)",
                shortName: short,
                category: cat,
                unit: .points0To100,
                methodologySummary: notesText,
                methodologyURL: methodologyURL,
                displayOrder: order
            ))
        }

        // Optional cost.csv enrichment (strictly kept in its own USD/task or USD/1M unit)
        var costByModel: [String: [String: String]] = [:]
        if let costCSV {
            let parsedCost = StrictCSVParser.parse(costCSV)
            for row in parsedCost.rows {
                if let name = row["model"]?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
                    costByModel[name] = row
                }
            }
            if !costByModel.isEmpty {
                metrics.append(BenchmarkMetricDefinition(
                    id: "livebench:input_price_1m",
                    sourceID: .liveBench,
                    name: "LiveBench Reported Input $/1M",
                    shortName: "In $/1M",
                    category: .listPricing,
                    unit: .usdPerMillionTokens,
                    methodologySummary: "Provider API input token price used by LiveBench for release \(formattedRelease) cost accounting.",
                    methodologyURL: methodologyURL,
                    displayOrder: 90
                ))
                metrics.append(BenchmarkMetricDefinition(
                    id: "livebench:output_price_1m",
                    sourceID: .liveBench,
                    name: "LiveBench Reported Output $/1M",
                    shortName: "Out $/1M",
                    category: .listPricing,
                    unit: .usdPerMillionTokens,
                    methodologySummary: "Provider API output token price used by LiveBench for release \(formattedRelease) cost accounting.",
                    methodologyURL: methodologyURL,
                    displayOrder: 91
                ))
            }
        }

        let provenance = RowProvenance.firstParty(
            source: .liveBench,
            licenseID: "CC-BY-4.0",
            attribution: "LiveBench 2.0",
            recordURL: methodologyURL
        )

        var entries: [BenchmarkModelEntry] = []
        var totalObs = 0
        for row in table.rows {
            guard let rawModel = row["model"]?.trimmingCharacters(in: .whitespacesAndNewlines), !rawModel.isEmpty else {
                continue
            }
            let resolution = ModelVariantAliasResolver.resolve(rawName: rawModel, sourceID: .liveBench)
            var observations: [BenchmarkObservation] = []

            var weightedSum = 0.0
            var totalWeight = 0.0
            var missingSuiteCount = 0

            for col in suiteColumns {
                let val = BenchmarkAdapterSupport.parseOptionalFiniteDouble(row[col])
                if let val {
                    let w = suiteWeights[col] ?? 1.0
                    weightedSum += val * w
                    totalWeight += w
                } else {
                    missingSuiteCount += 1
                }
                observations.append(BenchmarkObservation(
                    metricID: "livebench:\(col)",
                    sourceID: .liveBench,
                    rawModelIdentifier: rawModel,
                    value: val,
                    unit: .points0To100,
                    releaseVersion: formattedRelease,
                    publishedAt: publishedDate,
                    observedAt: fetchedAt,
                    provenance: provenance,
                    sourceLink: methodologyURL
                ))
            }

            // Preserve missingness: only populate LiveBench Overall when EVERY published suite in this release is measured.
            let overallVal: Double? = (missingSuiteCount == 0 && totalWeight > 0) ? (weightedSum / totalWeight) : nil
            observations.append(BenchmarkObservation(
                metricID: "livebench:overall",
                sourceID: .liveBench,
                rawModelIdentifier: rawModel,
                value: overallVal,
                unit: .points0To100,
                releaseVersion: formattedRelease,
                publishedAt: publishedDate,
                observedAt: fetchedAt,
                provenance: provenance,
                sourceLink: methodologyURL,
                notes: missingSuiteCount > 0 ? "Overall omitted because \(missingSuiteCount) suite(s) are unavailable." : nil
            ))

            if let costRow = costByModel[rawModel] {
                if let inp = BenchmarkAdapterSupport.parseOptionalFiniteDouble(costRow["input_price_per_million"]) {
                    observations.append(BenchmarkObservation(
                        metricID: "livebench:input_price_1m",
                        sourceID: .liveBench,
                        rawModelIdentifier: rawModel,
                        value: inp,
                        unit: .usdPerMillionTokens,
                        releaseVersion: formattedRelease,
                        publishedAt: publishedDate,
                        observedAt: fetchedAt,
                        provenance: provenance,
                        sourceLink: methodologyURL
                    ))
                }
                if let out = BenchmarkAdapterSupport.parseOptionalFiniteDouble(costRow["output_price_per_million"]) {
                    observations.append(BenchmarkObservation(
                        metricID: "livebench:output_price_1m",
                        sourceID: .liveBench,
                        rawModelIdentifier: rawModel,
                        value: out,
                        unit: .usdPerMillionTokens,
                        releaseVersion: formattedRelease,
                        publishedAt: publishedDate,
                        observedAt: fetchedAt,
                        provenance: provenance,
                        sourceLink: methodologyURL
                    ))
                }
            }

            totalObs += observations.count
            entries.append(BenchmarkModelEntry(identity: resolution.identity, observations: observations))
        }

        let release = BenchmarkReleaseMetadata(
            sourceID: .liveBench,
            releaseVersion: formattedRelease,
            publishedAt: publishedDate,
            fetchedAt: fetchedAt,
            methodologySummary: notesText,
            methodologyURL: methodologyURL,
            license: Self.licenseReceipt,
            contentDigest: BenchmarkAdapterSupport.sha256Hex(Data(tableCSV.utf8)),
            etag: etag,
            modelCount: entries.count,
            observationCount: totalObs
        )
        return BenchmarkSourceIngestResult(
            sourceID: .liveBench,
            release: release,
            metrics: metrics,
            entries: entries
        )
    }

    public static func formattedReleaseDate(_ releaseID: String) -> String {
        guard releaseID.count == 8, releaseID.allSatisfy(\.isNumber) else { return releaseID }
        let y = releaseID.prefix(4)
        let m = releaseID.dropFirst(4).prefix(2)
        let d = releaseID.suffix(2)
        return "\(y)-\(m)-\(d)"
    }
}

// MARK: - 2. Arena Official Dataset Adapter (lmarena-ai/leaderboard-dataset · CC BY 4.0)

public struct ArenaDatasetAdapter: BenchmarkSourceAdapter, Sendable {
    public let sourceID: BenchmarkSourceID = .arena
    public let displayName: String = "Arena Leaderboard"
    public let isMetadataOnly: Bool = false
    public let isEnabledInPublicMode: Bool = true
    public let configs: [String]

    public static let defaultConfigs = ["text_style_control", "webdev"]

    public static let licenseReceipt = BenchmarkLicenseReceipt(
        sourceID: .arena,
        sourceName: "Arena Leaderboard Dataset",
        licenseID: "CC-BY-4.0",
        licenseURL: URL(string: "https://creativecommons.org/licenses/by/4.0/"),
        attributionText: "Arena Leaderboard Dataset (lmarena-ai/leaderboard-dataset)",
        sourceURL: URL(string: "https://huggingface.co/datasets/lmarena-ai/leaderboard-dataset")!,
        policy: .publicAttributed,
        termsSummary: "Official Arena leaderboard snapshots published on Hugging Face under CC BY 4.0 with Bradley-Terry ratings, confidence bounds, variance, and vote counts."
    )

    public var license: BenchmarkLicenseReceipt { Self.licenseReceipt }

    public init(configs: [String] = ArenaDatasetAdapter.defaultConfigs) {
        self.configs = configs
    }

    public struct DatasetsServerResponse: Decodable, Sendable {
        public struct RowWrapper: Decodable, Sendable {
            public let row: ArenaRow
        }
        public let rows: [RowWrapper]
    }

    public struct ArenaRow: Codable, Equatable, Sendable {
        public let model_name: String
        public let organization: String?
        public let license: String?
        public let rating: Double?
        public let rating_lower: Double?
        public let rating_upper: Double?
        public let variance: Double?
        public let vote_count: Double?
        public let rank: Double?
        public let category: String?
        public let leaderboard_publish_date: String?

        public init(
            model_name: String,
            organization: String? = nil,
            license: String? = nil,
            rating: Double? = nil,
            rating_lower: Double? = nil,
            rating_upper: Double? = nil,
            variance: Double? = nil,
            vote_count: Double? = nil,
            rank: Double? = nil,
            category: String? = "overall",
            leaderboard_publish_date: String? = nil
        ) {
            self.model_name = model_name
            self.organization = organization
            self.license = license
            self.rating = rating
            self.rating_lower = rating_lower
            self.rating_upper = rating_upper
            self.variance = variance
            self.vote_count = vote_count
            self.rank = rank
            self.category = category
            self.leaderboard_publish_date = leaderboard_publish_date
        }
    }

    public func fetchLatest(
        session: URLSession,
        previousRelease: BenchmarkReleaseMetadata?
    ) async throws -> BenchmarkSourceFetchOutcome {
        var rowsByConfig: [String: [ArenaRow]] = [:]
        for config in configs {
            guard let url = URL(string: "https://datasets-server.huggingface.co/rows?dataset=lmarena-ai/leaderboard-dataset&config=\(config)&split=latest&offset=0&length=100") else {
                continue
            }
            let (data, response) = try await session.data(from: url)
            guard let http = response as? HTTPURLResponse else {
                throw BenchmarkAdapterError.invalidPayload("Missing HTTP response from Arena dataset")
            }
            guard http.statusCode == 200 else {
                throw BenchmarkAdapterError.httpStatus(source: .arena, status: http.statusCode)
            }
            let decoded = try JSONDecoder().decode(DatasetsServerResponse.self, from: data)
            rowsByConfig[config] = decoded.rows.map(\.row)
        }
        let result = try parse(rowsByConfig: rowsByConfig, fetchedAt: Date())
        if let prev = previousRelease,
           prev.releaseVersion == result.release.releaseVersion,
           prev.contentDigest == result.release.contentDigest {
            return .notModified(sourceID: .arena, checkedAt: Date())
        }
        return .updated(result)
    }

    public func parse(
        rowsByConfig: [String: [ArenaRow]],
        fetchedAt: Date = Date()
    ) throws -> BenchmarkSourceIngestResult {
        let datasetURL = URL(string: "https://huggingface.co/datasets/lmarena-ai/leaderboard-dataset")!
        let provenance = RowProvenance.firstParty(
            source: .arena,
            licenseID: "CC-BY-4.0",
            attribution: "Arena (lmarena-ai/leaderboard-dataset)",
            recordURL: datasetURL
        )

        var metrics: [BenchmarkMetricDefinition] = []
        var entriesByCanonicalID: [String: BenchmarkModelEntry] = [:]
        var latestDateStr: String? = nil
        var digestSeed = ""
        var totalObs = 0

        let sortedConfigs = rowsByConfig.keys.sorted()
        for (idx, config) in sortedConfigs.enumerated() {
            let rows = rowsByConfig[config] ?? []
            let overallRows = rows.filter { ($0.category ?? "overall").lowercased() == "overall" }
            let effectiveRows = overallRows.isEmpty ? rows : overallRows
            if effectiveRows.isEmpty { continue }

            let metricID = "arena:\(config)"
            let (title, shortTitle, category): (String, String, BenchmarkMetricCategory) = {
                switch config {
                case "text_style_control": ("Arena Text (Style Control)", "Arena Text", .humanPreference)
                case "text": ("Arena Text (Raw)", "Arena Raw", .humanPreference)
                case "webdev": ("Arena Code (WebDev)", "Arena Code", .coding)
                case "vision_style_control": ("Arena Vision (Style Control)", "Arena Vision", .humanPreference)
                case "search_style_control": ("Arena Search", "Arena Search", .humanPreference)
                case "agent": ("Arena Agent", "Arena Agent", .agentic)
                default: ("Arena · \(config.replacingOccurrences(of: "_", with: " ").capitalized)", String(config.prefix(10)), .humanPreference)
                }
            }()

            metrics.append(BenchmarkMetricDefinition(
                id: metricID,
                sourceID: .arena,
                name: title,
                shortName: shortTitle,
                category: category,
                unit: .bradleyTerryRating,
                methodologySummary: "Bradley-Terry pairwise human preference rating with 95% confidence interval from lmarena-ai/leaderboard-dataset (\(config)). Not directly comparable to 0–100 benchmark scores.",
                methodologyURL: datasetURL,
                displayOrder: 30 + idx
            ))

            for row in effectiveRows {
                let rawName = row.model_name.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !rawName.isEmpty else { continue }
                if let d = row.leaderboard_publish_date, !d.isEmpty, (latestDateStr == nil || d > latestDateStr!) {
                    latestDateStr = d
                }
                let res = ModelVariantAliasResolver.resolve(
                    rawName: rawName,
                    organizationHint: row.organization,
                    sourceID: .arena
                )
                let uncertainty = BenchmarkUncertainty(
                    ciLower: row.rating_lower,
                    ciUpper: row.rating_upper,
                    ciLevel: (row.rating_lower != nil && row.rating_upper != nil) ? 0.95 : nil,
                    variance: row.variance,
                    sampleCount: row.vote_count.map { Int($0.rounded()) }
                )
                let obs = BenchmarkObservation(
                    metricID: metricID,
                    sourceID: .arena,
                    rawModelIdentifier: rawName,
                    value: row.rating,
                    unit: .bradleyTerryRating,
                    uncertainty: uncertainty,
                    rank: row.rank.map { Int($0.rounded()) },
                    releaseVersion: row.leaderboard_publish_date ?? "latest",
                    publishedAt: BenchmarkAdapterSupport.parseISODate(row.leaderboard_publish_date),
                    observedAt: fetchedAt,
                    provenance: provenance,
                    sourceLink: datasetURL,
                    notes: row.license.map { "Model license: \($0)" }
                )
                totalObs += 1
                digestSeed += "\(config)|\(rawName)|\(row.rating.map { String(format: "%.3f", $0) } ?? "nil")|\(row.leaderboard_publish_date ?? "")\n"

                if let existing = entriesByCanonicalID[res.identity.canonicalID] {
                    entriesByCanonicalID[res.identity.canonicalID] = BenchmarkModelEntry(
                        identity: existing.identity,
                        observations: existing.observations + [obs],
                        metadata: existing.metadata
                    )
                } else {
                    entriesByCanonicalID[res.identity.canonicalID] = BenchmarkModelEntry(
                        identity: res.identity,
                        observations: [obs]
                    )
                }
            }
        }

        guard !entriesByCanonicalID.isEmpty else {
            throw BenchmarkAdapterError.emptyDataset(.arena)
        }

        let releaseVersion = latestDateStr ?? "latest"
        let release = BenchmarkReleaseMetadata(
            sourceID: .arena,
            releaseVersion: releaseVersion,
            publishedAt: BenchmarkAdapterSupport.parseISODate(latestDateStr),
            fetchedAt: fetchedAt,
            methodologySummary: "Bradley-Terry pairwise preference ratings from Arena's official CC BY 4.0 Hugging Face dataset (lmarena-ai/leaderboard-dataset), preserving 95% confidence bounds and vote counts.",
            methodologyURL: datasetURL,
            license: Self.licenseReceipt,
            contentDigest: BenchmarkAdapterSupport.sha256Hex(Data(digestSeed.utf8)),
            modelCount: entriesByCanonicalID.count,
            observationCount: totalObs
        )

        return BenchmarkSourceIngestResult(
            sourceID: .arena,
            release: release,
            metrics: metrics,
            entries: entriesByCanonicalID.values.sorted { $0.identity.canonicalID < $1.identity.canonicalID }
        )
    }
}

// MARK: - 3. Epoch AI Benchmark Data Adapter (Row-Level Provenance · CC BY 4.0 Internal Runs)

public struct EpochAIAdapter: BenchmarkSourceAdapter, Sendable {
    public let sourceID: BenchmarkSourceID = .epochAI
    public let displayName: String = "Epoch AI"
    public let isMetadataOnly: Bool = false
    public let isEnabledInPublicMode: Bool = true
    /// Epoch internal CC BY 4.0 CSV files prioritized by Roomies.
    public let internalBenchmarkFiles: [String]
    /// When true, parses `*_external.csv` rows as well, tagging them `.thirdPartyExternal(verifiedForPublicDisplay: false)`.
    public let includeExternalRowsWithProvenance: Bool

    public static let defaultInternalFiles: [String] = [
        "gpqa_diamond.csv",
        "swe_bench_verified.csv",
        "frontiermath_tiers_1_3_v2.csv",
        "otis_mock_aime_2024_2025.csv",
        "simpleqa_verified.csv",
    ]

    public static let licenseReceipt = BenchmarkLicenseReceipt(
        sourceID: .epochAI,
        sourceName: "Epoch AI · Capabilities & benchmarking",
        licenseID: "CC-BY-4.0 (Epoch internal runs)",
        licenseURL: URL(string: "https://creativecommons.org/licenses/by/4.0/"),
        attributionText: "Epoch AI, 'Capabilities & benchmarking'. Published online at epoch.ai.",
        sourceURL: URL(string: "https://epoch.ai/benchmarks/use-this-data")!,
        policy: .publicAttributed,
        termsSummary: "Epoch AI's own internal evaluation runs are licensed under CC BY 4.0. External third-party rows retain their upstream licenses and are excluded from public mode unless explicitly verified."
    )

    public var license: BenchmarkLicenseReceipt { Self.licenseReceipt }

    public init(
        internalBenchmarkFiles: [String] = EpochAIAdapter.defaultInternalFiles,
        includeExternalRowsWithProvenance: Bool = false
    ) {
        self.internalBenchmarkFiles = internalBenchmarkFiles
        self.includeExternalRowsWithProvenance = includeExternalRowsWithProvenance
    }

    public func fetchLatest(
        session: URLSession,
        previousRelease: BenchmarkReleaseMetadata?
    ) async throws -> BenchmarkSourceFetchOutcome {
        guard let url = URL(string: "https://epoch.ai/data/benchmark_data.zip") else {
            throw BenchmarkAdapterError.invalidPayload("Invalid Epoch AI URL")
        }
        var req = URLRequest(url: url)
        if let etag = previousRelease?.etag {
            req.setValue(etag, forHTTPHeaderField: "If-None-Match")
        }
        let (data, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse else {
            throw BenchmarkAdapterError.invalidPayload("Missing HTTP response from Epoch AI")
        }
        if http.statusCode == 304 {
            return .notModified(sourceID: .epochAI, checkedAt: Date())
        }
        guard http.statusCode == 200 else {
            throw BenchmarkAdapterError.httpStatus(source: .epochAI, status: http.statusCode)
        }
        let etag = http.value(forHTTPHeaderField: "ETag")
        let digest = BenchmarkAdapterSupport.sha256Hex(data)
        if previousRelease?.contentDigest == digest {
            return .notModified(sourceID: .epochAI, checkedAt: Date())
        }
        let wanted = Set(internalBenchmarkFiles)
        let extracted = try MinimalZipReader.extract(from: data) { name in
            wanted.contains(name) || (includeExternalRowsWithProvenance && name.hasSuffix("_external.csv"))
        }
        let csvMap = extracted.mapValues { String(decoding: $0, as: UTF8.self) }
        let result = try parse(csvFiles: csvMap, releaseVersion: Self.inferReleaseDate(from: http), etag: etag, archiveDigest: digest, fetchedAt: Date())
        return .updated(result)
    }

    public func parse(
        csvFiles: [String: String],
        releaseVersion: String,
        etag: String? = nil,
        archiveDigest: String? = nil,
        fetchedAt: Date = Date()
    ) throws -> BenchmarkSourceIngestResult {
        let baseURL = URL(string: "https://epoch.ai/benchmarks/use-this-data")!
        var metrics: [BenchmarkMetricDefinition] = []
        var entriesByID: [String: BenchmarkModelEntry] = [:]
        var digestSeed = ""
        var totalObs = 0

        let metadataTable: [String: (title: String, short: String, cat: BenchmarkMetricCategory, order: Int, isFraction: Bool)] = [
            "gpqa_diamond.csv": ("Epoch · GPQA Diamond", "GPQA", .reasoning, 50, true),
            "swe_bench_verified.csv": ("Epoch · SWE-bench Verified", "SWE-b", .coding, 51, true),
            "frontiermath_tiers_1_3_v2.csv": ("Epoch · FrontierMath T1–3", "FMath", .math, 52, true),
            "otis_mock_aime_2024_2025.csv": ("Epoch · OTIS Mock AIME", "AIME", .math, 53, true),
            "simpleqa_verified.csv": ("Epoch · SimpleQA Verified", "SimpleQA", .capability, 54, true),
            "math_level_5.csv": ("Epoch · MATH Level 5", "MATH5", .math, 55, true),
        ]

        for filename in csvFiles.keys.sorted() {
            guard let csv = csvFiles[filename] else { continue }
            let isExternal = filename.lowercased().contains("_external")
            if isExternal && !includeExternalRowsWithProvenance { continue }

            let table = StrictCSVParser.parse(csv)
            guard !table.rows.isEmpty else { continue }

            let stem = filename.replacingOccurrences(of: ".csv", with: "")
            let metricID = "epoch:\(stem)"
            let meta = metadataTable[filename]
            let title = meta?.title ?? "Epoch · \(stem.replacingOccurrences(of: "_", with: " ").capitalized)"
            let short = meta?.short ?? String(stem.prefix(8))
            let cat = meta?.cat ?? .capability
            let order = meta?.order ?? 60
            let isFractionScale = meta?.isFraction ?? (table.headers.contains("mean_score") || table.headers.contains("Accuracy mean"))

            metrics.append(BenchmarkMetricDefinition(
                id: metricID,
                sourceID: .epochAI,
                name: title,
                shortName: short,
                category: cat,
                unit: .percent0To100,
                methodologySummary: isExternal
                    ? "External benchmark data aggregated in Epoch AI Hub. Upstream source license applies per row; excluded from public display unless verified."
                    : "Epoch AI internal benchmark evaluation under CC BY 4.0, with Inspect evaluation logs and standard error where published.",
                methodologyURL: baseURL,
                displayOrder: order
            ))

            for row in table.rows {
                guard let rawModel = row["Model version"]?.trimmingCharacters(in: .whitespacesAndNewlines), !rawModel.isEmpty else {
                    continue
                }
                let rawScore = BenchmarkAdapterSupport.parseOptionalFiniteDouble(
                    row["mean_score"] ?? row["Best score (across scorers)"] ?? row["Accuracy mean"] ?? row["Percent correct"]
                )
                let scaledScore: Double? = rawScore.map { val in
                    (isFractionScale && val >= 0 && val <= 1.0) ? (val * 100.0) : val
                }
                let rawSE = BenchmarkAdapterSupport.parseOptionalFiniteDouble(row["stderr"] ?? row["Accuracy SE"])
                let scaledSE: Double? = rawSE.map { se in
                    (isFractionScale && se >= 0 && se <= 1.0) ? (se * 100.0) : se
                }
                let logURL = (row["Log viewer"] ?? row["Source link"] ?? row["Source Link"])
                    .flatMap { s -> URL? in
                        let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
                        return trimmed.isEmpty ? nil : URL(string: trimmed)
                    }
                let org = row["Organization"] ?? row["Model Org"]
                let relDate = row["Release date"] ?? row["Run date"] ?? row["Date of evaluation"]

                let provenance: RowProvenance = {
                    if isExternal {
                        let upstreamName = (row["Source"]?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 } ?? "External upstream source"
                        return .thirdPartyExternal(
                            hostSource: .epochAI,
                            upstreamSourceName: upstreamName,
                            upstreamURL: logURL,
                            licenseStatus: "Upstream license — verification required",
                            verifiedForPublicDisplay: false
                        )
                    } else {
                        return .firstParty(
                            source: .epochAI,
                            licenseID: "CC-BY-4.0",
                            attribution: "Epoch AI, 'Capabilities & benchmarking'",
                            recordURL: logURL ?? baseURL
                        )
                    }
                }()

                let res = ModelVariantAliasResolver.resolve(
                    rawName: rawModel,
                    organizationHint: org,
                    sourceID: .epochAI
                )
                let obs = BenchmarkObservation(
                    metricID: metricID,
                    sourceID: .epochAI,
                    rawModelIdentifier: rawModel,
                    value: scaledScore,
                    unit: .percent0To100,
                    uncertainty: scaledSE.map { BenchmarkUncertainty(standardError: $0) },
                    releaseVersion: releaseVersion,
                    publishedAt: BenchmarkAdapterSupport.parseISODate(relDate),
                    observedAt: fetchedAt,
                    provenance: provenance,
                    sourceLink: logURL ?? baseURL
                )
                totalObs += 1
                digestSeed += "\(filename)|\(rawModel)|\(scaledScore.map { String(format: "%.3f", $0) } ?? "nil")\n"

                if let existing = entriesByID[res.identity.canonicalID] {
                    // Preserve the latest observation if the same canonical variant appears twice in one file
                    var updated = existing.observations.filter { $0.metricID != metricID }
                    updated.append(obs)
                    entriesByID[res.identity.canonicalID] = BenchmarkModelEntry(
                        identity: existing.identity,
                        observations: updated,
                        metadata: existing.metadata
                    )
                } else {
                    entriesByID[res.identity.canonicalID] = BenchmarkModelEntry(
                        identity: res.identity,
                        observations: [obs]
                    )
                }
            }
        }

        guard !entriesByID.isEmpty else {
            throw BenchmarkAdapterError.emptyDataset(.epochAI)
        }

        let release = BenchmarkReleaseMetadata(
            sourceID: .epochAI,
            releaseVersion: releaseVersion,
            publishedAt: BenchmarkAdapterSupport.parseISODate(releaseVersion),
            fetchedAt: fetchedAt,
            methodologySummary: "Epoch AI internal benchmark evaluations (CC BY 4.0) with row-level provenance and standard error; external runs carry explicit upstream provenance and are filtered out of public mode.",
            methodologyURL: baseURL,
            license: Self.licenseReceipt,
            contentDigest: archiveDigest ?? BenchmarkAdapterSupport.sha256Hex(Data(digestSeed.utf8)),
            etag: etag,
            modelCount: entriesByID.count,
            observationCount: totalObs
        )

        return BenchmarkSourceIngestResult(
            sourceID: .epochAI,
            release: release,
            metrics: metrics,
            entries: entriesByID.values.sorted { $0.identity.canonicalID < $1.identity.canonicalID }
        )
    }

    private static func inferReleaseDate(from http: HTTPURLResponse) -> String {
        if let lastMod = http.value(forHTTPHeaderField: "Last-Modified") {
            let parser = DateFormatter()
            parser.locale = Locale(identifier: "en_US_POSIX")
            parser.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
            if let d = parser.date(from: lastMod) {
                let out = DateFormatter()
                out.locale = Locale(identifier: "en_US_POSIX")
                out.timeZone = TimeZone(secondsFromGMT: 0)
                out.dateFormat = "yyyy-MM-dd"
                return out.string(from: d)
            }
        }
        let out = DateFormatter()
        out.locale = Locale(identifier: "en_US_POSIX")
        out.timeZone = TimeZone(secondsFromGMT: 0)
        out.dateFormat = "yyyy-MM-dd"
        return out.string(from: Date())
    }
}

// MARK: - 4. OpenRouter Models API Adapter (Metadata, Context & Pass-Through List Pricing)

public struct OpenRouterModelsAdapter: BenchmarkSourceAdapter, Sendable {
    public let sourceID: BenchmarkSourceID = .openRouter
    public let displayName: String = "OpenRouter Models API"
    public let isMetadataOnly: Bool = true
    public let isEnabledInPublicMode: Bool = true

    public static let licenseReceipt = BenchmarkLicenseReceipt(
        sourceID: .openRouter,
        sourceName: "OpenRouter Models API",
        licenseID: "API-Terms-Metadata-Only",
        licenseURL: URL(string: "https://openrouter.ai/terms"),
        attributionText: "Model metadata & pass-through list pricing via OpenRouter Models API (openrouter.ai/models)",
        sourceURL: URL(string: "https://openrouter.ai/docs/api_reference/models")!,
        policy: .publicLiveMetadataOnly,
        termsSummary: "Uses OpenRouter's documented public GET /api/v1/models endpoint (no scraping, no paid inference) for live metadata, context window, modalities, and provider pass-through list pricing. Never bundled as a redistributed catalog and strictly separated from observed Roomies provider spend."
    )

    public var license: BenchmarkLicenseReceipt { Self.licenseReceipt }

    public init() {}

    public struct ModelsEnvelope: Decodable, Sendable {
        public let data: [ModelItem]
    }

    public struct ModelItem: Codable, Equatable, Sendable {
        public struct Architecture: Codable, Equatable, Sendable {
            public let modality: String?
            public let input_modalities: [String]?
            public let output_modalities: [String]?
        }
        public struct Pricing: Codable, Equatable, Sendable {
            public let prompt: String?
            public let completion: String?
        }
        public struct TopProvider: Codable, Equatable, Sendable {
            public let max_completion_tokens: Int?
        }

        public let id: String
        public let canonical_slug: String?
        public let hugging_face_id: String?
        public let is_open_weight: Bool?
        public let name: String?
        public let created: Double?
        public let description: String?
        public let context_length: Int?
        public let architecture: Architecture?
        public let pricing: Pricing?
        public let supported_parameters: [String]?
        public let top_provider: TopProvider?
    }

    public func fetchLatest(
        session: URLSession,
        previousRelease: BenchmarkReleaseMetadata?
    ) async throws -> BenchmarkSourceFetchOutcome {
        guard let url = URL(string: "https://openrouter.ai/api/v1/models") else {
            throw BenchmarkAdapterError.invalidPayload("Invalid OpenRouter URL")
        }
        var req = URLRequest(url: url)
        req.setValue("Roomies-ModelsMetadata/1.0", forHTTPHeaderField: "User-Agent")
        if let etag = previousRelease?.etag {
            req.setValue(etag, forHTTPHeaderField: "If-None-Match")
        }
        let (data, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse else {
            throw BenchmarkAdapterError.invalidPayload("Missing HTTP response from OpenRouter")
        }
        if http.statusCode == 304 {
            return .notModified(sourceID: .openRouter, checkedAt: Date())
        }
        guard http.statusCode == 200 else {
            throw BenchmarkAdapterError.httpStatus(source: .openRouter, status: http.statusCode)
        }
        let digest = BenchmarkAdapterSupport.sha256Hex(data)
        if previousRelease?.contentDigest == digest {
            return .notModified(sourceID: .openRouter, checkedAt: Date())
        }
        let result = try parse(jsonData: data, etag: http.value(forHTTPHeaderField: "ETag"), fetchedAt: Date())
        return .updated(result)
    }

    public func parse(
        jsonData: Data,
        etag: String? = nil,
        fetchedAt: Date = Date()
    ) throws -> BenchmarkSourceIngestResult {
        let envelope = try JSONDecoder().decode(ModelsEnvelope.self, from: jsonData)
        guard !envelope.data.isEmpty else {
            throw BenchmarkAdapterError.emptyDataset(.openRouter)
        }
        let docsURL = URL(string: "https://openrouter.ai/models")!
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.timeZone = TimeZone(secondsFromGMT: 0)
        df.dateFormat = "yyyy-MM-dd"

        var entries: [BenchmarkModelEntry] = []
        for item in envelope.data {
            // Skip ":batch" duplicates when standard model entry exists; keep clean primary listings
            if item.id.hasSuffix(":batch") { continue }
            let res = ModelVariantAliasResolver.resolve(
                rawName: item.id,
                sourceID: .openRouter,
                isFamilyLevelMetadata: true
            )
            // OpenRouter pricing is USD per single token; convert to USD per 1M tokens when non-negative & finite
            let inPerMillion: Double? = BenchmarkAdapterSupport.parseOptionalFiniteDouble(item.pricing?.prompt)
                .flatMap { $0 >= 0 ? $0 * 1_000_000.0 : nil }
            let outPerMillion: Double? = BenchmarkAdapterSupport.parseOptionalFiniteDouble(item.pricing?.completion)
                .flatMap { $0 >= 0 ? $0 * 1_000_000.0 : nil }
            let createdDateStr: String? = item.created.flatMap { ts in
                ts > 1_500_000_000 ? df.string(from: Date(timeIntervalSince1970: ts)) : nil
            }
            let meta = ModelMetadataRecord(
                sourceID: .openRouter,
                rawIdentifier: item.id,
                canonicalSlug: item.canonical_slug,
                huggingFaceID: item.hugging_face_id,
                description: item.description,
                contextLength: item.context_length,
                maxOutputTokens: item.top_provider?.max_completion_tokens,
                inputModalities: item.architecture?.input_modalities ?? [],
                outputModalities: item.architecture?.output_modalities ?? [],
                isOpenWeight: item.is_open_weight,
                supportedParameters: item.supported_parameters ?? [],
                listInputPricePerMillionUSD: inPerMillion,
                listOutputPricePerMillionUSD: outPerMillion,
                releaseDate: createdDateStr,
                matchedAtFamilyLevel: true,
                sourceURL: URL(string: "https://openrouter.ai/\(item.id)") ?? docsURL,
                attributionText: Self.licenseReceipt.attributionText,
                fetchedAt: fetchedAt
            )
            entries.append(BenchmarkModelEntry(
                identity: res.identity,
                observations: [],
                metadata: meta,
                isFamilyLevelMetadata: true
            ))
        }

        let versionStr = df.string(from: fetchedAt)
        let release = BenchmarkReleaseMetadata(
            sourceID: .openRouter,
            releaseVersion: versionStr,
            publishedAt: fetchedAt,
            fetchedAt: fetchedAt,
            methodologySummary: "Live model metadata, context window, modalities, and pass-through API list pricing from OpenRouter Models API. Contains no benchmark scores.",
            methodologyURL: URL(string: "https://openrouter.ai/docs/api_reference/models"),
            license: Self.licenseReceipt,
            contentDigest: BenchmarkAdapterSupport.sha256Hex(jsonData),
            etag: etag,
            modelCount: entries.count,
            observationCount: 0
        )

        return BenchmarkSourceIngestResult(
            sourceID: .openRouter,
            release: release,
            metrics: [],
            entries: entries
        )
    }
}
