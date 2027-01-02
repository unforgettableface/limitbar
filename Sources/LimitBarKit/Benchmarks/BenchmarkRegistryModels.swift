import Foundation

// MARK: - Extensible Source Identifiers & Licensing Governance

/// Extensible provider-neutral benchmark or metadata source identifier.
/// New adapters can be added or removed without changing core Roomies views or storage schemas.
public struct BenchmarkSourceID: RawRepresentable, Codable, Hashable, Sendable, Identifiable, CustomStringConvertible {
    public let rawValue: String
    public var id: String { rawValue }
    public var description: String { rawValue }

    public init(rawValue: String) {
        self.rawValue = rawValue.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    public init(_ rawValue: String) {
        self.init(rawValue: rawValue)
    }

    public static let liveBench = BenchmarkSourceID("livebench")
    public static let arena = BenchmarkSourceID("arena")
    public static let epochAI = BenchmarkSourceID("epoch_ai")
    public static let openRouter = BenchmarkSourceID("openrouter")
    /// Isolated private connector — strictly excluded from public/customer-facing modes until written permission is granted.
    public static let artificialAnalysis = BenchmarkSourceID("artificial_analysis")

    /// Default public-permitted sources in priority order.
    public static let defaultPublicSources: [BenchmarkSourceID] = [
        .liveBench, .arena, .epochAI, .openRouter
    ]
}

public enum BenchmarkDistributionPolicy: String, Codable, Equatable, Sendable {
    /// Openly licensed published results (e.g. CC BY 4.0) with required attribution.
    case publicAttributed
    /// Live API metadata/list-price enrichment governed by API terms (never redistributed as a static bundle).
    case publicLiveMetadataOnly
    /// Restricted source that MUST NOT appear in public/customer-facing UI without explicit written permission.
    case privateAuthorizedOnly
}

public struct BenchmarkLicenseReceipt: Codable, Equatable, Hashable, Sendable {
    public let sourceID: BenchmarkSourceID
    public let sourceName: String
    public let licenseID: String
    public let licenseURL: URL?
    public let attributionText: String
    public let sourceURL: URL
    public let policy: BenchmarkDistributionPolicy
    public let termsSummary: String
    public let verifiedOn: String

    public var isPublicDisplayPermitted: Bool {
        policy != .privateAuthorizedOnly
    }

    public init(
        sourceID: BenchmarkSourceID,
        sourceName: String,
        licenseID: String,
        licenseURL: URL?,
        attributionText: String,
        sourceURL: URL,
        policy: BenchmarkDistributionPolicy,
        termsSummary: String,
        verifiedOn: String = "2027-01-02"
    ) {
        self.sourceID = sourceID
        self.sourceName = sourceName
        self.licenseID = licenseID
        self.licenseURL = licenseURL
        self.attributionText = attributionText
        self.sourceURL = sourceURL
        self.policy = policy
        self.termsSummary = termsSummary
        self.verifiedOn = verifiedOn
    }
}

/// Runtime governance policy controlling whether private/restricted connectors (such as Artificial Analysis)
/// are allowed to surface in a snapshot. Customer-facing public mode ALWAYS sets `allowPrivateArtificialAnalysis = false`.
public struct BenchmarkGovernancePolicy: Equatable, Sendable {
    public let isPublicCustomerMode: Bool
    public let allowPrivateArtificialAnalysis: Bool
    public let allowUnverifiedThirdPartyRows: Bool

    public init(
        isPublicCustomerMode: Bool = true,
        allowPrivateArtificialAnalysis: Bool = false,
        allowUnverifiedThirdPartyRows: Bool = false
    ) {
        self.isPublicCustomerMode = isPublicCustomerMode
        // Hard invariant: public/customer-facing mode NEVER permits Artificial Analysis scores or derived indexes.
        self.allowPrivateArtificialAnalysis = isPublicCustomerMode ? false : allowPrivateArtificialAnalysis
        self.allowUnverifiedThirdPartyRows = isPublicCustomerMode ? false : allowUnverifiedThirdPartyRows
    }

    public static let publicDefault = BenchmarkGovernancePolicy(
        isPublicCustomerMode: true,
        allowPrivateArtificialAnalysis: false,
        allowUnverifiedThirdPartyRows: false
    )

    public func permits(sourceID: BenchmarkSourceID, receipt: BenchmarkLicenseReceipt) -> Bool {
        if sourceID == .artificialAnalysis {
            return !isPublicCustomerMode && allowPrivateArtificialAnalysis
        }
        if receipt.policy == .privateAuthorizedOnly {
            return !isPublicCustomerMode && allowPrivateArtificialAnalysis
        }
        return true
    }

    public func permits(provenance: RowProvenance) -> Bool {
        switch provenance {
        case .firstParty(let source, _, _, _):
            if source == .artificialAnalysis {
                return !isPublicCustomerMode && allowPrivateArtificialAnalysis
            }
            return true
        case .thirdPartyExternal(_, _, _, _, let verifiedForPublic):
            return verifiedForPublic || (!isPublicCustomerMode && allowUnverifiedThirdPartyRows)
        }
    }
}

// MARK: - Row-Level Provenance

public enum RowProvenance: Codable, Equatable, Hashable, Sendable {
    case firstParty(
        source: BenchmarkSourceID,
        licenseID: String,
        attribution: String,
        recordURL: URL?
    )
    case thirdPartyExternal(
        hostSource: BenchmarkSourceID,
        upstreamSourceName: String,
        upstreamURL: URL?,
        licenseStatus: String,
        verifiedForPublicDisplay: Bool
    )

    public var isPublicDisplayPermitted: Bool {
        switch self {
        case .firstParty(let source, _, _, _):
            return source != .artificialAnalysis
        case .thirdPartyExternal(_, _, _, _, let verified):
            return verified
        }
    }

    public var attributionSummary: String {
        switch self {
        case .firstParty(_, let licenseID, let attribution, _):
            return "\(attribution) (\(licenseID))"
        case .thirdPartyExternal(_, let upstream, _, let status, _):
            return "\(upstream) · \(status)"
        }
    }

    public var detailURL: URL? {
        switch self {
        case .firstParty(_, _, _, let url): return url
        case .thirdPartyExternal(_, _, let url, _, _): return url
        }
    }
}

// MARK: - Units & Strict Comparability

public enum BenchmarkUnit: Codable, Equatable, Hashable, Sendable {
    /// Published 0...100 points scale (e.g., LiveBench 2.0 suite scores).
    case points0To100
    /// Published 0...100% accuracy/solve rate (e.g., Epoch AI internal evaluations).
    case percent0To100
    /// Pairwise Bradley-Terry / Elo rating (e.g., Arena leaderboards). Never comparable to 0...100 scores.
    case bradleyTerryRating
    /// Ordinal rank (1 is best).
    case rank
    /// List API token price in USD per 1M tokens (distinct from observed subscription spend).
    case usdPerMillionTokens
    /// Published evaluation task cost in USD.
    case usdPerBenchmarkTask
    /// Measured throughput in tokens per second.
    case tokensPerSecond
    /// Measured latency/elapsed duration in seconds.
    case seconds
    /// Context window capacity in tokens.
    case contextTokens
    /// Extensible custom unit with explicit scale and direction.
    case custom(symbol: String, scaleMin: Double?, scaleMax: Double?, lowerIsBetter: Bool)

    public var symbol: String {
        switch self {
        case .points0To100: "pts"
        case .percent0To100: "%"
        case .bradleyTerryRating: "BT"
        case .rank: "#"
        case .usdPerMillionTokens: "$/1M"
        case .usdPerBenchmarkTask: "$/task"
        case .tokensPerSecond: "tok/s"
        case .seconds: "s"
        case .contextTokens: "tok"
        case .custom(let symbol, _, _, _): symbol
        }
    }

    public var lowerIsBetter: Bool {
        switch self {
        case .rank, .usdPerMillionTokens, .usdPerBenchmarkTask, .seconds: true
        case .points0To100, .percent0To100, .bradleyTerryRating, .tokensPerSecond, .contextTokens: false
        case .custom(_, _, _, let lower): lower
        }
    }

    public var boundedRange: ClosedRange<Double>? {
        switch self {
        case .points0To100, .percent0To100: 0...100
        case .custom(_, let lo?, let hi?, _) where hi > lo: lo...hi
        default: nil
        }
    }

    /// Strict axis-sharing guard: incompatible units must never be plotted on a shared axis or averaged.
    public func isCompatibleForSameAxis(with other: BenchmarkUnit) -> Bool {
        self == other
    }

    /// Strict radar-polygon guard: only bounded higher-is-better 0...100 scales of the exact same unit may share a radar.
    public func isCompatibleForRadar(with other: BenchmarkUnit) -> Bool {
        guard self == other, !lowerIsBetter, boundedRange != nil else { return false }
        return true
    }

    public func format(_ value: Double?) -> String {
        guard let value, value.isFinite else { return "—" }
        switch self {
        case .points0To100:
            return value == 0 ? "0" : value.formatted(.number.precision(.fractionLength(0...1)))
        case .percent0To100:
            return value == 0 ? "0%" : "\(value.formatted(.number.precision(.fractionLength(0...1))))%"
        case .bradleyTerryRating:
            return "\(Int(value.rounded()))"
        case .rank:
            return "#\(Int(value.rounded()))"
        case .usdPerMillionTokens:
            if value == 0 { return "$0" }
            if value < 0.01 { return String(format: "$%.4f", value) }
            return String(format: "$%.2f", value)
        case .usdPerBenchmarkTask:
            if value == 0 { return "$0" }
            if value < 0.01 { return String(format: "$%.4f", value) }
            return String(format: "$%.2f", value)
        case .tokensPerSecond:
            return "\(Int(value.rounded())) tok/s"
        case .seconds:
            return "\(value.formatted(.number.precision(.fractionLength(0...1))))s"
        case .contextTokens:
            return UsageCost.compactTokenCount(Int(value.rounded()))
        case .custom(let sym, _, _, _):
            return "\(value.formatted(.number.precision(.fractionLength(0...1)))) \(sym)"
        }
    }
}

// MARK: - Uncertainty Metadata

public struct BenchmarkUncertainty: Codable, Equatable, Hashable, Sendable {
    public let ciLower: Double?
    public let ciUpper: Double?
    public let ciLevel: Double?
    public let standardError: Double?
    public let variance: Double?
    public let sampleCount: Int?

    public init(
        ciLower: Double? = nil,
        ciUpper: Double? = nil,
        ciLevel: Double? = nil,
        standardError: Double? = nil,
        variance: Double? = nil,
        sampleCount: Int? = nil
    ) {
        self.ciLower = ciLower?.isFinite == true ? ciLower : nil
        self.ciUpper = ciUpper?.isFinite == true ? ciUpper : nil
        self.ciLevel = ciLevel?.isFinite == true ? ciLevel : nil
        self.standardError = standardError?.isFinite == true ? standardError : nil
        self.variance = variance?.isFinite == true ? variance : nil
        self.sampleCount = sampleCount
    }

    public var isEmpty: Bool {
        ciLower == nil && ciUpper == nil && standardError == nil && variance == nil && sampleCount == nil
    }

    public func compactSummary(unit: BenchmarkUnit) -> String? {
        if let lo = ciLower, let hi = ciUpper {
            let half = abs(hi - lo) / 2.0
            let halfStr: String = {
                switch unit {
                case .bradleyTerryRating: return "±\(Int(half.rounded()))"
                case .percent0To100: return "±\(half.formatted(.number.precision(.fractionLength(0...1))))%"
                default: return "±\(half.formatted(.number.precision(.fractionLength(0...1))))"
                }
            }()
            if let n = sampleCount, n > 0 {
                return "\(halfStr) · \(n.formatted()) votes"
            }
            return halfStr
        }
        if let se = standardError {
            let seStr = unit == .percent0To100
                ? "±\(se.formatted(.number.precision(.fractionLength(0...1))))% SE"
                : "±\(se.formatted(.number.precision(.fractionLength(0...2)))) SE"
            if let n = sampleCount, n > 0 {
                return "\(seStr) · n=\(n)"
            }
            return seStr
        }
        if let n = sampleCount, n > 0 {
            return "n=\(n.formatted())"
        }
        return nil
    }
}

// MARK: - Model Variant Identity (Strict Effort & Execution-Mode Separation)

/// Execution modes distinct from linear reasoning effort tiers.
/// In particular, `persistent` is NEVER mapped into `medium` or treated as a linear reasoning slider step.
public enum ModelExecutionMode: String, Codable, CaseIterable, Hashable, Sendable, Identifiable {
    case standard
    case persistent
    case adaptive
    case unknown

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .standard: "Standard"
        case .persistent: "Persistent"
        case .adaptive: "Adaptive"
        case .unknown: "Unspecified"
        }
    }
}

/// Explicit model availability classification. Unknown status is preserved honestly rather than guessed from date alone.
public enum ModelAvailabilityStatus: String, Codable, CaseIterable, Hashable, Sendable {
    case currentConsumer
    case olderOrRetired
    case previewOrExperimental
    case unknown

    public var title: String {
        switch self {
        case .currentConsumer: "Current"
        case .olderOrRetired: "Older / Retired"
        case .previewOrExperimental: "Preview"
        case .unknown: "Unverified"
        }
    }
}

public struct ModelVariantIdentity: Codable, Equatable, Hashable, Sendable {
    /// Deterministic provider-neutral variant key (e.g. `openai/gpt-6.2-sol@medium`, `openai/gpt-6.3-astra@mode:persistent`).
    public let canonicalID: String
    public let providerKey: String
    public let providerDisplayName: String
    public let familyKey: String
    public let familyTitle: String
    /// Linear reasoning effort where explicitly reported; `nil` when unspecified or when execution mode is `.persistent`.
    public let reasoningEffort: CanonicalReasoningTier?
    /// Separate execution mode (e.g. `.persistent` for Astra Persistent), never conflated with reasoning effort.
    public let executionMode: ModelExecutionMode
    /// Clean human display label for the variant (e.g. `"Medium"`, `"Extra high"`, `"Persistent"`, `"Default"`).
    public let variantDisplayLabel: String
    /// Raw upstream qualifiers stripped from primary labels (e.g. `"Default Fallback"`), preserved for details/evidence.
    public let provenanceQualifiers: [String]
    /// Confirmed availability status (`.unknown` when no source confirms consumer availability).
    public let availability: ModelAvailabilityStatus
    /// Exact raw upstream model names/slugs observed per source, preserved verbatim for traceability.
    public let rawSourceAliases: [BenchmarkSourceID: [String]]

    public var displayTitle: String {
        if executionMode == .persistent {
            return "\(familyTitle) (Persistent)"
        }
        if let effort = reasoningEffort {
            let label = effort == .xhigh ? "Extra high" : effort.title
            return "\(familyTitle) (\(label))"
        }
        return familyTitle
    }

    public var shortEffortLabel: String {
        if executionMode == .persistent { return "Persistent" }
        if let effort = reasoningEffort {
            return effort == .xhigh ? "Extra high" : effort.title
        }
        return variantDisplayLabel
    }

    public var sortEffortRank: Int {
        if executionMode == .persistent { return 100 } // Explicitly after Max, never mixed into Medium
        guard let effort = reasoningEffort else { return -1 }
        switch effort {
        case .standard: return 0
        case .low: return 1
        case .medium: return 2
        case .high: return 3
        case .xhigh: return 4
        case .max: return 5
        }
    }

    public init(
        canonicalID: String,
        providerKey: String,
        providerDisplayName: String,
        familyKey: String,
        familyTitle: String,
        reasoningEffort: CanonicalReasoningTier?,
        executionMode: ModelExecutionMode = .standard,
        variantDisplayLabel: String? = nil,
        provenanceQualifiers: [String] = [],
        availability: ModelAvailabilityStatus = .unknown,
        rawSourceAliases: [BenchmarkSourceID: [String]] = [:]
    ) {
        self.canonicalID = canonicalID
        self.providerKey = providerKey
        self.providerDisplayName = providerDisplayName
        self.familyKey = familyKey
        self.familyTitle = familyTitle
        self.reasoningEffort = reasoningEffort
        self.executionMode = executionMode
        if let variantDisplayLabel {
            self.variantDisplayLabel = variantDisplayLabel
        } else if executionMode == .persistent {
            self.variantDisplayLabel = "Persistent"
        } else if let reasoningEffort {
            self.variantDisplayLabel = reasoningEffort == .xhigh ? "Extra high" : reasoningEffort.title
        } else {
            self.variantDisplayLabel = "Default"
        }
        self.provenanceQualifiers = provenanceQualifiers
        self.availability = availability
        self.rawSourceAliases = rawSourceAliases
    }
}

// MARK: - Metric Definitions, Observations & Metadata

public enum BenchmarkMetricCategory: String, Codable, CaseIterable, Sendable {
    case capability
    case agentic
    case coding
    case reasoning
    case math
    case humanPreference
    case listPricing
    case evalCost
    case speed
    case metadata

    public var title: String {
        switch self {
        case .capability: "Capability"
        case .agentic: "Agentic"
        case .coding: "Coding"
        case .reasoning: "Reasoning"
        case .math: "Math"
        case .humanPreference: "Human Preference"
        case .listPricing: "API List Pricing"
        case .evalCost: "Benchmark Run Cost"
        case .speed: "Speed"
        case .metadata: "Metadata"
        }
    }
}

public struct BenchmarkMetricDefinition: Codable, Equatable, Hashable, Identifiable, Sendable {
    public let id: String
    public let sourceID: BenchmarkSourceID
    public let name: String
    public let shortName: String
    public let category: BenchmarkMetricCategory
    public let unit: BenchmarkUnit
    public let methodologySummary: String
    public let methodologyURL: URL?
    public let displayOrder: Int

    public var lowerIsBetter: Bool { unit.lowerIsBetter }

    public init(
        id: String,
        sourceID: BenchmarkSourceID,
        name: String,
        shortName: String,
        category: BenchmarkMetricCategory,
        unit: BenchmarkUnit,
        methodologySummary: String,
        methodologyURL: URL? = nil,
        displayOrder: Int = 100
    ) {
        self.id = id
        self.sourceID = sourceID
        self.name = name
        self.shortName = shortName
        self.category = category
        self.unit = unit
        self.methodologySummary = methodologySummary
        self.methodologyURL = methodologyURL
        self.displayOrder = displayOrder
    }
}

public struct BenchmarkObservation: Codable, Equatable, Hashable, Sendable {
    public let metricID: String
    public let sourceID: BenchmarkSourceID
    public let rawModelIdentifier: String
    /// `nil` explicitly records an absent/unknown score; never coerced to `0`.
    public let value: Double?
    public let unit: BenchmarkUnit
    public let uncertainty: BenchmarkUncertainty?
    public let rank: Int?
    public let releaseVersion: String
    public let publishedAt: Date?
    public let observedAt: Date
    public let provenance: RowProvenance
    public let sourceLink: URL?
    public let notes: String?

    public init(
        metricID: String,
        sourceID: BenchmarkSourceID,
        rawModelIdentifier: String,
        value: Double?,
        unit: BenchmarkUnit,
        uncertainty: BenchmarkUncertainty? = nil,
        rank: Int? = nil,
        releaseVersion: String,
        publishedAt: Date? = nil,
        observedAt: Date,
        provenance: RowProvenance,
        sourceLink: URL? = nil,
        notes: String? = nil
    ) {
        self.metricID = metricID
        self.sourceID = sourceID
        self.rawModelIdentifier = rawModelIdentifier
        self.value = (value?.isFinite == true) ? value : nil
        self.unit = unit
        self.uncertainty = (uncertainty?.isEmpty == true) ? nil : uncertainty
        self.rank = rank
        self.releaseVersion = releaseVersion
        self.publishedAt = publishedAt
        self.observedAt = observedAt
        self.provenance = provenance
        self.sourceLink = sourceLink
        self.notes = notes
    }
}

/// Model metadata (context window, modalities, pass-through list pricing, open-weight flag)
/// sourced independently (e.g. OpenRouter Models API). Strictly separated from benchmark scores
/// and from observed Roomies provider subscription/usage spend.
public struct ModelMetadataRecord: Codable, Equatable, Hashable, Sendable {
    public let sourceID: BenchmarkSourceID
    public let rawIdentifier: String
    public let canonicalSlug: String?
    public let huggingFaceID: String?
    public let description: String?
    public let contextLength: Int?
    public let maxOutputTokens: Int?
    public let inputModalities: [String]
    public let outputModalities: [String]
    public let isOpenWeight: Bool?
    public let supportedParameters: [String]
    public let listInputPricePerMillionUSD: Double?
    public let listOutputPricePerMillionUSD: Double?
    public let releaseDate: String?
    /// True when metadata came from a family-level API listing (e.g. `anthropic/claude-opus-5.6`)
    /// applied to a specific effort variant; never implies score equivalence.
    public let matchedAtFamilyLevel: Bool
    public let sourceURL: URL?
    public let attributionText: String
    public let fetchedAt: Date

    public init(
        sourceID: BenchmarkSourceID,
        rawIdentifier: String,
        canonicalSlug: String? = nil,
        huggingFaceID: String? = nil,
        description: String? = nil,
        contextLength: Int? = nil,
        maxOutputTokens: Int? = nil,
        inputModalities: [String] = [],
        outputModalities: [String] = [],
        isOpenWeight: Bool? = nil,
        supportedParameters: [String] = [],
        listInputPricePerMillionUSD: Double? = nil,
        listOutputPricePerMillionUSD: Double? = nil,
        releaseDate: String? = nil,
        matchedAtFamilyLevel: Bool = false,
        sourceURL: URL? = nil,
        attributionText: String,
        fetchedAt: Date
    ) {
        self.sourceID = sourceID
        self.rawIdentifier = rawIdentifier
        self.canonicalSlug = canonicalSlug
        self.huggingFaceID = huggingFaceID
        self.description = description
        self.contextLength = contextLength
        self.maxOutputTokens = maxOutputTokens
        self.inputModalities = inputModalities
        self.outputModalities = outputModalities
        self.isOpenWeight = isOpenWeight
        self.supportedParameters = supportedParameters
        self.listInputPricePerMillionUSD = listInputPricePerMillionUSD?.isFinite == true ? listInputPricePerMillionUSD : nil
        self.listOutputPricePerMillionUSD = listOutputPricePerMillionUSD?.isFinite == true ? listOutputPricePerMillionUSD : nil
        self.releaseDate = releaseDate
        self.matchedAtFamilyLevel = matchedAtFamilyLevel
        self.sourceURL = sourceURL
        self.attributionText = attributionText
        self.fetchedAt = fetchedAt
    }

    public var blendedListPricePerMillionUSD: Double? {
        guard let inp = listInputPricePerMillionUSD, let out = listOutputPricePerMillionUSD else { return nil }
        return (3.0 * inp + out) / 4.0
    }
}

public struct UnifiedModelRecord: Codable, Equatable, Identifiable, Sendable {
    public var id: String { identity.canonicalID }
    public let identity: ModelVariantIdentity
    public let metadata: ModelMetadataRecord?
    public let observationsByMetricID: [String: BenchmarkObservation]
    /// Optional mapping to legacy `AAModel.id` so existing saved rosters/comparisons migrate without loss.
    public let legacyAAModelID: String?

    public init(
        identity: ModelVariantIdentity,
        metadata: ModelMetadataRecord? = nil,
        observationsByMetricID: [String: BenchmarkObservation] = [:],
        legacyAAModelID: String? = nil
    ) {
        self.identity = identity
        self.metadata = metadata
        self.observationsByMetricID = observationsByMetricID
        self.legacyAAModelID = legacyAAModelID
    }

    public func observation(for metricID: String) -> BenchmarkObservation? {
        observationsByMetricID[metricID]
    }

    public func value(for metricID: String) -> Double? {
        observationsByMetricID[metricID]?.value
    }

    public var presentSources: Set<BenchmarkSourceID> {
        var set = Set(observationsByMetricID.values.map(\.sourceID))
        if let meta = metadata { set.insert(meta.sourceID) }
        return set
    }

    public var releaseDateString: String? {
        if let d = metadata?.releaseDate, !d.isEmpty { return d }
        let dates = observationsByMetricID.values.compactMap(\.publishedAt).sorted()
        guard let earliest = dates.first else { return nil }
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.timeZone = TimeZone(secondsFromGMT: 0)
        df.dateFormat = "yyyy-MM-dd"
        return df.string(from: earliest)
    }

    public var parsedReleaseDate: Date? {
        guard let raw = releaseDateString else { return nil }
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.timeZone = TimeZone(secondsFromGMT: 0)
        df.dateFormat = "yyyy-MM-dd"
        return df.date(from: raw)
    }

    /// Estimates hypothetical API spend for a representative workload using OpenRouter or published list prices ONLY.
    /// Returns `nil` when either input or output list price is unavailable; never substitutes observed Roomies spend.
    public func listPriceWorkloadEstimate(for workload: RepresentativeWorkload) -> WorkloadCostEstimate? {
        guard let inRate = metadata?.listInputPricePerMillionUSD ?? value(for: "livebench:input_price_1m"),
              let outRate = metadata?.listOutputPricePerMillionUSD ?? value(for: "livebench:output_price_1m"),
              inRate.isFinite, outRate.isFinite, inRate >= 0, outRate >= 0 else { return nil }
        let inPerRun = (Double(workload.inputTokensPerRun) / 1_000_000.0) * inRate
        let outPerRun = (Double(workload.outputTokensPerRun) / 1_000_000.0) * outRate
        let perRun = inPerRun + outPerRun
        let daily = perRun * workload.runsPerDay
        let monthly = daily * workload.daysPerMonth
        return WorkloadCostEstimate(
            perRunUSD: perRun,
            dailyUSD: daily,
            monthlyUSD: monthly,
            inputShareUSD: inPerRun * workload.runsPerDay * workload.daysPerMonth,
            outputShareUSD: outPerRun * workload.runsPerDay * workload.daysPerMonth
        )
    }
}

// MARK: - Release Metadata, Snapshots & Incremental Refresh History

public struct BenchmarkReleaseMetadata: Codable, Equatable, Hashable, Sendable, Identifiable {
    public var id: String { "\(sourceID.rawValue)@\(releaseVersion)" }
    public let sourceID: BenchmarkSourceID
    public let releaseVersion: String
    public let publishedAt: Date?
    public let fetchedAt: Date
    public let methodologySummary: String
    public let methodologyURL: URL?
    public let license: BenchmarkLicenseReceipt
    public let contentDigest: String?
    public let etag: String?
    public let modelCount: Int
    public let observationCount: Int

    public init(
        sourceID: BenchmarkSourceID,
        releaseVersion: String,
        publishedAt: Date? = nil,
        fetchedAt: Date,
        methodologySummary: String,
        methodologyURL: URL? = nil,
        license: BenchmarkLicenseReceipt,
        contentDigest: String? = nil,
        etag: String? = nil,
        modelCount: Int = 0,
        observationCount: Int = 0
    ) {
        self.sourceID = sourceID
        self.releaseVersion = releaseVersion
        self.publishedAt = publishedAt
        self.fetchedAt = fetchedAt
        self.methodologySummary = methodologySummary
        self.methodologyURL = methodologyURL
        self.license = license
        self.contentDigest = contentDigest
        self.etag = etag
        self.modelCount = modelCount
        self.observationCount = observationCount
    }
}

public enum SourceFreshnessState: String, Codable, Equatable, Sendable {
    case fresh
    case stale
    case unavailable

    public var label: String {
        switch self {
        case .fresh: "Fresh"
        case .stale: "Stale"
        case .unavailable: "Not loaded"
        }
    }
}

public struct MultiSourceBenchmarkSnapshot: Codable, Equatable, Sendable {
    public static let currentSchemaVersion = 1

    public let schemaVersion: Int
    public let models: [UnifiedModelRecord]
    public let metrics: [String: BenchmarkMetricDefinition]
    public let sourceReleases: [BenchmarkSourceID: BenchmarkReleaseMetadata]
    public let generatedAt: Date
    public let isFixtureSnapshot: Bool

    public init(
        schemaVersion: Int = MultiSourceBenchmarkSnapshot.currentSchemaVersion,
        models: [UnifiedModelRecord],
        metrics: [String: BenchmarkMetricDefinition],
        sourceReleases: [BenchmarkSourceID: BenchmarkReleaseMetadata],
        generatedAt: Date,
        isFixtureSnapshot: Bool = false
    ) {
        self.schemaVersion = schemaVersion
        self.models = models
        self.metrics = metrics
        self.sourceReleases = sourceReleases
        self.generatedAt = generatedAt
        self.isFixtureSnapshot = isFixtureSnapshot
    }

    public func model(id: String) -> UnifiedModelRecord? {
        models.first { $0.id == id || $0.legacyAAModelID == id }
    }

    public var orderedSources: [BenchmarkSourceID] {
        let preferred = BenchmarkSourceID.defaultPublicSources
        let present = Array(sourceReleases.keys)
        return present.sorted { a, b in
            let ia = preferred.firstIndex(of: a) ?? 999
            let ib = preferred.firstIndex(of: b) ?? 999
            if ia != ib { return ia < ib }
            return a.rawValue < b.rawValue
        }
    }

    public var benchmarkSources: [BenchmarkSourceID] {
        orderedSources.filter { sourceID in
            metrics.values.contains { $0.sourceID == sourceID && $0.category != .metadata }
        }
    }

    public func metrics(for sourceID: BenchmarkSourceID) -> [BenchmarkMetricDefinition] {
        metrics.values
            .filter { $0.sourceID == sourceID }
            .sorted { a, b in
                if a.displayOrder != b.displayOrder { return a.displayOrder < b.displayOrder }
                return a.name.localizedStandardCompare(b.name) == .orderedAscending
            }
    }

    public func freshness(
        for sourceID: BenchmarkSourceID,
        now: Date = Date(),
        staleThreshold: TimeInterval = 48 * 3600
    ) -> SourceFreshnessState {
        guard let release = sourceReleases[sourceID] else { return .unavailable }
        return now.timeIntervalSince(release.fetchedAt) > staleThreshold ? .stale : .fresh
    }

    public func isAnySourceStale(now: Date = Date(), staleThreshold: TimeInterval = 48 * 3600) -> Bool {
        sourceReleases.values.contains { now.timeIntervalSince($0.fetchedAt) > staleThreshold }
    }

    /// True strictly when zero restricted/private observations or unverified external rows exist in the snapshot.
    public var isPublicSafe: Bool {
        let policy = BenchmarkGovernancePolicy.publicDefault
        for (sourceID, release) in sourceReleases {
            if !policy.permits(sourceID: sourceID, receipt: release.license) { return false }
        }
        for model in models {
            for obs in model.observationsByMetricID.values {
                if !policy.permits(provenance: obs.provenance) { return false }
                if obs.sourceID == .artificialAnalysis { return false }
            }
        }
        return true
    }

    public var uniqueLicenses: [BenchmarkLicenseReceipt] {
        orderedSources.compactMap { sourceReleases[$0]?.license }
    }
}

public struct MultiSourceSnapshotHistory: Codable, Equatable, Sendable {
    public static let maxSnapshots = 20
    public static let maxReleasesPerSource = 24

    public var snapshots: [MultiSourceBenchmarkSnapshot]
    public var releaseHistory: [BenchmarkSourceID: [BenchmarkReleaseMetadata]]

    public init(
        snapshots: [MultiSourceBenchmarkSnapshot] = [],
        releaseHistory: [BenchmarkSourceID: [BenchmarkReleaseMetadata]] = [:]
    ) {
        self.snapshots = snapshots
        self.releaseHistory = releaseHistory
    }

    @discardableResult
    public mutating func record(_ snapshot: MultiSourceBenchmarkSnapshot) -> Bool {
        var recordedRelease = false
        for (sourceID, release) in snapshot.sourceReleases {
            var list = releaseHistory[sourceID] ?? []
            if let existingIdx = list.firstIndex(where: { $0.releaseVersion == release.releaseVersion }) {
                if list[existingIdx].contentDigest != release.contentDigest || list[existingIdx].observationCount != release.observationCount {
                    list[existingIdx] = release
                    recordedRelease = true
                }
            } else {
                list.append(release)
                list.sort { ($0.publishedAt ?? $0.fetchedAt) < ($1.publishedAt ?? $1.fetchedAt) }
                if list.count > Self.maxReleasesPerSource {
                    list = Array(list.suffix(Self.maxReleasesPerSource))
                }
                recordedRelease = true
            }
            releaseHistory[sourceID] = list
        }

        if let latest = snapshots.last {
            let sameReleases = latest.sourceReleases.mapValues(\.releaseVersion) == snapshot.sourceReleases.mapValues(\.releaseVersion)
            let sameDigests = latest.sourceReleases.mapValues(\.contentDigest) == snapshot.sourceReleases.mapValues(\.contentDigest)
            let elapsed = snapshot.generatedAt.timeIntervalSince(latest.generatedAt)
            if sameReleases && sameDigests && latest.models == snapshot.models && elapsed < 12 * 3600 {
                return recordedRelease
            }
        }
        snapshots.append(snapshot)
        if snapshots.count > Self.maxSnapshots {
            snapshots = Array(snapshots.suffix(Self.maxSnapshots))
        }
        return true
    }

    public func previous(before current: MultiSourceBenchmarkSnapshot) -> MultiSourceBenchmarkSnapshot? {
        snapshots.last { snap in
            snap.generatedAt < current.generatedAt || snap.sourceReleases != current.sourceReleases
        }
    }
}

// MARK: - Saved Multi-Source Rosters & Comparisons

public struct SavedMultiSourceComparison: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var name: String
    public var modelIDs: [String]
    public var primarySourceID: BenchmarkSourceID
    public var primaryMetricID: String
    public var focusedMetricIDs: [String]
    public var createdAt: Date

    public init(
        id: UUID = UUID(),
        name: String,
        modelIDs: [String],
        primarySourceID: BenchmarkSourceID,
        primaryMetricID: String,
        focusedMetricIDs: [String] = [],
        createdAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.modelIDs = modelIDs
        self.primarySourceID = primarySourceID
        self.primaryMetricID = primaryMetricID
        self.focusedMetricIDs = focusedMetricIDs
        self.createdAt = createdAt
    }
}

public struct SavedPreferredRoster: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var name: String
    public var modelIDs: [String]
    public var baselineModelID: String?
    public var createdAt: Date

    public init(
        id: UUID = UUID(),
        name: String,
        modelIDs: [String],
        baselineModelID: String? = nil,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.modelIDs = modelIDs
        self.baselineModelID = baselineModelID
        self.createdAt = createdAt
    }
}
