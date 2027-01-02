import Foundation

// MARK: - Historical Snapshot Ring Buffer

public struct AACatalogHistory: Codable, Equatable, Sendable {
    public var snapshots: [AACatalog]
    public static let maxSnapshots = 20

    public init(snapshots: [AACatalog] = []) {
        self.snapshots = snapshots
    }

    /// Returns the most recent snapshot strictly older than `current` (by `fetchedAt` or content), if any.
    public func previous(before current: AACatalog) -> AACatalog? {
        snapshots.last { snap in
            snap.fetchedAt < current.fetchedAt || snap.indexVersion != current.indexVersion || snap.models != current.models
        }
    }

    /// Appends `snapshot` when content changed, version changed, or >12h elapsed since the latest stored snapshot.
    @discardableResult
    public mutating func record(_ snapshot: AACatalog) -> Bool {
        if let latest = snapshots.last {
            let contentSame = latest.models == snapshot.models && latest.indexVersion == snapshot.indexVersion
            let elapsed = snapshot.fetchedAt.timeIntervalSince(latest.fetchedAt)
            if contentSame && elapsed < 12 * 3600 {
                return false
            }
        }
        snapshots.append(snapshot)
        if snapshots.count > Self.maxSnapshots {
            snapshots = Array(snapshots.suffix(Self.maxSnapshots))
        }
        return true
    }
}

// MARK: - Published Comparison Selection

public enum PublishedComparisonSelection {
    /// A one-off column stays independent: collisions with saved columns are unavailable.
    public static func canReplace(_ oldID: String, with newID: String, in ids: [String], guestID: String?) -> Bool {
        if oldID == newID { return true }
        return guestID == oldID ? !ids.contains(newID) : guestID != newID
    }

    /// Materialize the displayed defaults only when a real change is made. Selecting a
    /// variant already in another column swaps positions instead of losing either model.
    public static func replacing(_ oldID: String, with newID: String, in ids: [String]) -> [String] {
        guard oldID != newID, let index = ids.firstIndex(of: oldID) else { return ids }
        var result = ids
        if let other = ids.firstIndex(of: newID) { result[other] = oldID }
        result[index] = newID
        return result
    }
}

// MARK: - Workload Cost, Pareto Frontier & Reasoning Diminishing Returns

public struct WorkloadCostEstimate: Equatable, Sendable {
    public let perRunUSD: Double
    public let dailyUSD: Double
    public let monthlyUSD: Double
    public let inputShareUSD: Double
    public let outputShareUSD: Double
}

public enum WorkloadCostEstimator {
    /// Computes API expenditure for `workload` ONLY when both input and output prices are present in AA data.
    /// Returns `nil` when either price is missing — never fabricates missing prices or substitutes Roomies `UsageCost`.
    public static func estimate(for model: AAModel, workload: RepresentativeWorkload) -> WorkloadCostEstimate? {
        guard let inRate = model.value(.inputPrice), let outRate = model.value(.outputPrice),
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

    /// Identifies non-dominated (Pareto-optimal) models maximizing `qualityMetricID` (or minimizing if `lowerIsBetter`)
    /// while minimizing `costEstimator` (e.g., monthly workload USD). Models missing either dimension are excluded.
    public static func paretoFrontier(
        models: [AAModel],
        qualityMetricID: String,
        costEstimator: (AAModel) -> Double?
    ) -> Set<String> {
        let desc = BenchmarkDescriptor.resolve(qualityMetricID)
        let points: [(id: String, q: Double, c: Double)] = models.compactMap { m in
            guard let rawQ = m.value(for: qualityMetricID), let c = costEstimator(m),
                  rawQ.isFinite, c.isFinite else { return nil }
            let q = desc.lowerIsBetter ? -rawQ : rawQ
            return (m.id, q, c)
        }
        var frontier = Set<String>()
        for p in points {
            let dominated = points.contains { other in
                other.id != p.id
                    && other.c <= p.c
                    && other.q >= p.q
                    && (other.c < p.c || other.q > p.q)
            }
            if !dominated { frontier.insert(p.id) }
        }
        return frontier
    }

    /// Speed-vs-intelligence Pareto frontier (maximize throughput `tok/s` AND maximize quality score).
    public static func speedParetoFrontier(
        models: [AAModel],
        qualityMetricID: String
    ) -> Set<String> {
        let desc = BenchmarkDescriptor.resolve(qualityMetricID)
        let points: [(id: String, q: Double, s: Double)] = models.compactMap { m in
            guard let rawQ = m.value(for: qualityMetricID), let spd = m.value(.speed),
                  rawQ.isFinite, spd.isFinite else { return nil }
            let q = desc.lowerIsBetter ? -rawQ : rawQ
            return (m.id, q, spd)
        }
        var frontier = Set<String>()
        for p in points {
            let dominated = points.contains { other in
                other.id != p.id
                    && other.s >= p.s
                    && other.q >= p.q
                    && (other.s > p.s || other.q > p.q)
            }
            if !dominated { frontier.insert(p.id) }
        }
        return frontier
    }

    public struct ReasoningStep: Identifiable, Equatable, Sendable {
        public var id: String { model.id }
        public let model: AAModel
        public let variantLabel: String
        public let effortRank: Int
        public let score: Double?
        public let monthlyCostUSD: Double?
        public let speedTokPerSec: Double?
        public let deltaScoreFromPrevious: Double?
        public let costMultiplierFromPrevious: Double?
        public let speedMultiplierFromPrevious: Double?
    }

    public struct ReasoningFamilyCurve: Identifiable, Equatable, Sendable {
        public var id: String { familyKey }
        public let familyKey: String
        public let familyTitle: String
        public let creatorName: String
        public let steps: [ReasoningStep]
    }

    /// Groups models sharing a reasoning family key with >= 2 distinct variants, sorted by effort/cost,
    /// exposing marginal score gain vs cost and speed multipliers between reasoning levels.
    public static func reasoningCurves(
        in models: [AAModel],
        metricID: String,
        workload: RepresentativeWorkload
    ) -> [ReasoningFamilyCurve] {
        var grouped: [String: (title: String, creator: String, items: [(AAModel, ReasoningVariantInfo)])] = [:]
        for m in models {
            let info = m.reasoningVariant
            var bucket = grouped[info.familyKey] ?? (info.familyTitle, m.model_creator.name, [])
            bucket.items.append((m, info))
            grouped[info.familyKey] = bucket
        }

        let desc = BenchmarkDescriptor.resolve(metricID)
        var curves: [ReasoningFamilyCurve] = []
        for (key, bucket) in grouped where bucket.items.count >= 2 {
            let ordered = bucket.items.sorted { a, b in
                let ra = a.1.effortRank ?? 99
                let rb = b.1.effortRank ?? 99
                if ra != rb { return ra < rb }
                let ca = estimate(for: a.0, workload: workload)?.monthlyUSD ?? Double.greatestFiniteMagnitude
                let cb = estimate(for: b.0, workload: workload)?.monthlyUSD ?? Double.greatestFiniteMagnitude
                if ca != cb { return ca < cb }
                return a.0.name.localizedStandardCompare(b.0.name) == .orderedAscending
            }
            var steps: [ReasoningStep] = []
            for (idx, pair) in ordered.enumerated() {
                let m = pair.0
                let score = m.value(for: metricID)
                let cost = estimate(for: m, workload: workload)?.monthlyUSD
                let speed = m.value(.speed)
                var dScore: Double? = nil
                var costMult: Double? = nil
                var speedMult: Double? = nil
                if idx > 0 {
                    let prev = steps[idx - 1]
                    if let s = score, let ps = prev.score {
                        dScore = desc.lowerIsBetter ? (ps - s) : (s - ps)
                    }
                    if let c = cost, let pc = prev.monthlyCostUSD, pc > 0.0001 {
                        costMult = c / pc
                    }
                    if let sp = speed, let psp = prev.speedTokPerSec, psp > 0.0001 {
                        speedMult = sp / psp
                    }
                }
                steps.append(ReasoningStep(
                    model: m,
                    variantLabel: pair.1.variantLabel ?? "Base",
                    effortRank: pair.1.effortRank ?? idx,
                    score: score,
                    monthlyCostUSD: cost,
                    speedTokPerSec: speed,
                    deltaScoreFromPrevious: dScore,
                    costMultiplierFromPrevious: costMult,
                    speedMultiplierFromPrevious: speedMult
                ))
            }
            curves.append(ReasoningFamilyCurve(
                familyKey: key,
                familyTitle: bucket.title,
                creatorName: bucket.creator,
                steps: steps
            ))
        }
        return curves.sorted { $0.familyTitle.localizedStandardCompare($1.familyTitle) == .orderedAscending }
    }
}

// MARK: - Living Intelligence: Snapshot Diffs & Release Radar

public struct MethodologyShift: Equatable, Sendable {
    public let fromVersion: Double
    public let toVersion: Double
}

public struct ModelPriceChange: Identifiable, Equatable, Sendable {
    public var id: String { "\(model.id)|\(metric.rawValue)" }
    public let model: AAModel
    public let metric: IntelligenceMetric
    public let oldPrice: Double
    public let newPrice: Double
    public let isInUserScope: Bool
    public var percentChange: Double? {
        guard oldPrice > 0 else { return nil }
        return ((newPrice - oldPrice) / oldPrice) * 100.0
    }
    public var isDrop: Bool { newPrice < oldPrice }
}

public struct ModelMetricChange: Identifiable, Equatable, Sendable {
    public var id: String { "\(model.id)|\(benchmarkID)" }
    public let model: AAModel
    public let benchmarkID: String
    public let oldValue: Double
    public let newValue: Double
    public let isMethodologyShift: Bool
    public var signedDelta: Double {
        let desc = BenchmarkDescriptor.resolve(benchmarkID)
        return desc.lowerIsBetter ? (oldValue - newValue) : (newValue - oldValue)
    }
}

public enum ReleaseVerdict: String, Equatable, Sendable {
    case frontierUpgrade
    case valueAlternative
    case variantOfRosterFamily
    case belowRosterFrontier

    public var title: String {
        switch self {
        case .frontierUpgrade: "Beats your roster"
        case .valueAlternative: "Smarter value / speed"
        case .variantOfRosterFamily: "New variant of yours"
        case .belowRosterFrontier: "Below roster frontier"
        }
    }

    public var priority: Int {
        switch self {
        case .frontierUpgrade: 0
        case .valueAlternative: 1
        case .variantOfRosterFamily: 2
        case .belowRosterFrontier: 3
        }
    }
}

public struct ReleaseEvaluation: Identifiable, Equatable, Sendable {
    public var id: String { model.id }
    public let model: AAModel
    public let verdict: ReleaseVerdict
    public let isNewlyAddedToCatalog: Bool
    /// Directional deltas vs user's baseline model (positive = better than baseline).
    public let deltasVsBaseline: [String: Double]
    /// Directional deltas vs best model in user's roster (positive = beats roster best).
    public let deltasVsRosterBest: [String: Double]
    public let workloadCostRatioVsBaseline: Double?
    public let speedRatioVsBaseline: Double?
    public let headlineReason: String
}

public struct CatalogDiffReport: Equatable, Sendable {
    public let methodologyChanged: MethodologyShift?
    public let newBenchmarkIDs: [String]
    public let newModelIDs: Set<String>
    public let priceChanges: [ModelPriceChange]
    public let metricMovements: [ModelMetricChange]
    public let releaseEvaluations: [ReleaseEvaluation]

    public var frontierUpgrades: [ReleaseEvaluation] {
        releaseEvaluations.filter { $0.verdict == .frontierUpgrade }
    }
    public var valueAlternatives: [ReleaseEvaluation] {
        releaseEvaluations.filter { $0.verdict == .valueAlternative }
    }
    public var familyVariants: [ReleaseEvaluation] {
        releaseEvaluations.filter { $0.verdict == .variantOfRosterFamily }
    }
    public var belowFrontier: [ReleaseEvaluation] {
        releaseEvaluations.filter { $0.verdict == .belowRosterFrontier }
    }
    public var hasMeaningfulChanges: Bool {
        methodologyChanged != nil
            || !newBenchmarkIDs.isEmpty
            || !priceChanges.filter(\.isInUserScope).isEmpty
            || !metricMovements.isEmpty
            || !frontierUpgrades.isEmpty
            || !valueAlternatives.isEmpty
            || !familyVariants.isEmpty
    }

    public var digestID: String {
        let m = methodologyChanged.map { "\($0.fromVersion)-\($0.toVersion)" } ?? "same"
        let r = frontierUpgrades.map(\.id).prefix(5).joined(separator: ",")
        let p = priceChanges.prefix(5).map(\.id).joined(separator: ",")
        return "\(m)|\(newBenchmarkIDs.count)|\(r)|\(p)"
    }
}

public enum CatalogDiffEngine {
    public static func analyze(
        current: AACatalog,
        previous: AACatalog?,
        preferences: ModelIntelligencePreferences,
        now: Date = Date(),
        recentWindowDays: Int = 60
    ) -> CatalogDiffReport {
        let userScope = preferences.roster.union(preferences.watchlist)
        let prioritized = preferences.visiblePrioritizedBenchmarks.map(\.id)
        let qualityPriority = prioritized.filter { BenchmarkDescriptor.resolve($0).category == .quality }
        let primaryMetricID = qualityPriority.first ?? prioritized.first ?? IntelligenceMetric.intelligence.rawValue
        let workload = preferences.activeWorkload
        let baselineModel = preferences.effectiveBaselineID(in: current).flatMap { current.model(id: $0) }
        let rosterModels = current.models.filter { preferences.roster.contains($0.id) }
        let rosterFamilies = Set(rosterModels.map { $0.reasoningVariant.familyKey })

        var methodology: MethodologyShift? = nil
        var newBenchmarks: [String] = []
        var newModelIDs = Set<String>()
        var priceChanges: [ModelPriceChange] = []
        var metricMovements: [ModelMetricChange] = []

        if let previous {
            if current.indexVersion != previous.indexVersion {
                methodology = MethodologyShift(fromVersion: previous.indexVersion, toVersion: current.indexVersion)
            }
            let prevBenchIDs = Set(previous.availableBenchmarks().map(\.id))
            let curBenchIDs = Set(current.availableBenchmarks().map(\.id))
            newBenchmarks = curBenchIDs.subtracting(prevBenchIDs).sorted()

            let prevByID = Dictionary(uniqueKeysWithValues: previous.models.map { ($0.id, $0) })
            newModelIDs = Set(current.models.map(\.id)).subtracting(prevByID.keys)

            for m in current.models {
                guard let old = prevByID[m.id] else { continue }
                let inScope = userScope.contains(m.id)
                for pm in [IntelligenceMetric.inputPrice, .outputPrice] {
                    if let ov = old.value(pm), let nv = m.value(pm), abs(nv - ov) > 0.0001 {
                        if inScope || nv < ov {
                            priceChanges.append(ModelPriceChange(model: m, metric: pm, oldPrice: ov, newPrice: nv, isInUserScope: inScope))
                        }
                    }
                }
                if inScope {
                    for bid in prioritized {
                        if let ov = old.value(for: bid), let nv = m.value(for: bid), abs(nv - ov) > 0.05 {
                            metricMovements.append(ModelMetricChange(
                                model: m,
                                benchmarkID: bid,
                                oldValue: ov,
                                newValue: nv,
                                isMethodologyShift: methodology != nil
                            ))
                        }
                    }
                }
            }
            priceChanges.sort { a, b in
                if a.isInUserScope != b.isInUserScope { return a.isInUserScope }
                if a.isDrop != b.isDrop { return a.isDrop }
                return a.model.name < b.model.name
            }
        }

        // Release radar: recent releases (within window) or newly appeared in catalog since previous snapshot.
        let cutoff = now.addingTimeInterval(-Double(recentWindowDays) * 86_400)
        let candidates = current.models.filter { m in
            guard !preferences.roster.contains(m.id) else { return false }
            if newModelIDs.contains(m.id) { return true }
            if let d = m.parsedReleaseDate, d >= cutoff { return true }
            return false
        }

        let baselineCost = baselineModel.flatMap { WorkloadCostEstimator.estimate(for: $0, workload: workload)?.monthlyUSD }
        let baselineSpeed = baselineModel?.value(.speed)

        var evaluations: [ReleaseEvaluation] = []
        for m in candidates {
            var dBase: [String: Double] = [:]
            var dBest: [String: Double] = [:]
            for bid in prioritized {
                if let b = baselineModel, let d = AACatalog.directionalDelta(model: m, vs: b, benchmarkID: bid) {
                    dBase[bid] = d
                }
                if let d = current.rosterDelta(for: m, roster: preferences.roster, benchmarkID: bid) {
                    dBest[bid] = d
                }
            }

            let mCost = WorkloadCostEstimator.estimate(for: m, workload: workload)?.monthlyUSD
            let costRatio: Double? = {
                guard let mc = mCost, let bc = baselineCost, bc > 0.0001 else { return nil }
                return mc / bc
            }()
            let speedRatio: Double? = {
                guard let ms = m.value(.speed), let bs = baselineSpeed, bs > 0.0001 else { return nil }
                return ms / bs
            }()

            let beatsRosterOnQuality = qualityPriority.contains { (dBest[$0] ?? -1) > 0.05 }
            let primaryDeltaVsBase = dBase[primaryMetricID]
            let isNearBase = (primaryDeltaVsBase ?? -999) >= -2.5
            let isCheaper = (costRatio ?? 99) <= 0.75
            let isFaster = (speedRatio ?? 0) >= 1.4
            let isSameFamily = rosterFamilies.contains(m.reasoningVariant.familyKey)

            let verdict: ReleaseVerdict
            let reason: String
            if beatsRosterOnQuality {
                verdict = .frontierUpgrade
                if let bid = qualityPriority.first(where: { (dBest[$0] ?? -1) > 0.05 }),
                   let d = dBest[bid] {
                    let title = BenchmarkDescriptor.resolve(bid).shortTitle
                    reason = "+\(d.formatted(.number.precision(.fractionLength(0...1)))) \(title) vs roster best"
                } else {
                    reason = "Beats your roster on prioritized benchmarks"
                }
            } else if isNearBase && (isCheaper || isFaster) {
                verdict = .valueAlternative
                var parts: [String] = []
                if isCheaper, let cr = costRatio {
                    parts.append("\(Int(((1.0 - cr) * 100).rounded()))% cheaper")
                }
                if isFaster, let sr = speedRatio {
                    parts.append("\(String(format: "%.1f", sr))× faster")
                }
                reason = parts.joined(separator: " · ") + " vs baseline"
            } else if isSameFamily {
                verdict = .variantOfRosterFamily
                reason = "New variant in \(m.reasoningVariant.familyTitle) family"
            } else {
                verdict = .belowRosterFrontier
                if let d = dBest[primaryMetricID] {
                    let title = BenchmarkDescriptor.resolve(primaryMetricID).shortTitle
                    reason = "\(d >= 0 ? "+" : "")\(d.formatted(.number.precision(.fractionLength(0...1)))) \(title) vs roster best"
                } else {
                    reason = "Outside your current frontier"
                }
            }

            evaluations.append(ReleaseEvaluation(
                model: m,
                verdict: verdict,
                isNewlyAddedToCatalog: newModelIDs.contains(m.id),
                deltasVsBaseline: dBase,
                deltasVsRosterBest: dBest,
                workloadCostRatioVsBaseline: costRatio,
                speedRatioVsBaseline: speedRatio,
                headlineReason: reason
            ))
        }

        evaluations.sort { a, b in
            if a.verdict.priority != b.verdict.priority { return a.verdict.priority < b.verdict.priority }
            let ad = a.model.release_date ?? ""
            let bd = b.model.release_date ?? ""
            if ad != bd { return ad > bd }
            return a.model.name.localizedStandardCompare(b.model.name) == .orderedAscending
        }

        return CatalogDiffReport(
            methodologyChanged: methodology,
            newBenchmarkIDs: newBenchmarks,
            newModelIDs: newModelIDs,
            priceChanges: priceChanges,
            metricMovements: metricMovements,
            releaseEvaluations: evaluations
        )
    }
}

// MARK: - Roomies Quota, Subscription & Usage Bridge

public struct ModelRoomiesContext: Equatable, Sendable {
    public let providerID: ProviderID?
    public let providerName: String?
    public let poolState: PoolCapacityState?
    public let confidence: TelemetryConfidence
    public let bindingRemainingPercent: Double?
    public let bindingWindowLabel: String?
    public let resetCountdown: String?
    public let matchingModelWindow: ModelAllowanceItem?
    public let planSummary: String?
    public let planMonthlyUSD: Double?
    public let weekActualUsageUSD: Double?
    public let weekActualTokens: Int?
    public let isIncludedInActivePlan: Bool
}

public struct ReadyNowRecommendation: Equatable, Sendable {
    public let model: AAModel
    public let context: ModelRoomiesContext
    public let preferredModelIsConstrained: Bool
    public let constrainedReason: String?
}

public struct RoomiesModelBridge: Sendable {
    private let poolsByID: [ProviderID: EvaluatedPool]
    private let modelAllowances: [ModelAllowanceItem]
    private let now: Date

    public init(readings: [ProviderReading], now: Date = Date(), macSilent: Bool = false, policy: FreshnessPolicy = .standard) {
        let pools = AmbientIntelligence.evaluatePools(readings: readings, now: now, macSilent: macSilent, policy: policy)
        self.poolsByID = Dictionary(uniqueKeysWithValues: pools.map { ($0.id, $0) })
        self.modelAllowances = AmbientIntelligence.modelAvailability(readings: readings, now: now, macSilent: macSilent, policy: policy)
        self.now = now
    }

    public func inferredProviderID(for model: AAModel, preferences: ModelIntelligencePreferences) -> ProviderID? {
        if let explicit = preferences.providerLinks[model.id] { return explicit }
        let c = "\(model.model_creator.id) \(model.model_creator.name)".lowercased()
        let n = model.name.lowercased()
        if c.contains("anthropic") || n.contains("claude") {
            return poolsByID[.claude] != nil ? .claude : .claude
        }
        if c.contains("openai") || n.contains("gpt-") || n.hasPrefix("o3") || n.hasPrefix("o4") {
            return .codex
        }
        if c.contains("google") || n.contains("gemini") {
            if poolsByID[.gemini] != nil { return .gemini }
            if poolsByID[.geminiApp] != nil { return .geminiApp }
            return .gemini
        }
        if c.contains("xai") || c.contains("x.ai") || n.contains("grok") {
            if poolsByID[.grok] != nil { return .grok }
            if poolsByID[.grokBot] != nil { return .grokBot }
            return .grok
        }
        if c.contains("github") || n.contains("copilot") { return .copilot }
        if c.contains("cursor") { return .cursor }
        if c.contains("kiro") { return .kiro }
        if c.contains("amp") { return .amp }
        if poolsByID[.openRouter] != nil { return .openRouter }
        return nil
    }

    public func context(for model: AAModel, preferences: ModelIntelligencePreferences) -> ModelRoomiesContext {
        let pid = inferredProviderID(for: model, preferences: preferences)
        guard let pid, let pool = poolsByID[pid] else {
            return ModelRoomiesContext(
                providerID: pid, providerName: nil, poolState: nil, confidence: .unavailable,
                bindingRemainingPercent: nil, bindingWindowLabel: nil, resetCountdown: nil,
                matchingModelWindow: nil, planSummary: nil, planMonthlyUSD: nil,
                weekActualUsageUSD: nil, weekActualTokens: nil, isIncludedInActivePlan: false
            )
        }
        let q = pool.reading.quota
        let modelLower = model.name.lowercased()
        let matchingWindow = modelAllowances.first { item in
            guard item.providerID == pid else { return false }
            let wl = item.modelLabel.lowercased()
            if modelLower.contains("opus") && wl.contains("opus") { return true }
            if modelLower.contains("sonnet") && wl.contains("sonnet") { return true }
            if modelLower.contains("haiku") && wl.contains("haiku") { return true }
            if modelLower.contains("flash") && wl.contains("flash") { return true }
            if modelLower.contains("pro") && wl.contains("pro") { return true }
            if pid == .gemini && wl.contains("gemini") { return true }
            return false
        }
        let resetCountdown = (matchingWindow?.resetsAt ?? pool.bindingWindow?.effectiveReset).flatMap { r -> String? in
            let diff = r.timeIntervalSince(now)
            return diff > 0 ? QuotaFormat.duration(diff) : nil
        }
        let hasDaily = q.windows.contains { $0.period == .day }
        let planVal = UsageCost.planValuation(vendorRaw: pid.rawValue, plan: q.plan ?? "", hasDailyWindow: hasDaily)
        let synced = SyncedUsageSummary.from(balances: q.balances)
        let access = preferences.accessOverrides[model.id]
        let isIncluded = access == .subscription || (access == nil && planVal != nil && !(planVal?.isFreeQuota ?? true) && pool.capacityState != nil)

        return ModelRoomiesContext(
            providerID: pid,
            providerName: q.name,
            poolState: pool.capacityState,
            confidence: pool.confidence,
            bindingRemainingPercent: matchingWindow?.remainingPercent ?? pool.bindingRemainingPercent,
            bindingWindowLabel: matchingWindow?.modelLabel ?? pool.bindingWindow?.label,
            resetCountdown: resetCountdown,
            matchingModelWindow: matchingWindow,
            planSummary: q.plan ?? planVal?.inferredTierName,
            planMonthlyUSD: planVal?.monthly,
            weekActualUsageUSD: synced?.weekUSD,
            weekActualTokens: synced?.weekTokens,
            isIncludedInActivePlan: isIncluded
        )
    }

    /// Selects the highest-scoring model in the user's roster whose Roomies pool is currently `.verifiedReady`,
    /// flagging if the user's preferred baseline/top model is low or exhausted right now.
    public func bestAvailableNow(in catalog: AACatalog, preferences: ModelIntelligencePreferences) -> ReadyNowRecommendation? {
        let rosterModels = catalog.models.filter { preferences.roster.contains($0.id) }
        guard !rosterModels.isEmpty else { return nil }
        let primaryID = preferences.visiblePrioritizedBenchmarks.first(where: { $0.category == .quality })?.id
            ?? IntelligenceMetric.intelligence.rawValue
        let ranked = catalog.sorted(rosterModels, benchmarkID: primaryID)

        let baselineOrTop = preferences.effectiveBaselineID(in: catalog).flatMap { catalog.model(id: $0) } ?? ranked.first
        let topCtx = baselineOrTop.map { context(for: $0, preferences: preferences) }
        let topConstrained: Bool = {
            guard let state = topCtx?.poolState else { return false }
            return state == .verifiedLow || state == .verifiedExhausted
        }()
        let constrainedReason: String? = {
            guard topConstrained, let model = baselineOrTop, let ctx = topCtx else { return nil }
            let name = ctx.providerName ?? model.model_creator.name
            if ctx.poolState == .verifiedExhausted {
                return "\(name) is exhausted" + (ctx.resetCountdown.map { " · resets in \($0)" } ?? "")
            }
            if let rem = ctx.bindingRemainingPercent {
                return "\(name) is low (\(QuotaFormat.percent(rem)) left)"
            }
            return "\(name) is low"
        }()

        // Prefer verifiedReady models first; fall back to verifiedLow if none are ready.
        for targetState in [PoolCapacityState.verifiedReady, .verifiedLow] {
            for candidate in ranked {
                let ctx = context(for: candidate, preferences: preferences)
                if ctx.poolState == targetState {
                    return ReadyNowRecommendation(
                        model: candidate,
                        context: ctx,
                        preferredModelIsConstrained: topConstrained && baselineOrTop?.id != candidate.id,
                        constrainedReason: topConstrained && baselineOrTop?.id != candidate.id ? constrainedReason : nil
                    )
                }
            }
        }
        return nil
    }
}

// MARK: - Provider -> Model Family -> Reasoning Level Hierarchy & Auto-Selection

public enum RosterHierarchyBuilder {
    public struct FamilyNode: Identifiable, Equatable, Sendable {
        public let id: String
        public let title: String
        public let variants: [AAModel]
        public let topScore: Double?
        public let latestRelease: Date?

        public var hasMultipleVariantsOrTier: Bool {
            variants.count > 1 || variants.first?.reasoningVariant.isDistinctVariant == true
        }
        public var allModelIDs: Set<String> { Set(variants.map(\.id)) }
        public func selectedCount(in roster: Set<String>) -> Int {
            variants.reduce(0) { $0 + (roster.contains($1.id) ? 1 : 0) }
        }
    }

    public struct ProviderNode: Identifiable, Equatable, Sendable {
        public let id: String
        public let displayName: String
        public let creatorName: String
        public let roomiesProviderID: ProviderID?
        public let isUsedInRoomies: Bool
        public let families: [FamilyNode]

        public var allModelIDs: Set<String> {
            families.reduce(into: Set<String>()) { $0.formUnion($1.allModelIDs) }
        }
        public func selectedCount(in roster: Set<String>) -> Int {
            allModelIDs.intersection(roster).count
        }
    }

    private static let nicheFamilyTokens: Set<String> = [
        "fable", "ultra", "nano", "lite", "mini", "haiku", "preview", "experimental"
    ]

    public static func creatorKey(for model: AAModel) -> String {
        let combined = "\(model.model_creator.id) \(model.model_creator.name)".lowercased()
        if combined.contains("anthropic") { return "anthropic" }
        if combined.contains("openai") { return "openai" }
        if combined.contains("google") { return "google" }
        if combined.contains("xai") || combined.contains("x.ai") { return "xai" }
        return model.model_creator.id.lowercased()
    }

    public static func displayName(forKey key: String, fallback: String) -> String {
        switch key {
        case "anthropic": "Claude"
        case "openai": "ChatGPT"
        case "google": "Gemini"
        case "xai": "Grok"
        default: fallback
        }
    }

    public static func roomiesProviderID(forKey key: String) -> ProviderID? {
        switch key {
        case "anthropic": .claude
        case "openai": .codex
        case "google": .gemini
        case "xai": .grok
        default: nil
        }
    }

    /// Detects active AI lab creator keys from the user's tracked Roomies provider readings.
    public static func activeCreatorKeys(from readings: [ProviderReading]) -> Set<String> {
        let inactive: Set<ProviderStatus> = [.disabled, .missing, .signedOut]
        let measurable = readings.filter { $0.quota.kind != .accountFree }
        let active = measurable.filter { !inactive.contains($0.quota.status) }
        let pool = active.isEmpty ? measurable : active
        var keys = Set<String>()
        var sawRouter = false
        for r in pool {
            switch r.quota.id {
            case .claude, .duet: keys.insert("anthropic")
            case .codex: keys.insert("openai")
            case .gemini, .geminiApp: keys.insert("google")
            case .grok, .grokBot: keys.insert("xai")
            case .cursor, .copilot, .amp, .kiro, .openRouter: sawRouter = true
            default: break
            }
        }
        if keys.isEmpty && sawRouter {
            keys = ["anthropic", "openai", "google"]
        }
        return keys
    }

    public static func buildTree(
        catalog: AACatalog,
        activeReadings: [ProviderReading],
        preferences: ModelIntelligencePreferences,
        primaryMetricID: String = IntelligenceMetric.intelligence.rawValue
    ) -> [ProviderNode] {
        let activeKeys = activeCreatorKeys(from: activeReadings)
        let byProvider = Dictionary(grouping: catalog.models, by: creatorKey(for:))
        let canonicalOrder = ["anthropic", "openai", "google", "xai"]

        let nodes: [ProviderNode] = byProvider.map { key, models in
            let creatorName = models.first?.model_creator.name ?? key.capitalized
            let byFamily = Dictionary(grouping: models, by: { $0.reasoningVariant.familyKey })
            let familyNodes: [FamilyNode] = byFamily.map { famKey, variants in
                let sortedVars = variants.sorted { a, b in
                    let ra = a.reasoningVariant.effortRank ?? -1
                    let rb = b.reasoningVariant.effortRank ?? -1
                    if ra != rb { return ra < rb }
                    return (a.value(for: primaryMetricID) ?? -1) > (b.value(for: primaryMetricID) ?? -1)
                }
                let title = sortedVars.first?.reasoningVariant.familyTitle ?? famKey
                let topScore = sortedVars.compactMap { $0.value(for: primaryMetricID) }.max()
                let latest = sortedVars.compactMap(\.parsedReleaseDate).max()
                return FamilyNode(id: famKey, title: title, variants: sortedVars, topScore: topScore, latestRelease: latest)
            }.sorted { a, b in
                let aSel = a.selectedCount(in: preferences.roster) > 0
                let bSel = b.selectedCount(in: preferences.roster) > 0
                if aSel != bSel { return aSel }
                let da = a.latestRelease ?? .distantPast
                let db = b.latestRelease ?? .distantPast
                if da != db { return da > db }
                return (a.topScore ?? -1) > (b.topScore ?? -1)
            }

            return ProviderNode(
                id: key,
                displayName: displayName(forKey: key, fallback: creatorName),
                creatorName: creatorName,
                roomiesProviderID: roomiesProviderID(forKey: key),
                isUsedInRoomies: activeKeys.contains(key),
                families: familyNodes
            )
        }

        return nodes.sorted { a, b in
            if a.isUsedInRoomies != b.isUsedInRoomies { return a.isUsedInRoomies }
            let aIdx = canonicalOrder.firstIndex(of: a.id) ?? 999
            let bIdx = canonicalOrder.firstIndex(of: b.id) ?? 999
            if a.isUsedInRoomies && aIdx != bIdx { return aIdx < bIdx }
            let aSel = a.selectedCount(in: preferences.roster) > 0
            let bSel = b.selectedCount(in: preferences.roster) > 0
            if aSel != bSel { return aSel }
            if aIdx != bIdx { return aIdx < bIdx }
            return a.displayName.localizedCaseInsensitiveCompare(b.displayName) == .orderedAscending
        }
    }

    public static func availableTiers(in catalog: AACatalog) -> [CanonicalReasoningTier] {
        let present = Set(catalog.models.map { $0.reasoningVariant.canonicalTier })
        return CanonicalReasoningTier.allCases.filter { present.contains($0) }
    }

    public static func isNicheFamily(_ family: FamilyNode) -> Bool {
        let words = family.title.lowercased().split { !($0.isLetter || $0.isNumber) }.map(String.init)
        return words.contains { nicheFamilyTokens.contains($0) }
    }

    /// Variants of `family` that are not disabled by the user's reasoning-tier preferences.
    /// Falls back to every variant when the whole family sits in disabled tiers.
    public static func enabledVariants(in family: FamilyNode, preferences: ModelIntelligencePreferences) -> [AAModel] {
        let enabled = family.variants.filter { !preferences.disabledReasoningTiers.contains($0.reasoningVariant.canonicalTier) }
        return enabled.isEmpty ? family.variants : enabled
    }

    /// The single variant a family contributes by default: the user's saved preferred tier
    /// when present, otherwise the highest enabled reasoning tier (best measured quality).
    public static func preferredVariant(in family: FamilyNode, preferences: ModelIntelligencePreferences) -> AAModel {
        let enabled = enabledVariants(in: family, preferences: preferences)
        if let tier = preferences.preferredReasoningTierByFamily[family.id],
           let hit = enabled.first(where: { $0.reasoningVariant.canonicalTier == tier }) {
            return hit
        }
        return enabled.max { a, b in
            let ra = a.reasoningVariant.effortRank ?? -1
            let rb = b.reasoningVariant.effortRank ?? -1
            if ra != rb { return ra < rb }
            return (a.value(for: IntelligenceMetric.intelligence.rawValue) ?? -1)
                < (b.value(for: IntelligenceMetric.intelligence.rawValue) ?? -1)
        } ?? family.variants[0]
    }

    /// Saves `variant` as the family's preferred reasoning tier and, when the family is already
    /// on the roster, swaps the rostered sibling variants for exactly this variant. Extra variants
    /// can still be added afterwards for side-by-side effort comparisons.
    public static func selectFamilyVariant(
        _ variant: AAModel,
        family: FamilyNode,
        preferences: inout ModelIntelligencePreferences
    ) {
        preferences.preferredReasoningTierByFamily[family.id] = variant.reasoningVariant.canonicalTier
        let familyIDs = family.allModelIDs
        guard !preferences.roster.isDisjoint(with: familyIDs) else { return }
        preferences.roster.subtract(familyIDs)
        preferences.roster.insert(variant.id)
        if let b = preferences.baselineModelID, familyIDs.contains(b), b != variant.id {
            preferences.baselineModelID = variant.id
        }
        if preferences.baselineModelID == nil {
            preferences.baselineModelID = preferences.roster.sorted().first
        }
    }

    public static func recommendedModelIDs(
        for provider: ProviderNode,
        disabledTiers: Set<CanonicalReasoningTier>,
        preferredTiers: [String: CanonicalReasoningTier] = [:],
        maxFamilies: Int = 3
    ) -> Set<String> {
        let ranked = provider.families.sorted { a, b in
            let da = a.latestRelease ?? .distantPast
            let db = b.latestRelease ?? .distantPast
            if da != db { return da > db }
            return (a.topScore ?? -1) > (b.topScore ?? -1)
        }
        let mainstream = ranked.filter { !isNicheFamily($0) }
        let chosenFamilies = Array((mainstream.isEmpty ? ranked : mainstream).prefix(maxFamilies))
        var ids = Set<String>()
        var prefs = ModelIntelligencePreferences()
        prefs.disabledReasoningTiers = disabledTiers
        prefs.preferredReasoningTierByFamily = preferredTiers
        for family in chosenFamilies {
            ids.insert(preferredVariant(in: family, preferences: prefs).id)
        }
        return ids
    }

    public static func autoSelectedRoster(
        catalog: AACatalog,
        activeReadings: [ProviderReading],
        disabledTiers: Set<CanonicalReasoningTier> = [.xhigh, .max],
        preferredTiers: [String: CanonicalReasoningTier] = [:],
        primaryMetricID: String = IntelligenceMetric.intelligence.rawValue
    ) -> (roster: Set<String>, baselineID: String?) {
        var tempPrefs = ModelIntelligencePreferences()
        tempPrefs.disabledReasoningTiers = disabledTiers
        tempPrefs.preferredReasoningTierByFamily = preferredTiers
        let tree = buildTree(catalog: catalog, activeReadings: activeReadings, preferences: tempPrefs, primaryMetricID: primaryMetricID)
        var picked = Set<String>()
        for node in tree where node.isUsedInRoomies {
            picked.formUnion(recommendedModelIDs(for: node, disabledTiers: disabledTiers, preferredTiers: preferredTiers))
        }
        let ranked = catalog.sorted(catalog.models.filter { picked.contains($0.id) }, benchmarkID: primaryMetricID)
        return (picked, ranked.first?.id)
    }

    // MARK: Pure Toggle Mutations

    public static func toggleProvider(_ provider: ProviderNode, preferences: inout ModelIntelligencePreferences) {
        let current = preferences.roster.intersection(provider.allModelIDs)
        if !current.isEmpty {
            preferences.rememberedProviderModels[provider.id] = current
            preferences.roster.subtract(provider.allModelIDs)
            if let b = preferences.baselineModelID, provider.allModelIDs.contains(b) {
                preferences.baselineModelID = preferences.roster.sorted().first
            }
        } else {
            let remembered = preferences.rememberedProviderModels[provider.id]?.intersection(provider.allModelIDs) ?? []
            let toAdd: Set<String>
            if !remembered.isEmpty {
                let tierLookup = Dictionary(uniqueKeysWithValues: provider.families.flatMap(\.variants).map { ($0.id, $0.reasoningVariant.canonicalTier) })
                let filtered = remembered.filter { id in
                    guard let t = tierLookup[id] else { return true }
                    return !preferences.disabledReasoningTiers.contains(t)
                }
                toAdd = filtered.isEmpty ? remembered : filtered
            } else {
                toAdd = recommendedModelIDs(
                    for: provider,
                    disabledTiers: preferences.disabledReasoningTiers,
                    preferredTiers: preferences.preferredReasoningTierByFamily
                )
            }
            preferences.roster.formUnion(toAdd)
            if preferences.baselineModelID == nil {
                preferences.baselineModelID = preferences.roster.sorted().first
            }
        }
    }

    public static func toggleFamily(_ family: FamilyNode, preferences: inout ModelIntelligencePreferences) {
        let familyIDs = family.allModelIDs
        if !preferences.roster.isDisjoint(with: familyIDs) {
            preferences.roster.subtract(familyIDs)
            if let b = preferences.baselineModelID, familyIDs.contains(b) {
                preferences.baselineModelID = preferences.roster.sorted().first
            }
        } else {
            preferences.roster.insert(preferredVariant(in: family, preferences: preferences).id)
            if preferences.baselineModelID == nil {
                preferences.baselineModelID = preferences.roster.sorted().first
            }
        }
    }

    public static func toggleVariant(_ model: AAModel, preferences: inout ModelIntelligencePreferences) {
        if preferences.roster.contains(model.id) {
            preferences.roster.remove(model.id)
            if preferences.baselineModelID == model.id {
                preferences.baselineModelID = preferences.roster.sorted().first
            }
        } else {
            preferences.roster.insert(model.id)
            if preferences.baselineModelID == nil {
                preferences.baselineModelID = model.id
            }
        }
    }

    public static func toggleReasoningTier(
        _ tier: CanonicalReasoningTier,
        in catalog: AACatalog,
        activeReadings: [ProviderReading],
        preferences: inout ModelIntelligencePreferences
    ) {
        let tree = buildTree(catalog: catalog, activeReadings: activeReadings, preferences: preferences)
        let activeFamilies: [FamilyNode] = tree.flatMap { node in
            let selected = node.families.filter { $0.selectedCount(in: preferences.roster) > 0 }
            return selected
        }
        let currentlySelectedInTier = catalog.models.filter {
            $0.reasoningVariant.canonicalTier == tier && preferences.roster.contains($0.id)
        }
        let turningOn = preferences.disabledReasoningTiers.contains(tier) || currentlySelectedInTier.isEmpty
        if turningOn {
            preferences.disabledReasoningTiers.remove(tier)
            for family in activeFamilies {
                for v in family.variants where v.reasoningVariant.canonicalTier == tier {
                    preferences.roster.insert(v.id)
                }
            }
            if preferences.baselineModelID == nil {
                preferences.baselineModelID = preferences.roster.sorted().first
            }
        } else {
            preferences.disabledReasoningTiers.insert(tier)
            for m in currentlySelectedInTier {
                preferences.roster.remove(m.id)
            }
            if let b = preferences.baselineModelID, !preferences.roster.contains(b) {
                preferences.baselineModelID = preferences.roster.sorted().first
            }
        }
    }
}
