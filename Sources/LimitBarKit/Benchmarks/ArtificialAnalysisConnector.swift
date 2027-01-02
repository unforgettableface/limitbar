import Foundation

/// Isolated Artificial Analysis connector preserved strictly for possible future authorized use
/// after written reuse permission is obtained.
///
/// Hard compliance boundaries:
/// - `isEnabledInPublicMode` is ALWAYS `false`.
/// - `licenseReceipt.policy` is `.privateAuthorizedOnly`.
/// - `BenchmarkRegistryEngine` strips every `.artificialAnalysis` observation and release from
///   any public/customer-facing snapshot, ensuring zero AA scores or derived indexes leak into Roomies.
public struct ArtificialAnalysisIsolatedConnector: BenchmarkSourceAdapter, Sendable {
    public let sourceID: BenchmarkSourceID = .artificialAnalysis
    public let displayName: String = "Artificial Analysis (Restricted)"
    public let isMetadataOnly: Bool = false
    public let isEnabledInPublicMode: Bool = false

    private let apiKeyProvider: @Sendable () -> String?
    private let governance: BenchmarkGovernancePolicy

    public static let licenseReceipt = BenchmarkLicenseReceipt(
        sourceID: .artificialAnalysis,
        sourceName: "Artificial Analysis",
        licenseID: "Restricted-Written-Permission-Required",
        licenseURL: URL(string: "https://artificialanalysis.ai/terms"),
        attributionText: "Artificial Analysis (artificialanalysis.ai) — private authorized use only",
        sourceURL: URL(string: "https://artificialanalysis.ai/data-api")!,
        policy: .privateAuthorizedOnly,
        termsSummary: "Excluded from all public/customer-facing modes until explicit written permission is obtained. Isolated connector retained for future authorized integration."
    )

    public var license: BenchmarkLicenseReceipt { Self.licenseReceipt }

    public init(
        governance: BenchmarkGovernancePolicy = .publicDefault,
        apiKeyProvider: @escaping @Sendable () -> String? = { nil }
    ) {
        self.governance = governance
        self.apiKeyProvider = apiKeyProvider
    }

    public func fetchLatest(
        session: URLSession,
        previousRelease: BenchmarkReleaseMetadata?
    ) async throws -> BenchmarkSourceFetchOutcome {
        guard governance.permits(sourceID: .artificialAnalysis, receipt: Self.licenseReceipt) else {
            throw BenchmarkAdapterError.unauthorizedRestrictedSource(.artificialAnalysis)
        }
        guard let key = apiKeyProvider()?.trimmingCharacters(in: .whitespacesAndNewlines), !key.isEmpty else {
            throw BenchmarkAdapterError.invalidPayload("Missing authorized Artificial Analysis API key.")
        }

        var models: [String: AAModel] = [:]
        var version: Double?
        var total: Int?
        for page in 1...20 {
            guard let url = URL(string: "https://artificialanalysis.ai/api/v2/language/models/free?page=\(page)") else {
                throw BenchmarkAdapterError.invalidPayload("Invalid AA URL")
            }
            var request = URLRequest(url: url)
            request.setValue(key, forHTTPHeaderField: "x-api-key")
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw BenchmarkAdapterError.invalidPayload("Missing HTTP response")
            }
            guard http.statusCode == 200 else {
                throw BenchmarkAdapterError.httpStatus(source: .artificialAnalysis, status: http.statusCode)
            }
            let decoded = try JSONDecoder().decode(AAFreePage.self, from: data)
            guard decoded.pagination.page == page, decoded.pagination.total_pages >= page,
                  version == nil || version == decoded.intelligence_index_version,
                  total == nil || total == decoded.pagination.total_pages else {
                throw BenchmarkAdapterError.invalidPayload("Inconsistent AA pagination")
            }
            version = decoded.intelligence_index_version
            total = decoded.pagination.total_pages
            for m in decoded.data {
                models[m.id] = m
            }
            if !decoded.pagination.has_more {
                guard page == total, !models.isEmpty else {
                    throw BenchmarkAdapterError.emptyDataset(.artificialAnalysis)
                }
                let catalog = AACatalog(
                    models: models.values.sorted { $0.id < $1.id },
                    fetchedAt: Date(),
                    indexVersion: decoded.intelligence_index_version
                )
                return .updated(try convert(catalog: catalog))
            }
        }
        throw BenchmarkAdapterError.invalidPayload("AA pagination exceeded page cap")
    }

    /// Converts an `AACatalog` into provider-neutral ingest entries ONLY when governance permits private AA access.
    public func convert(catalog: AACatalog) throws -> BenchmarkSourceIngestResult {
        guard governance.permits(sourceID: .artificialAnalysis, receipt: Self.licenseReceipt) else {
            throw BenchmarkAdapterError.unauthorizedRestrictedSource(.artificialAnalysis)
        }
        let versionStr = "v\(catalog.indexVersion.formatted())"
        let methodologyURL = URL(string: "https://artificialanalysis.ai/methodology/intelligence-benchmarking")!
        let provenance = RowProvenance.firstParty(
            source: .artificialAnalysis,
            licenseID: Self.licenseReceipt.licenseID,
            attribution: Self.licenseReceipt.attributionText,
            recordURL: methodologyURL
        )

        let metrics: [BenchmarkMetricDefinition] = [
            BenchmarkMetricDefinition(
                id: "aa:intelligence_index",
                sourceID: .artificialAnalysis,
                name: "AA Intelligence Index (Restricted)",
                shortName: "AA Intel",
                category: .capability,
                unit: .points0To100,
                methodologySummary: "Proprietary Artificial Analysis Intelligence Index \(versionStr). Restricted — not permitted in public builds.",
                methodologyURL: methodologyURL,
                displayOrder: 200
            ),
            BenchmarkMetricDefinition(
                id: "aa:output_speed",
                sourceID: .artificialAnalysis,
                name: "AA Output Throughput (Restricted)",
                shortName: "tok/s",
                category: .speed,
                unit: .tokensPerSecond,
                methodologySummary: "Artificial Analysis measured output throughput.",
                methodologyURL: methodologyURL,
                displayOrder: 201
            ),
        ]

        var entries: [BenchmarkModelEntry] = []
        var totalObs = 0
        for m in catalog.models {
            let res = ModelVariantAliasResolver.resolve(
                rawName: m.name,
                organizationHint: m.model_creator.name,
                sourceID: .artificialAnalysis
            )
            var obs: [BenchmarkObservation] = []
            if let intel = m.value(.intelligence) {
                obs.append(BenchmarkObservation(
                    metricID: "aa:intelligence_index",
                    sourceID: .artificialAnalysis,
                    rawModelIdentifier: m.name,
                    value: intel,
                    unit: .points0To100,
                    releaseVersion: versionStr,
                    publishedAt: m.parsedReleaseDate,
                    observedAt: catalog.fetchedAt,
                    provenance: provenance,
                    sourceLink: methodologyURL
                ))
            }
            if let spd = m.value(.speed) {
                obs.append(BenchmarkObservation(
                    metricID: "aa:output_speed",
                    sourceID: .artificialAnalysis,
                    rawModelIdentifier: m.name,
                    value: spd,
                    unit: .tokensPerSecond,
                    releaseVersion: versionStr,
                    publishedAt: m.parsedReleaseDate,
                    observedAt: catalog.fetchedAt,
                    provenance: provenance,
                    sourceLink: methodologyURL
                ))
            }
            totalObs += obs.count
            entries.append(BenchmarkModelEntry(
                identity: res.identity,
                observations: obs,
                legacyAAModelID: m.id
            ))
        }

        let release = BenchmarkReleaseMetadata(
            sourceID: .artificialAnalysis,
            releaseVersion: versionStr,
            publishedAt: catalog.fetchedAt,
            fetchedAt: catalog.fetchedAt,
            methodologySummary: "Restricted Artificial Analysis connector (\(versionStr)).",
            methodologyURL: methodologyURL,
            license: Self.licenseReceipt,
            modelCount: entries.count,
            observationCount: totalObs
        )

        return BenchmarkSourceIngestResult(
            sourceID: .artificialAnalysis,
            release: release,
            metrics: metrics,
            entries: entries
        )
    }
}
