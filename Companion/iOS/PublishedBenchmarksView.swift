import Charts
import LimitBarKit
import SwiftUI

/// Independent, mobile-native multi-source benchmark dashboard implementing the owner-reviewed V36 UX:
/// - Provider-neutral catalog & score registry (LiveBench 2.0 CC BY 4.0, Arena CC BY 4.0, Epoch AI CC BY 4.0 internal, OpenRouter metadata)
/// - One shared selection across Bars, Radar, Side-by-side, Zoomable Frontier, Saved comparisons & Model Cards
/// - Model-first multi-select -> independent reasoning effort checkmarks + separate Persistent mode
/// - Section-header-above-values Side-by-side (zero pinned left rail, responsive portrait/landscape/iPad without clipping)
/// - Single decision-first Personal Quota Insight separating observed Roomies usage/plans from API list pricing & benchmarks
/// - Zero Artificial Analysis scores in public mode; zero unshipped Council UI
struct PublishedBenchmarksView: View {
    @ObservedObject var modelStore: ModelIntelligenceStore
    @EnvironmentObject private var roomies: CompanionStore
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    var onInspect: (UnifiedModelRecord) -> Void
    var onOpenSettings: () -> Void

    @State private var presentation: Presentation = .bars
    @State private var showPicker = false
    @State private var showSavedSheet = false
    @State private var showFrontierSheet = false
    @State private var showSaveComparisonAlert = false
    @State private var saveComparisonName = ""
    @State private var showSaveRosterAlert = false
    @State private var saveRosterName = ""
    @State private var minimumScore: Double?
    @State private var showTargetControl = false
    @State private var expandedRanks = false
    @State private var showAdditionalMetrics = false

    private enum Presentation: String, CaseIterable, Identifiable {
        case bars = "Bars"
        case radar = "Radar"
        case columns = "Side-by-side"
        var id: String { rawValue }
    }

    private var snapshot: MultiSourceBenchmarkSnapshot { modelStore.multiSourceSnapshot }
    private var activeSourceID: BenchmarkSourceID { modelStore.activeBenchmarkSourceID }
    private var activeMetricID: String { modelStore.activeBenchmarkMetricID }
    private var activeMetric: BenchmarkMetricDefinition? { snapshot.metrics[activeMetricID] }
    private var activeRelease: BenchmarkReleaseMetadata? { snapshot.sourceReleases[activeSourceID] }

    private var selectedModels: [UnifiedModelRecord] {
        modelStore.activeComparisonIDs.compactMap { snapshot.model(id: $0) }
    }

    private var allowedEfforts: Set<CanonicalReasoningTier>? {
        modelStore.preferences.activeReasoningFilterTiers
    }

    private var includePersistent: Bool {
        modelStore.preferences.includePersistentModeInFilter
    }

    private var rankedRows: [MultiSourceDashboardProjection.RankedBarRow] {
        MultiSourceDashboardProjection.rankedBars(
            snapshot: snapshot,
            metricID: activeMetricID,
            providerFilter: modelStore.preferences.publishedProviderIDs,
            selectedIDs: modelStore.activeComparisonIDs,
            allowedEfforts: allowedEfforts,
            includePersistent: includePersistent,
            minimumScore: minimumScore
        )
    }

    private var quotaInsight: MultiSourceDashboardProjection.QuotaAwareInsight? {
        let macSilent = roomies.macIsSilent && roomies.snapshot.hasRealData
        return MultiSourceDashboardProjection.quotaInsight(
            snapshot: snapshot,
            metricID: activeMetricID,
            readings: roomies.intelligenceReadings,
            preferences: modelStore.preferences,
            now: roomies.now,
            macSilent: macSilent
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let insight = quotaInsight {
                personalQuotaInsightCard(insight)
            }

            sourceAndBenchmarkBar

            effortFilterStrip

            workspaceControls

            switch presentation {
            case .bars:
                barsSection
            case .radar:
                if selectedModels.isEmpty {
                    emptySelectionCard(message: "Select models from Bars or Tap Add models to plot a same-scale capability profile.")
                } else {
                    MultiSourceRadarCard(
                        snapshot: snapshot,
                        models: selectedModels,
                        sourceID: activeSourceID,
                        focusedMetricIDs: []
                    )
                }
            case .columns:
                if selectedModels.isEmpty {
                    emptySelectionCard(message: "Select models from Bars or tap Add models to compare them side by side.")
                } else {
                    sideBySideSection(models: selectedModels)
                }
            }

            if !selectedModels.isEmpty {
                zoomableChartShortcut
            }

            attributionStrip
        }
        .sheet(isPresented: $showPicker) {
            MultiSourceModelPicker(
                snapshot: snapshot,
                activeReadings: roomies.trackedReadings,
                focusedMetricID: activeMetricID,
                selectedIDs: Binding(
                    get: { modelStore.activeComparisonIDs },
                    set: { modelStore.preferences.multiSourceComparisonIDs = $0 }
                ),
                onInspect: { model in
                    showPicker = false
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { onInspect(model) }
                }
            )
        }
        .sheet(isPresented: $showSavedSheet) {
            SavedRostersAndComparisonsSheet(modelStore: modelStore)
        }
        .sheet(isPresented: $showFrontierSheet) {
            MultiSourceFrontierSheet(
                snapshot: snapshot,
                models: selectedModels,
                metricID: activeMetricID,
                workload: modelStore.preferences.activeWorkload,
                viewports: $modelStore.preferences.chartViewports,
                onInspect: { model in
                    showFrontierSheet = false
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { onInspect(model) }
                }
            )
        }
        .alert("Save comparison", isPresented: $showSaveComparisonAlert) {
            TextField("Name", text: $saveComparisonName)
            Button("Save") {
                modelStore.saveNamedMultiSourceComparison(name: saveComparisonName)
                saveComparisonName = ""
            }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Save preferred roster", isPresented: $showSaveRosterAlert) {
            TextField("Name", text: $saveRosterName)
            Button("Save") {
                modelStore.saveNamedPreferredRoster(name: saveRosterName)
                saveRosterName = ""
            }
            Button("Cancel", role: .cancel) {}
        }
        .onChange(of: activeMetricID) { _, _ in
            minimumScore = nil
        }
    }

    // MARK: - 1. Single Decision-First Personal Quota Insight

    private func personalQuotaInsightCard(_ insight: MultiSourceDashboardProjection.QuotaAwareInsight) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 10) {
                if let pid = insight.roomiesContext.providerID {
                    RoomVendorMark(id: pid, size: 22)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(insight.preferredIsConstrained ? "QUOTA INSIGHT · SWITCH READY" : "PERSONAL QUOTA INSIGHT")
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundStyle(insight.preferredIsConstrained ? Color.orange : Color.green)
                    Text(insight.headline)
                        .font(.subheadline.weight(.bold))
                        .fixedSize(horizontal: false, vertical: true)
                    Text(insight.detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 4)
                Button("Card") { onInspect(insight.recommendedModel) }
                    .font(.caption.weight(.semibold))
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
            if let constrained = insight.constrainedSummary {
                Label(constrained, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.orange)
            }
            if let alt = insight.alternativeSummary {
                Text("Alternative: \(alt)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text("Roomies subscription quota & observed usage are tracked separately from benchmark scores and API list prices.")
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
        .padding(14)
        .phoneGlassCard(cornerRadius: 18)
        .accessibilityIdentifier("benchmark-personal-insight")
    }

    // MARK: - 2. Independent Source & Focused Benchmark Selector

    private var sourceAndBenchmarkBar: some View {
        VStack(alignment: .leading, spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(snapshot.benchmarkSources) { src in
                        let active = src == activeSourceID
                        let release = snapshot.sourceReleases[src]
                        let isStale = snapshot.freshness(for: src) == .stale
                        Button {
                            modelStore.preferences.selectedBenchmarkSourceID = src.rawValue
                            if let first = snapshot.metrics(for: src).first {
                                modelStore.preferences.selectedBenchmarkMetricID = first.id
                            }
                        } label: {
                            HStack(spacing: 5) {
                                Text(release?.license.sourceName.replacingOccurrences(of: " Leaderboard Dataset", with: "").replacingOccurrences(of: " · Capabilities & benchmarking", with: "") ?? src.rawValue)
                                    .font(.caption.weight(active ? .bold : .medium))
                                if isStale {
                                    Circle().fill(Color.orange).frame(width: 6, height: 6)
                                }
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .foregroundStyle(active ? Color.primary : Color.secondary)
                            .background(Capsule().fill(active ? Color.accentColor.opacity(0.18) : Color.primary.opacity(0.05)))
                            .overlay(Capsule().strokeBorder(active ? Color.accentColor.opacity(0.55) : Color.clear, lineWidth: 0.8))
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("benchmark-source-\(src.rawValue)")
                    }
                }
            }

            HStack(spacing: 8) {
                Menu {
                    ForEach(snapshot.metrics(for: activeSourceID)) { metric in
                        Button {
                            modelStore.preferences.selectedBenchmarkMetricID = metric.id
                        } label: {
                            if metric.id == activeMetricID {
                                Label("\(metric.name) (\(metric.unit.symbol))", systemImage: "checkmark")
                            } else {
                                Text("\(metric.name) (\(metric.unit.symbol))")
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 5) {
                        Text(activeMetric?.name ?? "Select benchmark")
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                        Image(systemName: "chevron.down")
                            .font(.caption2.weight(.bold))
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.06)))
                }
                .accessibilityIdentifier("benchmark-metric-picker")

                Spacer(minLength: 4)

                if let release = activeRelease {
                    let stale = snapshot.freshness(for: activeSourceID) == .stale
                    HStack(spacing: 4) {
                        Text(release.releaseVersion)
                            .font(.caption2.monospacedDigit().weight(.medium))
                        if stale {
                            Text("Stale")
                                .font(.system(size: 9.5, weight: .bold))
                                .foregroundStyle(.orange)
                        }
                    }
                    .foregroundStyle(.secondary)
                }
            }
        }
    }

    // MARK: - 3. Effort Filter Strip (Medium-Only Never Leaks Persistent)

    private var effortFilterStrip: some View {
        let tiers: [CanonicalReasoningTier] = [.low, .medium, .high, .xhigh, .max]
        let hasPersistentModels = snapshot.models.contains { $0.identity.executionMode == .persistent }

        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                let allActive = (allowedEfforts == nil || allowedEfforts?.isEmpty == true)
                filterChip("All efforts", active: allActive) {
                    modelStore.preferences.activeReasoningFilterTiers = nil
                }
                .accessibilityIdentifier("filter-effort-all")

                ForEach(tiers) { tier in
                    let on = allowedEfforts?.contains(tier) ?? false
                    filterChip(tier == .xhigh ? "Extra high" : tier.title, active: on) {
                        var next = modelStore.preferences.activeReasoningFilterTiers ?? []
                        if next.contains(tier) { next.remove(tier) } else { next.insert(tier) }
                        modelStore.preferences.activeReasoningFilterTiers = next.isEmpty ? nil : next
                    }
                    .accessibilityIdentifier("filter-effort-\(tier.rawValue)")
                }

                if hasPersistentModels {
                    Divider().frame(height: 16)
                    filterChip("Persistent mode", active: includePersistent, tint: .purple) {
                        modelStore.preferences.includePersistentModeInFilter.toggle()
                    }
                    .accessibilityIdentifier("filter-mode-persistent")
                }
            }
        }
    }

    private func filterChip(_ title: String, active: Bool, tint: Color = .accentColor, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.caption.weight(active ? .semibold : .medium))
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .foregroundStyle(active ? Color.primary : Color.secondary)
                .background(Capsule().fill(active ? tint.opacity(0.18) : Color.primary.opacity(0.05)))
                .overlay(Capsule().strokeBorder(active ? tint.opacity(0.5) : Color.clear, lineWidth: 0.7))
        }
        .buttonStyle(.plain)
    }

    // MARK: - 4. Shared Selection & Presentation Controls

    private var workspaceControls: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("Comparison view", selection: $presentation) {
                ForEach(Presentation.allCases) { mode in
                    Text(mode.rawValue).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("benchmark-presentation")

            HStack(spacing: 8) {
                Button { showPicker = true } label: {
                    Label(selectedModels.isEmpty ? "Select models" : "\(selectedModels.count) selected", systemImage: "checklist")
                        .font(.subheadline.weight(.semibold))
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .accessibilityIdentifier("benchmark-add-model")

                Button { showSavedSheet = true } label: {
                    Label("Saved", systemImage: "bookmark")
                        .font(.subheadline.weight(.medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .accessibilityIdentifier("benchmark-open-saved")

                Spacer(minLength: 4)

                Menu {
                    Button("Save comparison…", systemImage: "square.and.arrow.down") {
                        saveComparisonName = ""
                        showSaveComparisonAlert = true
                    }
                    .disabled(selectedModels.isEmpty)
                    Button("Save preferred roster…", systemImage: "person.2.badge.gearshape") {
                        saveRosterName = ""
                        showSaveRosterAlert = true
                    }
                    .disabled(selectedModels.isEmpty && modelStore.preferences.roster.isEmpty)
                    Divider()
                    Button("Clear selection", systemImage: "xmark.circle", role: .destructive) {
                        modelStore.clearComparisonSelection()
                    }
                    .disabled(selectedModels.isEmpty)
                    Divider()
                    Button("Model Settings…", systemImage: "gearshape") {
                        onOpenSettings()
                    }
                } label: {
                    Label("Actions", systemImage: "ellipsis.circle")
                        .font(.subheadline.weight(.medium))
                }
                .accessibilityIdentifier("benchmark-actions-menu")
            }
        }
    }

    // MARK: - 5. Ranked Bars View

    private var barsSection: some View {
        let rows = rankedRows
        let metric = activeMetric
        let values = rows.compactMap { $0.observation?.value }
        let barMax = max(metric?.unit.boundedRange?.upperBound ?? 0, values.max() ?? 100)
        let barMin = (metric?.unit == .bradleyTerryRating) ? max(0, (values.min() ?? 1200) - 80) : 0
        let barSpan = max(1.0, barMax - barMin)

        let topIDs = Set(rows.prefix(12).map(\.id))
        let shown = expandedRanks ? rows : rows.filter { topIDs.contains($0.id) || $0.isSelected }

        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(metric?.name ?? "Benchmarks")
                        .font(.headline)
                    Text("\(metric?.unit.symbol ?? "score") · — means unavailable, never zero")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if let maxVal = values.max(), maxVal > 0 {
                    Button(minimumScore == nil ? "Score target" : "Target ≥ \(metric?.unit.format(minimumScore) ?? "")") {
                        withAnimation(.snappy(duration: 0.2)) { showTargetControl.toggle() }
                    }
                    .font(.caption.weight(.semibold))
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .accessibilityIdentifier("benchmark-score-target-toggle")
                }
            }

            if showTargetControl, let metric, let minVal = values.min(), let maxVal = values.max(), maxVal > minVal {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Minimum score on \(metric.shortName) (optional shortlist filter)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    HStack {
                        Toggle("Apply minimum", isOn: Binding(
                            get: { minimumScore != nil },
                            set: { on in minimumScore = on ? (minVal + (maxVal - minVal) * 0.6).rounded() : nil }
                        ))
                        .font(.caption.weight(.semibold))
                    }
                    if let target = minimumScore {
                        HStack {
                            Slider(value: Binding(
                                get: { min(max(target, minVal), maxVal) },
                                set: { minimumScore = $0 }
                            ), in: minVal...maxVal, step: metric.unit == .bradleyTerryRating ? 5 : 1)
                            Text(metric.unit.format(target))
                                .font(.caption.monospacedDigit().weight(.bold))
                                .frame(minWidth: 44, alignment: .trailing)
                        }
                    }
                }
                .padding(10)
                .background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }

            if shown.isEmpty {
                Text("No models match the current provider and effort filters for this benchmark.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 12)
            } else {
                ForEach(shown) { row in
                    rankedBarRow(row, metric: metric, barMin: barMin, barSpan: barSpan)
                    if row.id != shown.last?.id { Divider() }
                }
            }

            if rows.count > shown.count || (expandedRanks && rows.count > 12) {
                Button(expandedRanks ? "Show fewer models" : "Show all \(rows.count) models") {
                    expandedRanks.toggle()
                }
                .font(.subheadline.weight(.semibold))
            }
        }
        .padding(14)
        .phoneGlassCard(cornerRadius: 22)
    }

    private func rankedBarRow(
        _ row: MultiSourceDashboardProjection.RankedBarRow,
        metric: BenchmarkMetricDefinition?,
        barMin: Double,
        barSpan: Double
    ) -> some View {
        let model = row.model
        let score = row.observation?.value
        let color = brandColor(for: model.identity.providerKey)

        return HStack(alignment: .center, spacing: 8) {
            Button {
                modelStore.toggleComparisonModel(model.id)
            } label: {
                Image(systemName: row.isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(row.isSelected ? Color.accentColor : Color.secondary)
                    .frame(width: 40, height: 40)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(row.isSelected ? "Remove" : "Select") \(model.identity.displayTitle)")
            .accessibilityIdentifier("benchmark-select-\(model.id)")

            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .center, spacing: 6) {
                    Button { onInspect(model) } label: {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(model.identity.familyTitle)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                                .lineLimit(2)
                            HStack(spacing: 4) {
                                Text(model.identity.providerDisplayName)
                                if model.identity.executionMode == .persistent {
                                    Text("· Persistent")
                                        .foregroundStyle(.purple)
                                } else if model.identity.reasoningEffort != nil {
                                    Text("· \(model.identity.shortEffortLabel)")
                                }
                            }
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    Spacer(minLength: 4)

                    if row.isSelected {
                        inColumnEffortMenu(for: model)
                    }

                    modelActionMenu(for: model)
                }

                HStack(spacing: 8) {
                    GeometryReader { proxy in
                        Capsule().fill(.quaternary)
                            .overlay(alignment: .leading) {
                                if let score, score >= barMin {
                                    let frac = max(0.03, min(1.0, (score - barMin) / barSpan))
                                    Capsule().fill(color).frame(width: proxy.size.width * CGFloat(frac))
                                }
                            }
                    }
                    .frame(height: 8)
                    .accessibilityHidden(true)

                    Text(metric?.unit.format(score) ?? "—")
                        .font(.subheadline.monospacedDigit().weight(.bold))
                        .foregroundStyle(score == nil ? .secondary : .primary)
                        .frame(minWidth: 46, alignment: .trailing)
                }

                HStack(spacing: 6) {
                    if let unc = row.observation?.uncertainty?.compactSummary(unit: metric?.unit ?? .points0To100) {
                        Text(unc).font(.caption2).foregroundStyle(.secondary)
                    }
                    if let inp = model.metadata?.listInputPricePerMillionUSD,
                       let out = model.metadata?.listOutputPricePerMillionUSD {
                        Text("List \(BenchmarkUnit.usdPerMillionTokens.format(inp))/\(BenchmarkUnit.usdPerMillionTokens.format(out))")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    if row.meetsTarget == false {
                        Text("Below target")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.orange)
                    }
                }
            }
        }
    }

    // MARK: - 6. Side-by-Side Comparison (No Pinned Left Rail, Metric Headers Above Paired Values, No Clipping)

    private func sideBySideSection(models: [UnifiedModelRecord]) -> some View {
        let primarySections = MultiSourceDashboardProjection.sideBySideSections(
            snapshot: snapshot,
            models: models,
            focusedMetricIDs: leadMetricIDs(for: models)
        )
        let extraMetricIDs = snapshot.orderedSources
            .flatMap { snapshot.metrics(for: $0).map(\.id) }
            .filter { id in !primarySections.contains(where: { $0.metric.id == id }) }
        let extraSections = MultiSourceDashboardProjection.sideBySideSections(
            snapshot: snapshot,
            models: models,
            focusedMetricIDs: extraMetricIDs
        )

        return VStack(alignment: .leading, spacing: 12) {
            GeometryReader { geo in
                let availableWidth = max(280, geo.size.width)
                let visibleCols: Int = {
                    if availableWidth >= 820 { return min(4, max(2, models.count)) }
                    if availableWidth >= 560 { return min(3, max(2, models.count)) }
                    return min(2, max(1, models.count))
                }()
                let spacing: CGFloat = 10
                let colWidth = max(136, floor((availableWidth - spacing * CGFloat(visibleCols - 1)) / CGFloat(visibleCols)))

                ScrollView(.horizontal, showsIndicators: models.count > visibleCols) {
                    VStack(alignment: .leading, spacing: 12) {
                        // Model Column Headers
                        HStack(alignment: .top, spacing: spacing) {
                            ForEach(models) { model in
                                sideBySideColumnHeader(model)
                                    .frame(width: colWidth, alignment: .leading)
                            }
                        }

                        Divider()

                        // Lead Benchmark Sections: Metric header sits ABOVE paired column values
                        ForEach(primarySections) { section in
                            sideBySideMetricBlock(section, models: models, colWidth: colWidth, spacing: spacing)
                        }

                        // Metadata & List Pricing Section (clearly separated from benchmarks & observed subscription spend)
                        if models.contains(where: { $0.metadata != nil }) {
                            sideBySideMetadataBlock(models: models, colWidth: colWidth, spacing: spacing)
                        }

                        // Expandable additional benchmarks across all loaded sources
                        if !extraSections.isEmpty {
                            DisclosureGroup(isExpanded: $showAdditionalMetrics) {
                                VStack(alignment: .leading, spacing: 12) {
                                    ForEach(extraSections) { section in
                                        sideBySideMetricBlock(section, models: models, colWidth: colWidth, spacing: spacing)
                                    }
                                }
                                .padding(.top, 8)
                            } label: {
                                Text("More benchmarks across sources (\(extraSections.count))")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.secondary)
                            }
                            .frame(width: max(availableWidth, colWidth * CGFloat(models.count) + spacing * CGFloat(max(0, models.count - 1))), alignment: .leading)
                        }
                    }
                }
            }
            .frame(minHeight: sideBySideEstimatedHeight(primaryCount: primarySections.count, extraCount: showAdditionalMetrics ? extraSections.count : 0, hasMetadata: models.contains(where: { $0.metadata != nil })))

            Text("Metric headers sit above paired values for portrait and landscape readability. — means unavailable, never zero.")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .padding(14)
        .phoneGlassCard(cornerRadius: 22)
        .accessibilityIdentifier("benchmark-side-by-side")
    }

    private func sideBySideEstimatedHeight(primaryCount: Int, extraCount: Int, hasMetadata: Bool) -> CGFloat {
        let baseHeader: CGFloat = 104
        let perMetric: CGFloat = 62
        let metaHeight: CGFloat = hasMetadata ? 108 : 0
        let disclosure: CGFloat = 44
        return baseHeader + CGFloat(primaryCount + extraCount) * perMetric + metaHeight + disclosure
    }

    private func sideBySideColumnHeader(_ model: UnifiedModelRecord) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 6) {
                Circle()
                    .fill(brandColor(for: model.identity.providerKey))
                    .frame(width: 8, height: 8)
                    .padding(.top, 5)
                    .accessibilityHidden(true)
                Button { onInspect(model) } label: {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(model.identity.familyTitle)
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(.primary)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(model.identity.providerDisplayName)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                .buttonStyle(.plain)
                Spacer(minLength: 2)
                modelActionMenu(for: model)
            }
            inColumnEffortMenu(for: model)
        }
        .padding(10)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func sideBySideMetricBlock(
        _ section: MultiSourceDashboardProjection.SideBySideMetricSection,
        models: [UnifiedModelRecord],
        colWidth: CGFloat,
        spacing: CGFloat
    ) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Text(section.metric.name)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Text("· \(section.metric.unit.symbol)")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
            HStack(alignment: .top, spacing: spacing) {
                ForEach(models) { model in
                    let obs = section.valuesByModelID[model.id]
                    let isBest = section.bestModelIDs.contains(model.id)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(section.metric.unit.format(obs?.value))
                            .font(.title3.monospacedDigit().weight(isBest ? .bold : .semibold))
                            .foregroundStyle(isBest ? Color.green : (obs?.value == nil ? Color.secondary : Color.primary))
                        if let unc = obs?.uncertainty?.compactSummary(unit: section.metric.unit) {
                            Text(unc)
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        } else if let ver = obs?.releaseVersion {
                            Text(ver)
                                .font(.system(size: 10).monospacedDigit())
                                .foregroundStyle(.tertiary)
                                .lineLimit(1)
                        }
                    }
                    .frame(width: colWidth, alignment: .leading)
                }
            }
        }
    }

    private func sideBySideMetadataBlock(models: [UnifiedModelRecord], colWidth: CGFloat, spacing: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Divider()
            Text("API list price & context (OpenRouter metadata · separate from subscriptions)")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            HStack(alignment: .top, spacing: spacing) {
                ForEach(models) { model in
                    VStack(alignment: .leading, spacing: 3) {
                        if let inp = model.metadata?.listInputPricePerMillionUSD,
                           let out = model.metadata?.listOutputPricePerMillionUSD {
                            Text("\(BenchmarkUnit.usdPerMillionTokens.format(inp)) in · \(BenchmarkUnit.usdPerMillionTokens.format(out)) out")
                                .font(.caption.monospacedDigit().weight(.semibold))
                        } else {
                            Text("List price —")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        if let ctx = model.metadata?.contextLength {
                            Text("Context \(UsageCost.compactTokenCount(ctx))")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                        } else {
                            Text("Context —")
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                        }
                    }
                    .frame(width: colWidth, alignment: .leading)
                }
            }
        }
    }

    private func leadMetricIDs(for models: [UnifiedModelRecord]) -> [String] {
        var ids: [String] = [activeMetricID]
        for src in snapshot.benchmarkSources {
            if let first = snapshot.metrics(for: src).first, !ids.contains(first.id) {
                ids.append(first.id)
            }
        }
        return Array(ids.prefix(4))
    }

    // MARK: - 7. In-Column Effort Switcher & Labeled Action Menu

    @ViewBuilder
    private func inColumnEffortMenu(for model: UnifiedModelRecord) -> some View {
        let siblings = snapshot.models
            .filter { $0.identity.familyKey == model.identity.familyKey }
            .sorted { $0.identity.sortEffortRank < $1.identity.sortEffortRank }
        if siblings.count > 1 {
            Menu {
                ForEach(siblings) { sibling in
                    Button {
                        modelStore.swapComparisonVariant(sibling.id, replacing: model.id)
                    } label: {
                        if sibling.id == model.id {
                            Label(sibling.identity.shortEffortLabel, systemImage: "checkmark")
                        } else {
                            Text(sibling.identity.shortEffortLabel)
                        }
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Text(model.identity.shortEffortLabel)
                        .font(.caption.weight(.semibold))
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 8, weight: .bold))
                }
                .foregroundStyle(model.identity.executionMode == .persistent ? Color.purple : Color.accentColor)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Capsule().fill((model.identity.executionMode == .persistent ? Color.purple : Color.accentColor).opacity(0.12)))
            }
            .accessibilityIdentifier("benchmark-effort-\(model.id)")
        } else {
            Text(model.identity.shortEffortLabel)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    private func modelActionMenu(for model: UnifiedModelRecord) -> some View {
        let inRoster = modelStore.preferences.roster.contains(model.id)
        let inWatch = modelStore.preferences.watchlist.contains(model.id)
        let isSelected = modelStore.activeComparisonIDs.contains(model.id)
        return Menu {
            Button(isSelected ? "Remove from comparison" : "Add to comparison",
                   systemImage: isSelected ? "minus.circle" : "plus.circle") {
                modelStore.toggleComparisonModel(model.id)
            }
            Button(inRoster ? "Remove from roster" : "Save to roster",
                   systemImage: inRoster ? "checkmark.circle.fill" : "person.crop.circle.badge.plus") {
                modelStore.toggleRoster(model.id)
            }
            Button(inWatch ? "Remove from watchlist" : "Add to watchlist",
                   systemImage: inWatch ? "bookmark.fill" : "bookmark") {
                modelStore.toggleWatch(model.id)
            }
            Button("Set as reference", systemImage: "scope") {
                modelStore.setBaseline(model.id)
            }
            Divider()
            Button("Open model card", systemImage: "doc.text.magnifyingglass") {
                onInspect(model)
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.caption.weight(.bold))
                .foregroundStyle(.secondary)
                .frame(width: 30, height: 30)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("Actions for \(model.identity.displayTitle)")
    }

    // MARK: - 8. Zoomable Frontier Chart Shortcut & Attribution

    private var zoomableChartShortcut: some View {
        Button {
            showFrontierSheet = true
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "chart.xyaxis.line")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.accentColor)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Zoomable score vs API list cost chart")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                    Text("Pinch to zoom · two fingers to pan · separate from subscription spend")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
            .padding(12)
            .phoneGlassCard(cornerRadius: 16)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("benchmark-open-charts")
    }

    private func emptySelectionCard(message: String) -> some View {
        VStack(spacing: 10) {
            Image(systemName: "checkmark.circle")
                .font(.title2)
                .foregroundStyle(.secondary)
            Text(message)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button("Select models") { showPicker = true }
                .buttonStyle(.borderedProminent)
        }
        .frame(maxWidth: .infinity)
        .padding(20)
        .phoneGlassCard(cornerRadius: 18)
    }

    private var attributionStrip: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let release = activeRelease {
                HStack(spacing: 6) {
                    Link("\(release.license.sourceName) (\(release.license.licenseID))", destination: release.license.sourceURL)
                        .font(.caption2.weight(.semibold))
                    Spacer()
                    if snapshot.isFixtureSnapshot {
                        Text("Bundled CC BY 4.0 snapshot")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    } else {
                        Text("Updated \(release.fetchedAt.formatted(.relative(presentation: .named)))")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .padding(.horizontal, 4)
    }

    private func brandColor(for providerKey: String) -> Color {
        switch providerKey {
        case "anthropic": return .roomClaude
        case "openai": return .roomCodex
        case "google": return Color(red: 0.28, green: 0.54, blue: 0.98)
        case "xai": return .roomGrokBot
        case "deepseek": return Color(red: 0.14, green: 0.65, blue: 0.72)
        case "qwen": return .roomOpenRouter
        case "meta": return .roomCopilot
        case "mistral": return .orange
        default: return .teal
        }
    }
}

// MARK: - Zoomable Score vs List Cost Frontier Sheet (Reuses ModelChartPlot)

struct MultiSourceFrontierSheet: View {
    let snapshot: MultiSourceBenchmarkSnapshot
    let models: [UnifiedModelRecord]
    let metricID: String
    let workload: RepresentativeWorkload
    @Binding var viewports: [String: ChartViewport]
    var onInspect: (UnifiedModelRecord) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var selectedID: String?

    private struct Datum: Identifiable {
        var id: String { model.id }
        let model: UnifiedModelRecord
        let monthlyCostUSD: Double
        let score: Double
    }

    private var metric: BenchmarkMetricDefinition? { snapshot.metrics[metricID] }

    private var points: [Datum] {
        models.compactMap { model in
            guard let score = model.value(for: metricID),
                  let est = model.listPriceWorkloadEstimate(for: workload),
                  score.isFinite, est.monthlyUSD.isFinite else { return nil }
            return Datum(model: model, monthlyCostUSD: est.monthlyUSD, score: score)
        }
    }

    var body: some View {
        let viewportBinding = Binding<ChartViewport>(
            get: { viewports["multisource|\(metricID)|\(workload.id.uuidString)"] ?? .init() },
            set: { viewports["multisource|\(metricID)|\(workload.id.uuidString)"] = ($0 == .init()) ? nil : $0 }
        )

        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if points.isEmpty {
                        ContentUnavailableView(
                            "List price or score unavailable",
                            systemImage: "chart.xyaxis.line",
                            description: Text("Models missing either \(metric?.name ?? "benchmark score") or API list prices are never plotted at zero.")
                        )
                        .padding(.top, 40)
                    } else {
                        let xs = points.map(\.monthlyCostUSD)
                        let ys = points.map(\.score)
                        let xMax = max(1, (xs.max() ?? 10) * 1.15)
                        let yPad = max(2, ((ys.max() ?? 100) - (ys.min() ?? 0)) * 0.15)
                        let yMin = (ys.min() ?? 0) - yPad
                        let yMax = (ys.max() ?? 100) + yPad

                        ModelChartPlot(
                            plotID: "multisource-frontier-plot",
                            xDomain: 0...xMax,
                            yDomain: yMin...yMax,
                            xTitle: "\(workload.name) · API list $/mo (OpenRouter)",
                            yTitle: "\(metric?.name ?? "Score") (\(metric?.unit.symbol ?? ""))",
                            onTap: { proxy, tap, size in
                                selectedID = ModelChartPoint.nearest(
                                    points.map { ModelChartPoint(id: $0.id, x: $0.monthlyCostUSD, y: $0.score) },
                                    to: tap, plot: proxy, size: size, selected: selectedID
                                )
                            },
                            saved: viewportBinding
                        ) {
                            Chart {
                                ForEach(points) { pt in
                                    PointMark(
                                        x: .value("Monthly API List Cost", pt.monthlyCostUSD),
                                        y: .value(metric?.shortName ?? "Score", pt.score)
                                    )
                                    .symbolSize(selectedID == pt.id ? 140 : 80)
                                    .foregroundStyle(selectedID == pt.id ? Color.accentColor : Color.blue)
                                }
                            }
                            .frame(height: 260)
                        }
                        .padding(14)
                        .phoneGlassCard(cornerRadius: 20)

                        if let sid = selectedID, let pt = points.first(where: { $0.id == sid }) {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(pt.model.identity.displayTitle).font(.subheadline.weight(.bold))
                                    Text("\(metric?.unit.format(pt.score) ?? "—") · est. $\(String(format: "%.2f", pt.monthlyCostUSD))/mo list")
                                        .font(.caption.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Button("Model card") { onInspect(pt.model) }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                            }
                            .padding(12)
                            .phoneGlassCard(cornerRadius: 16)
                        }

                        let omitted = models.count - points.count
                        if omitted > 0 {
                            Text("\(omitted) selected model\(omitted == 1 ? "" : "s") omitted because score or list price is unavailable.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .padding()
            }
            .navigationTitle("Interactive chart")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
        }
    }
}
