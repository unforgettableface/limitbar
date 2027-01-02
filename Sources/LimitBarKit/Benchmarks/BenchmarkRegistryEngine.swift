import Foundation

// MARK: - Provider-Neutral Multi-Source Registry Merge & Incremental Refresh

public enum BenchmarkRegistryEngine {

    /// Builds a clean snapshot from multiple independent adapter ingest results, enforcing `policy`.
    /// Never invents cross-source averages, never infers score equivalence across different effort tiers,
    /// and never leaks restricted sources (such as Artificial Analysis) or unverified third-party rows into public mode.
    public static func buildSnapshot(
        from ingests: [BenchmarkSourceIngestResult],
        policy: BenchmarkGovernancePolicy = .publicDefault,
        generatedAt: Date = Date(),
        isFixtureSnapshot: Bool = false
    ) -> MultiSourceBenchmarkSnapshot {
        var snapshot = MultiSourceBenchmarkSnapshot(
            models: [],
            metrics: [:],
            sourceReleases: [:],
            generatedAt: generatedAt,
            isFixtureSnapshot: isFixtureSnapshot
        )
        for ingest in ingests {
            snapshot = merging(
                ingest: ingest,
                into: snapshot,
                policy: policy,
                generatedAt: generatedAt,
                isFixtureSnapshot: isFixtureSnapshot
            )
        }
        return snapshot
    }

    /// Incrementally updates a single source inside `existing` while keeping all other sources'
    /// models, observations, metadata, and release receipts completely intact.
    public static func merging(
        ingest: BenchmarkSourceIngestResult,
        into existing: MultiSourceBenchmarkSnapshot?,
        policy: BenchmarkGovernancePolicy = .publicDefault,
        generatedAt: Date = Date(),
        isFixtureSnapshot: Bool? = nil
    ) -> MultiSourceBenchmarkSnapshot {
        let base = existing ?? MultiSourceBenchmarkSnapshot(
            models: [],
            metrics: [:],
            sourceReleases: [:],
            generatedAt: generatedAt,
            isFixtureSnapshot: isFixtureSnapshot ?? false
        )

        // Governance gate: reject prohibited sources completely
        guard policy.permits(sourceID: ingest.sourceID, receipt: ingest.release.license) else {
            return scrub(base, policy: policy)
        }

        // 1. Replace metrics owned by `ingest.sourceID` while keeping all other sources' metrics
        var metrics = base.metrics.filter { $0.value.sourceID != ingest.sourceID }
        for metric in ingest.metrics {
            metrics[metric.id] = metric
        }

        // 2. Replace release metadata for `ingest.sourceID`
        var releases = base.sourceReleases
        releases[ingest.sourceID] = ingest.release

        // 3. Remove previous observations/metadata contributed by `ingest.sourceID` from existing models
        var recordsByID: [String: MutableModelBuilder] = [:]
        for model in base.models {
            let keptObs = model.observationsByMetricID.filter { $0.value.sourceID != ingest.sourceID }
            let keptMeta = (model.metadata?.sourceID == ingest.sourceID) ? nil : model.metadata
            var keptAliases = model.identity.rawSourceAliases
            keptAliases.removeValue(forKey: ingest.sourceID)

            // Drop model only if it has neither observations nor metadata left from any other source
            if keptObs.isEmpty && keptMeta == nil { continue }

            let cleanedIdentity = ModelVariantIdentity(
                canonicalID: model.identity.canonicalID,
                providerKey: model.identity.providerKey,
                providerDisplayName: model.identity.providerDisplayName,
                familyKey: model.identity.familyKey,
                familyTitle: model.identity.familyTitle,
                reasoningEffort: model.identity.reasoningEffort,
                executionMode: model.identity.executionMode,
                variantDisplayLabel: model.identity.variantDisplayLabel,
                provenanceQualifiers: model.identity.provenanceQualifiers,
                availability: model.identity.availability,
                rawSourceAliases: keptAliases
            )
            recordsByID[model.id] = MutableModelBuilder(
                identity: cleanedIdentity,
                metadata: keptMeta,
                observations: keptObs,
                legacyAAModelID: model.legacyAAModelID
            )
        }

        // 4. Separate family-level metadata entries (e.g. OpenRouter) from variant-level benchmark entries
        var familyMetadataByFamilyKey: [String: ModelMetadataRecord] = [:]
        for entry in ingest.entries {
            let permittedObs = entry.observations.filter { policy.permits(provenance: $0.provenance) }

            if entry.isFamilyLevelMetadata, let meta = entry.metadata {
                familyMetadataByFamilyKey[entry.identity.familyKey] = meta
                // Also ensure a family record exists if no benchmark variant exists yet
                if recordsByID.values.contains(where: { $0.identity.familyKey == entry.identity.familyKey }) {
                    continue
                }
            } else if permittedObs.isEmpty && entry.metadata == nil {
                continue
            }

            let cid = entry.identity.canonicalID
            if var existingBuilder = recordsByID[cid] {
                existingBuilder.mergeIdentity(entry.identity)
                for obs in permittedObs {
                    existingBuilder.observations[obs.metricID] = obs
                }
                if let meta = entry.metadata {
                    existingBuilder.metadata = meta
                }
                if let legacy = entry.legacyAAModelID {
                    existingBuilder.legacyAAModelID = legacy
                }
                recordsByID[cid] = existingBuilder
            } else {
                let obsDict = Dictionary(permittedObs.map { ($0.metricID, $0) }, uniquingKeysWith: { _, latest in latest })
                recordsByID[cid] = MutableModelBuilder(
                    identity: entry.identity,
                    metadata: entry.metadata,
                    observations: obsDict,
                    legacyAAModelID: entry.legacyAAModelID
                )
            }
        }

        // 5. Attach family-level metadata (context window, modalities, pass-through list pricing)
        //    to matching family variants WITHOUT copying or inferring any benchmark scores.
        if !familyMetadataByFamilyKey.isEmpty {
            for (cid, var builder) in recordsByID {
                if let famMeta = familyMetadataByFamilyKey[builder.identity.familyKey] {
                    let existingMatches = builder.metadata == nil || builder.metadata?.sourceID == ingest.sourceID
                    if existingMatches {
                        builder.metadata = famMeta
                        recordsByID[cid] = builder
                    }
                }
            }
        }

        // Also re-apply existing OpenRouter family metadata to newly ingested benchmark variants
        let existingFamilyMeta: [String: ModelMetadataRecord] = base.models.reduce(into: [:]) { acc, model in
            if let meta = model.metadata, meta.sourceID != ingest.sourceID, meta.matchedAtFamilyLevel {
                acc[model.identity.familyKey] = meta
            }
        }
        if !existingFamilyMeta.isEmpty {
            for (cid, var builder) in recordsByID where builder.metadata == nil {
                if let famMeta = existingFamilyMeta[builder.identity.familyKey] {
                    builder.metadata = famMeta
                    recordsByID[cid] = builder
                }
            }
        }

        let sortedModels = recordsByID.values
            .map { $0.build() }
            .sorted { a, b in
                if a.identity.providerKey != b.identity.providerKey {
                    return a.identity.providerKey < b.identity.providerKey
                }
                if a.identity.familyTitle != b.identity.familyTitle {
                    return a.identity.familyTitle.localizedStandardCompare(b.identity.familyTitle) == .orderedAscending
                }
                if a.identity.sortEffortRank != b.identity.sortEffortRank {
                    return a.identity.sortEffortRank < b.identity.sortEffortRank
                }
                return a.id < b.id
            }

        let merged = MultiSourceBenchmarkSnapshot(
            models: sortedModels,
            metrics: metrics,
            sourceReleases: releases,
            generatedAt: generatedAt,
            isFixtureSnapshot: isFixtureSnapshot ?? base.isFixtureSnapshot
        )
        return scrub(merged, policy: policy)
    }

    /// Removes any source, metric, or observation disallowed by `policy`.
    public static func scrub(
        _ snapshot: MultiSourceBenchmarkSnapshot,
        policy: BenchmarkGovernancePolicy = .publicDefault
    ) -> MultiSourceBenchmarkSnapshot {
        let allowedReleases = snapshot.sourceReleases.filter { policy.permits(sourceID: $0.key, receipt: $0.value.license) }
        let allowedSourceIDs = Set(allowedReleases.keys)
        let allowedMetrics = snapshot.metrics.filter { allowedSourceIDs.contains($0.value.sourceID) }

        let scrubbedModels: [UnifiedModelRecord] = snapshot.models.compactMap { model in
            let obs = model.observationsByMetricID.filter { _, o in
                allowedSourceIDs.contains(o.sourceID) && policy.permits(provenance: o.provenance)
            }
            let meta = model.metadata.flatMap { allowedSourceIDs.contains($0.sourceID) ? $0 : nil }
            guard !obs.isEmpty || meta != nil else { return nil }
            let aliases = model.identity.rawSourceAliases.filter { allowedSourceIDs.contains($0.key) }
            let cleanID = ModelVariantIdentity(
                canonicalID: model.identity.canonicalID,
                providerKey: model.identity.providerKey,
                providerDisplayName: model.identity.providerDisplayName,
                familyKey: model.identity.familyKey,
                familyTitle: model.identity.familyTitle,
                reasoningEffort: model.identity.reasoningEffort,
                executionMode: model.identity.executionMode,
                variantDisplayLabel: model.identity.variantDisplayLabel,
                provenanceQualifiers: model.identity.provenanceQualifiers,
                availability: model.identity.availability,
                rawSourceAliases: aliases
            )
            return UnifiedModelRecord(
                identity: cleanID,
                metadata: meta,
                observationsByMetricID: obs,
                legacyAAModelID: model.legacyAAModelID
            )
        }

        return MultiSourceBenchmarkSnapshot(
            schemaVersion: snapshot.schemaVersion,
            models: scrubbedModels,
            metrics: allowedMetrics,
            sourceReleases: allowedReleases,
            generatedAt: snapshot.generatedAt,
            isFixtureSnapshot: snapshot.isFixtureSnapshot
        )
    }

    private struct MutableModelBuilder {
        var identity: ModelVariantIdentity
        var metadata: ModelMetadataRecord?
        var observations: [String: BenchmarkObservation]
        var legacyAAModelID: String?

        mutating func mergeIdentity(_ incoming: ModelVariantIdentity) {
            var mergedAliases = identity.rawSourceAliases
            for (src, names) in incoming.rawSourceAliases {
                var list = mergedAliases[src] ?? []
                for n in names where !list.contains(n) { list.append(n) }
                mergedAliases[src] = list
            }
            var mergedQualifiers = identity.provenanceQualifiers
            for q in incoming.provenanceQualifiers where !mergedQualifiers.contains(q) {
                mergedQualifiers.append(q)
            }
            let mergedAvailability: ModelAvailabilityStatus = {
                if identity.availability != .unknown { return identity.availability }
                return incoming.availability
            }()
            identity = ModelVariantIdentity(
                canonicalID: identity.canonicalID,
                providerKey: identity.providerKey,
                providerDisplayName: identity.providerDisplayName,
                familyKey: identity.familyKey,
                familyTitle: identity.familyTitle,
                reasoningEffort: identity.reasoningEffort,
                executionMode: identity.executionMode,
                variantDisplayLabel: identity.variantDisplayLabel,
                provenanceQualifiers: mergedQualifiers,
                availability: mergedAvailability,
                rawSourceAliases: mergedAliases
            )
        }

        func build() -> UnifiedModelRecord {
            UnifiedModelRecord(
                identity: identity,
                metadata: metadata,
                observationsByMetricID: observations,
                legacyAAModelID: legacyAAModelID
            )
        }
    }
}

// MARK: - Provider -> Current/Older Family -> Independent Effort & Execution Mode Hierarchy

public enum MultiSourceHierarchyBuilder {
    public struct FamilyNode: Identifiable, Equatable, Sendable {
        public let id: String
        public let providerKey: String
        public let title: String
        public let availability: ModelAvailabilityStatus
        public let variants: [UnifiedModelRecord]
        public let topScore: Double?
        public let latestRelease: Date?

        public var linearEffortVariants: [UnifiedModelRecord] {
            variants.filter { $0.identity.executionMode != .persistent }
        }
        public var persistentVariants: [UnifiedModelRecord] {
            variants.filter { $0.identity.executionMode == .persistent }
        }
        public var allModelIDs: Set<String> { Set(variants.map(\.id)) }
        public func selectedCount(in selected: Set<String>) -> Int {
            variants.reduce(0) { $0 + (selected.contains($1.id) ? 1 : 0) }
        }
    }

    public struct ProviderNode: Identifiable, Equatable, Sendable {
        public let id: String
        public let displayName: String
        public let creatorName: String
        public let roomiesProviderID: ProviderID?
        public let isUsedInRoomies: Bool
        public let currentFamilies: [FamilyNode]
        public let olderOrUnknownFamilies: [FamilyNode]

        public var allFamilies: [FamilyNode] { currentFamilies + olderOrUnknownFamilies }
        public var allModelIDs: Set<String> {
            allFamilies.reduce(into: Set<String>()) { $0.formUnion($1.allModelIDs) }
        }
        public func selectedCount(in selected: Set<String>) -> Int {
            allModelIDs.intersection(selected).count
        }
    }

    public static func buildTree(
        snapshot: MultiSourceBenchmarkSnapshot,
        activeReadings: [ProviderReading],
        selectedIDs: Set<String>,
        focusedMetricID: String? = nil
    ) -> [ProviderNode] {
        let activeKeys = RosterHierarchyBuilder.activeCreatorKeys(from: activeReadings)
        let canonicalOrder = ["anthropic", "openai", "google", "xai", "deepseek", "qwen", "moonshot", "mistral", "meta"]
        let byProvider = Dictionary(grouping: snapshot.models, by: \.identity.providerKey)

        let nodes: [ProviderNode] = byProvider.map { providerKey, models in
            let creatorName = models.first?.identity.providerDisplayName ?? providerKey.capitalized
            let byFamily = Dictionary(grouping: models, by: \.identity.familyKey)
            let familyNodes: [FamilyNode] = byFamily.map { famKey, variants in
                let sortedVars = variants.sorted { a, b in
                    if a.identity.sortEffortRank != b.identity.sortEffortRank {
                        return a.identity.sortEffortRank < b.identity.sortEffortRank
                    }
                    return a.id < b.id
                }
                let title = sortedVars.first?.identity.familyTitle ?? famKey
                let availability: ModelAvailabilityStatus = {
                    if sortedVars.contains(where: { $0.identity.availability == .currentConsumer }) {
                        return .currentConsumer
                    }
                    if sortedVars.contains(where: { $0.identity.availability == .previewOrExperimental }) {
                        return .previewOrExperimental
                    }
                    if sortedVars.contains(where: { $0.identity.availability == .olderOrRetired }) {
                        return .olderOrRetired
                    }
                    return .unknown
                }()
                let topScore: Double? = focusedMetricID.flatMap { mid in
                    let metric = snapshot.metrics[mid]
                    let vals = sortedVars.compactMap { $0.value(for: mid) }
                    return (metric?.lowerIsBetter == true) ? vals.min() : vals.max()
                }
                let latest = sortedVars.compactMap(\.parsedReleaseDate).max()
                return FamilyNode(
                    id: famKey,
                    providerKey: providerKey,
                    title: title,
                    availability: availability,
                    variants: sortedVars,
                    topScore: topScore,
                    latestRelease: latest
                )
            }.sorted { a, b in
                let aSel = a.selectedCount(in: selectedIDs) > 0
                let bSel = b.selectedCount(in: selectedIDs) > 0
                if aSel != bSel { return aSel }
                if let lhs = a.topScore, let rhs = b.topScore, lhs != rhs {
                    let lower = focusedMetricID.flatMap { snapshot.metrics[$0]?.lowerIsBetter } ?? false
                    return lower ? lhs < rhs : lhs > rhs
                }
                return a.title.localizedStandardCompare(b.title) == .orderedAscending
            }

            let current = familyNodes.filter { $0.availability == .currentConsumer }
            let older = familyNodes.filter { $0.availability != .currentConsumer }

            return ProviderNode(
                id: providerKey,
                displayName: RosterHierarchyBuilder.displayName(forKey: providerKey, fallback: creatorName),
                creatorName: creatorName,
                roomiesProviderID: RosterHierarchyBuilder.roomiesProviderID(forKey: providerKey),
                isUsedInRoomies: activeKeys.contains(providerKey),
                currentFamilies: current,
                olderOrUnknownFamilies: older
            )
        }

        return nodes.sorted { a, b in
            if a.isUsedInRoomies != b.isUsedInRoomies { return a.isUsedInRoomies }
            let ia = canonicalOrder.firstIndex(of: a.id) ?? 999
            let ib = canonicalOrder.firstIndex(of: b.id) ?? 999
            if ia != ib { return ia < ib }
            return a.displayName.localizedStandardCompare(b.displayName) == .orderedAscending
        }
    }

    /// Filters models by selected reasoning effort tiers and an independent `includePersistent` toggle.
    /// Guarantees that selecting Medium-only NEVER leaks `Persistent` models (V36 clip 3 fix).
    public static func filterVariants(
        _ models: [UnifiedModelRecord],
        allowedEfforts: Set<CanonicalReasoningTier>?,
        includePersistent: Bool,
        includeUnspecifiedEffort: Bool = true
    ) -> [UnifiedModelRecord] {
        models.filter { model in
            if model.identity.executionMode == .persistent {
                return includePersistent
            }
            guard let allowedEfforts, !allowedEfforts.isEmpty else {
                return true
            }
            if let effort = model.identity.reasoningEffort {
                return allowedEfforts.contains(effort)
            }
            return includeUnspecifiedEffort
        }
    }

    /// Default variant for a family when a user taps a family directly:
    /// prefers Medium (or saved preference), falling back to standard/first linear variant (never auto-picking Persistent).
    public static func defaultVariant(
        in family: FamilyNode,
        preferredTier: CanonicalReasoningTier? = nil
    ) -> UnifiedModelRecord {
        let linear = family.linearEffortVariants
        let pool = linear.isEmpty ? family.variants : linear
        if let preferredTier, let hit = pool.first(where: { $0.identity.reasoningEffort == preferredTier }) {
            return hit
        }
        if let med = pool.first(where: { $0.identity.reasoningEffort == .medium }) { return med }
        if let high = pool.first(where: { $0.identity.reasoningEffort == .high }) { return high }
        return pool[0]
    }
}

// MARK: - Focused Single-Metric Bars, Same-Unit Radar, Section-Header Side-by-Side & Quota Insights

public enum MultiSourceDashboardProjection {

    public struct RankedBarRow: Identifiable, Equatable, Sendable {
        public var id: String { model.id }
        public let model: UnifiedModelRecord
        public let observation: BenchmarkObservation?
        public let isSelected: Bool
        public let meetsTarget: Bool?
    }

    public struct RadarProjection: Equatable, Sendable {
        public let sourceID: BenchmarkSourceID
        public let unit: BenchmarkUnit
        public let axes: [BenchmarkMetricDefinition]
        public let scaleMin: Double
        public let scaleMax: Double
        public let unavailableReason: String?

        public var canPlot: Bool { axes.count >= 3 && unavailableReason == nil }
    }

    public struct SideBySideMetricSection: Identifiable, Equatable, Sendable {
        public var id: String { metric.id }
        public let metric: BenchmarkMetricDefinition
        public let valuesByModelID: [String: BenchmarkObservation]
        public let bestModelIDs: Set<String>
    }

    public struct QuotaAwareInsight: Equatable, Sendable {
        public let recommendedModel: UnifiedModelRecord
        public let metric: BenchmarkMetricDefinition
        public let score: Double?
        public let roomiesContext: ModelRoomiesContext
        public let preferredIsConstrained: Bool
        public let constrainedSummary: String?
        public let alternativeModel: UnifiedModelRecord?
        public let alternativeSummary: String?
        public let listPriceMonthlyEstimate: Double?
        public let headline: String
        public let detail: String
    }

    /// Ranks models strictly on ONE chosen metric from ONE source.
    /// Absent values always sort last and stay `nil` (never zero).
    public static func rankedBars(
        snapshot: MultiSourceBenchmarkSnapshot,
        metricID: String,
        providerFilter: Set<String>?,
        selectedIDs: [String],
        allowedEfforts: Set<CanonicalReasoningTier>? = nil,
        includePersistent: Bool = true,
        minimumScore: Double? = nil
    ) -> [RankedBarRow] {
        guard let metric = snapshot.metrics[metricID] else { return [] }
        let selectedSet = Set(selectedIDs)

        var candidates = snapshot.models.filter { model in
            if selectedSet.contains(model.id) { return true }
            if let providerFilter, !providerFilter.isEmpty, !providerFilter.contains(model.identity.providerKey) {
                return false
            }
            return model.value(for: metricID) != nil
        }

        // Apply effort/persistent filter to unselected candidates while preserving explicitly chosen selections
        candidates = candidates.filter { model in
            if selectedSet.contains(model.id) { return true }
            return !MultiSourceHierarchyBuilder.filterVariants(
                [model],
                allowedEfforts: allowedEfforts,
                includePersistent: includePersistent
            ).isEmpty
        }

        let sorted = candidates.sorted { a, b in
            let va = a.value(for: metricID)
            let vb = b.value(for: metricID)
            switch (va, vb) {
            case let (x?, y?) where x != y:
                return metric.lowerIsBetter ? x < y : x > y
            case (_?, nil): return true
            case (nil, _?): return false
            default:
                return a.identity.displayTitle.localizedStandardCompare(b.identity.displayTitle) == .orderedAscending
            }
        }

        return sorted.map { model in
            let obs = model.observation(for: metricID)
            let meets: Bool? = {
                guard let minimumScore else { return nil }
                guard let val = obs?.value else { return false }
                return metric.lowerIsBetter ? val <= minimumScore : val >= minimumScore
            }()
            return RankedBarRow(
                model: model,
                observation: obs,
                isSelected: selectedSet.contains(model.id),
                meetsTarget: meets
            )
        }
    }

    /// Computes a radar projection ONLY across metrics from a SINGLE source sharing the exact same bounded unit
    /// (e.g. LiveBench 2.0's 7 suites on 0–100 points, or Epoch AI's % accuracy benchmarks).
    /// Incompatible units (e.g., Arena Bradley-Terry ratings vs 0–100 points) are strictly rejected.
    /// Absent values are NEVER plotted as zero: an axis is included only when finite for every selected model.
    public static func radarProjection(
        snapshot: MultiSourceBenchmarkSnapshot,
        models: [UnifiedModelRecord],
        sourceID: BenchmarkSourceID,
        focusedMetricIDs: [String]? = nil
    ) -> RadarProjection {
        guard !models.isEmpty else {
            return RadarProjection(
                sourceID: sourceID,
                unit: .points0To100,
                axes: [],
                scaleMin: 0,
                scaleMax: 100,
                unavailableReason: "Select models to display a radar profile."
            )
        }
        guard models.count <= 6 else {
            return RadarProjection(
                sourceID: sourceID,
                unit: .points0To100,
                axes: [],
                scaleMin: 0,
                scaleMax: 100,
                unavailableReason: "Select up to 6 models for the radar profile. All selected models stay visible in Side-by-side."
            )
        }

        var sourceMetrics = snapshot.metrics(for: sourceID).filter { metric in
            metric.id != "livebench:overall" && metric.unit.boundedRange != nil && !metric.unit.lowerIsBetter
        }
        if let focusedMetricIDs, !focusedMetricIDs.isEmpty {
            let focusSet = Set(focusedMetricIDs)
            let filtered = sourceMetrics.filter { focusSet.contains($0.id) }
            if !filtered.isEmpty { sourceMetrics = filtered }
        }

        guard let anchorUnit = sourceMetrics.first?.unit, let bounds = anchorUnit.boundedRange else {
            return RadarProjection(
                sourceID: sourceID,
                unit: snapshot.metrics(for: sourceID).first?.unit ?? .points0To100,
                axes: [],
                scaleMin: 0,
                scaleMax: 100,
                unavailableReason: "\(snapshot.sourceReleases[sourceID]?.license.sourceName ?? sourceID.rawValue) uses unbounded or incompatible units that cannot share a radar polygon. Use Bars or Side-by-side."
            )
        }

        let sharedAxes = sourceMetrics.filter { metric in
            guard metric.unit.isCompatibleForRadar(with: anchorUnit) else { return false }
            return models.allSatisfy { model in
                guard let v = model.value(for: metric.id), v.isFinite else { return false }
                return bounds.contains(v)
            }
        }

        guard sharedAxes.count >= 3 else {
            return RadarProjection(
                sourceID: sourceID,
                unit: anchorUnit,
                axes: sharedAxes,
                scaleMin: bounds.lowerBound,
                scaleMax: bounds.upperBound,
                unavailableReason: "Fewer than 3 shared same-scale axes are measured for every selected model. Absent scores are never plotted as zero."
            )
        }

        return RadarProjection(
            sourceID: sourceID,
            unit: anchorUnit,
            axes: sharedAxes,
            scaleMin: bounds.lowerBound,
            scaleMax: bounds.upperBound,
            unavailableReason: nil
        )
    }

    /// Builds section-header-above-values Side-by-side metric rows (no pinned left rail, V36 clip 1 fix).
    public static func sideBySideSections(
        snapshot: MultiSourceBenchmarkSnapshot,
        models: [UnifiedModelRecord],
        focusedMetricIDs: [String]
    ) -> [SideBySideMetricSection] {
        guard !models.isEmpty else { return [] }
        let orderedMetrics: [BenchmarkMetricDefinition] = {
            if !focusedMetricIDs.isEmpty {
                return focusedMetricIDs.compactMap { snapshot.metrics[$0] }
            }
            return snapshot.orderedSources.flatMap { snapshot.metrics(for: $0) }
        }()

        return orderedMetrics.compactMap { metric in
            var map: [String: BenchmarkObservation] = [:]
            var finiteVals: [(String, Double)] = []
            for model in models {
                if let obs = model.observation(for: metric.id) {
                    map[model.id] = obs
                    if let v = obs.value { finiteVals.append((model.id, v)) }
                }
            }
            // Show metric only if at least one selected model has an observation for it
            guard !finiteVals.isEmpty else { return nil }
            var winners = Set<String>()
            if finiteVals.count > 1 {
                let best = metric.lowerIsBetter
                    ? finiteVals.map(\.1).min()
                    : finiteVals.map(\.1).max()
                if let best {
                    for (id, v) in finiteVals where abs(v - best) < 0.0001 {
                        winners.insert(id)
                    }
                }
            }
            return SideBySideMetricSection(metric: metric, valuesByModelID: map, bestModelIDs: winners)
        }
    }

    /// Single decision-first Personal Quota Insight (V36 clip 4):
    /// Combines actual Roomies quota/reset state with the selected benchmark source & metric,
    /// keeping observed provider usage/plans strictly separated from API list prices and benchmark scores.
    public static func quotaInsight(
        snapshot: MultiSourceBenchmarkSnapshot,
        metricID: String,
        readings: [ProviderReading],
        preferences: ModelIntelligencePreferences,
        now: Date = Date(),
        macSilent: Bool = false
    ) -> QuotaAwareInsight? {
        guard let metric = snapshot.metrics[metricID] else { return nil }
        let bridge = RoomiesModelBridge(readings: readings, now: now, macSilent: macSilent)

        // Build candidate pool: preferred roster/comparison first, else current consumer models for tracked providers
        let activeProviders = RosterHierarchyBuilder.activeCreatorKeys(from: readings)
        let preferredIDs = Set((preferences.multiSourceComparisonIDs ?? []) + Array(preferences.roster))
        var candidates = snapshot.models.filter { preferredIDs.contains($0.id) && $0.value(for: metricID) != nil }
        if candidates.isEmpty {
            candidates = snapshot.models.filter {
                activeProviders.contains($0.identity.providerKey) && $0.value(for: metricID) != nil
            }
        }
        guard !candidates.isEmpty else { return nil }

        let ranked = candidates.sorted { a, b in
            guard let x = a.value(for: metricID), let y = b.value(for: metricID) else { return false }
            return metric.lowerIsBetter ? x < y : x > y
        }

        func contextFor(_ model: UnifiedModelRecord) -> ModelRoomiesContext {
            let synthetic = AAModel(
                id: model.id,
                name: model.identity.displayTitle,
                slug: model.identity.familyKey,
                model_creator: .init(id: model.identity.providerKey, name: model.identity.providerDisplayName)
            )
            return bridge.context(for: synthetic, preferences: preferences)
        }

        let topModel = ranked[0]
        let topCtx = contextFor(topModel)
        let topConstrained = (topCtx.poolState == .verifiedLow || topCtx.poolState == .verifiedExhausted)
        let constrainedText: String? = {
            guard topConstrained else { return nil }
            let name = topCtx.providerName ?? topModel.identity.providerDisplayName
            if topCtx.poolState == .verifiedExhausted {
                return "\(name) is exhausted" + (topCtx.resetCountdown.map { " · resets in \($0)" } ?? "")
            }
            if let rem = topCtx.bindingRemainingPercent {
                return "\(name) is low (\(QuotaFormat.percent(rem)) left)"
            }
            return "\(name) quota is low"
        }()

        // Find highest-scoring ready candidate
        let bestReady: (UnifiedModelRecord, ModelRoomiesContext)? = {
            for target in [PoolCapacityState.verifiedReady, .verifiedLow] {
                for cand in ranked {
                    let ctx = contextFor(cand)
                    if ctx.poolState == target {
                        return (cand, ctx)
                    }
                }
            }
            return (topModel, topCtx)
        }()

        guard let (recModel, recCtx) = bestReady else { return nil }
        let recScore = recModel.value(for: metricID)
        let workloadCost = recModel.listPriceWorkloadEstimate(for: preferences.activeWorkload)?.monthlyUSD

        // Find a useful cheaper/different-provider ready alternative
        let alternative = ranked.first { cand in
            guard cand.id != recModel.id else { return false }
            let ctx = contextFor(cand)
            guard ctx.poolState == .verifiedReady || ctx.poolState == nil else { return false }
            let candCost = cand.metadata?.blendedListPricePerMillionUSD
            let recCost = recModel.metadata?.blendedListPricePerMillionUSD
            if let c = candCost, let r = recCost, c < r * 0.7 { return true }
            return cand.identity.providerKey != recModel.identity.providerKey
        }

        let altSummary: String? = alternative.map { alt in
            let scoreText = metric.unit.format(alt.value(for: metricID))
            if let inp = alt.metadata?.listInputPricePerMillionUSD, let out = alt.metadata?.listOutputPricePerMillionUSD {
                return "\(alt.identity.displayTitle) (\(scoreText) · list \(BenchmarkUnit.usdPerMillionTokens.format(inp))/\(BenchmarkUnit.usdPerMillionTokens.format(out)))"
            }
            return "\(alt.identity.displayTitle) (\(scoreText))"
        }

        let headline = (topConstrained && recModel.id != topModel.id)
            ? "Switch recommended · \(recModel.identity.displayTitle)"
            : "Best ready now · \(recModel.identity.displayTitle)"

        var parts: [String] = []
        parts.append("\(metric.shortName) \(metric.unit.format(recScore))")
        if let rem = recCtx.bindingRemainingPercent {
            parts.append("\(QuotaFormat.percent(rem)) quota left")
        }
        if let reset = recCtx.resetCountdown {
            parts.append("resets in \(reset)")
        }
        if recCtx.isIncludedInActivePlan {
            parts.append("included in plan")
        } else if let mo = workloadCost {
            parts.append("est. API list \(String(format: "$%.0f/mo", mo))")
        }

        return QuotaAwareInsight(
            recommendedModel: recModel,
            metric: metric,
            score: recScore,
            roomiesContext: recCtx,
            preferredIsConstrained: topConstrained && recModel.id != topModel.id,
            constrainedSummary: (topConstrained && recModel.id != topModel.id) ? constrainedText : nil,
            alternativeModel: alternative,
            alternativeSummary: altSummary,
            listPriceMonthlyEstimate: workloadCost,
            headline: headline,
            detail: parts.joined(separator: " · ")
        )
    }
}
