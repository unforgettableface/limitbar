import SwiftUI
#if DEBUG || ROOMIES_INTERNAL_TEST
import LimitBarKit
import UniformTypeIdentifiers

struct ModelIntelligenceView: View {
    enum LayoutMode { case compact, splitWide }

    var layoutMode: LayoutMode = .compact
    var externalSelectedModelID: Binding<String?>? = nil
    var usesPublishedDashboard = false

    @StateObject private var modelStore = ModelIntelligenceStore.shared
    @EnvironmentObject private var roomies: CompanionStore

    @State private var scope: ModelWorkspaceScope = .overview
    @State private var initializedScope = false
    @State private var chartMode: ModelChartMode = .valueFrontier
    @State private var sortMetricID: String = IntelligenceMetric.intelligence.rawValue
    @State private var query = ""
    @State private var creatorFilter: String? = nil
    @State private var variantsOnly = false
    @State private var watchlistOnly = false
    @State private var selection: Set<String> = []
    @State private var internalSelectedID: String? = nil
    @State private var inspectedModel: AAModel? = nil

    @State private var showKey = false
    @State private var showPersonalize = false
    @State private var showProvidersAndTiers = false
    @State private var showCouncilSync = false
    @State private var showWorkloads = false
    @State private var showSnapshots = false
    @State private var showSaveComparison = false
    @State private var saveCompName = ""
    @State private var showSaveRoster = false
    @State private var saveRosterName = ""
    @State private var showBelowFrontier = false
    @State private var quickPickedIDs: Set<String> = []
    @State private var quickBaselineID: String? = nil
    @State private var linkModel: AAModel? = nil
    @State private var showBenchmarkProviders = false
    @State private var showPublishedRoster = false
    @State private var publishedChartModels: [AAModel]? = nil

    private var selectedModelIDBinding: Binding<String?> {
        externalSelectedModelID ?? $internalSelectedID
    }

    private var catalogModels: [AAModel] { modelStore.catalog?.models ?? [] }
    private var prioritized: [BenchmarkDescriptor] { modelStore.preferences.visiblePrioritizedBenchmarks }
    private var primaryQualityBenchmark: BenchmarkDescriptor {
        prioritized.first(where: { $0.category == .quality }) ?? prioritized.first ?? .canonical(.intelligence)
    }
    private var activeSortDescriptor: BenchmarkDescriptor {
        BenchmarkDescriptor.resolve(sortMetricID)
    }
    private var baselineModel: AAModel? {
        modelStore.preferences.effectiveBaselineID(in: modelStore.catalog).flatMap { modelStore.catalog?.model(id: $0) }
    }
    private var rosterModels: [AAModel] {
        let base = catalogModels.filter { modelStore.preferences.roster.contains($0.id) }
        let sorted = modelStore.catalog?.sorted(base, benchmarkID: sortMetricID) ?? base
        return sorted.sorted { a, b in
            let af = modelStore.preferences.favorites.contains(a.id) || baselineModel?.id == a.id
            let bf = modelStore.preferences.favorites.contains(b.id) || baselineModel?.id == b.id
            if af != bf { return af }
            return false
        }
    }
    private var creators: [String] {
        Array(Set(catalogModels.map(\.model_creator.name))).sorted()
    }
    private var roomiesBridge: RoomiesModelBridge {
        let macSilent = roomies.macIsSilent && roomies.snapshot.hasRealData
        return RoomiesModelBridge(readings: roomies.intelligenceReadings, now: roomies.now, macSilent: macSilent)
    }
    private var activeInspectedModel: AAModel? {
        if let id = selectedModelIDBinding.wrappedValue, let m = modelStore.catalog?.model(id: id) {
            return m
        }
        return baselineModel ?? rosterModels.first ?? catalogModels.first
    }

    var body: some View {
        GeometryReader { geo in
            let inlineInspector = (layoutMode == .splitWide && modelStore.catalog != nil && geo.size.width >= 760)
            if inlineInspector {
                HStack(alignment: .top, spacing: 14) {
                    mainColumn(inlineInspector: true)
                        .frame(maxWidth: .infinity)
                    if let active = activeInspectedModel {
                        ModelDetailInspectorView(
                            model: active,
                            modelStore: modelStore,
                            showsDismiss: false,
                            onRequestCouncilLink: { linkModel = $0 }
                        )
                        .frame(width: 340)
                        .padding(.top, 10)
                    }
                }
                .padding(.horizontal, 14)
            } else {
                mainColumn(inlineInspector: false)
            }
        }
        .onAppear {
            if !initializedScope {
                initializedScope = true
                scope = modelStore.preferences.defaultScope
                chartMode = modelStore.preferences.defaultChartMode
                sortMetricID = modelStore.preferences.defaultSortMetricID
                if !usesPublishedDashboard {
                    modelStore.autoInitializeRosterIfNeeded(activeReadings: roomies.trackedReadings)
                }
                if selectedModelIDBinding.wrappedValue == nil {
                    selectedModelIDBinding.wrappedValue = baselineModel?.id ?? rosterModels.first?.id
                }
            }
            Task { await modelStore.syncCouncilIfAvailable(force: false) }
        }
        .onChange(of: modelStore.catalog?.fetchedAt) { _, _ in
            if !usesPublishedDashboard {
                modelStore.autoInitializeRosterIfNeeded(activeReadings: roomies.trackedReadings)
            }
        }
        .onChange(of: chartMode) { _, new in modelStore.preferences.defaultChartMode = new }
        .onChange(of: sortMetricID) { _, new in modelStore.preferences.defaultSortMetricID = new }
        .onChange(of: scope) { _, new in
            modelStore.preferences.defaultScope = new
            if new != .overview { showPublishedRoster = false }
        }
        .sheet(item: $inspectedModel) { model in
            ModelDetailInspectorView(
                model: model,
                modelStore: modelStore,
                showsDismiss: true,
                onDismiss: { inspectedModel = nil },
                onRequestCouncilLink: { target in
                    inspectedModel = nil
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { linkModel = target }
                }
            )
            .environmentObject(roomies)
        }
        .sheet(isPresented: $showKey) { AAAPIKeySheet(modelStore: modelStore) }
        .sheet(isPresented: $showBenchmarkProviders) {
            NavigationStack {
                BenchmarkProviderSettings(modelStore: modelStore, onConfirm: { showBenchmarkProviders = false })
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { showBenchmarkProviders = false } } }
            }
        }
        .sheet(isPresented: Binding(get: { publishedChartModels != nil }, set: { if !$0 { publishedChartModels = nil } })) {
            NavigationStack {
                ScrollView {
                    chartDeck(
                        models: publishedChartModels ?? [],
                        benchmark: .canonical(modelStore.preferences.publishedLens.scoreMetric)
                    ) { model in
                        publishedChartModels = nil
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                            selectOrInspect(model, inlineInspector: false)
                        }
                    }.padding()
                }
                .navigationTitle("Interactive charts")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { publishedChartModels = nil } } }
            }
        }
        .sheet(isPresented: $showPersonalize) { PersonalizeBenchmarksSheet(modelStore: modelStore) }
        .sheet(isPresented: $showProvidersAndTiers) { ProviderRosterSheet(modelStore: modelStore).environmentObject(roomies) }
        .sheet(isPresented: $showCouncilSync) { CouncilSyncSheet(modelStore: modelStore) }
        .sheet(isPresented: $showWorkloads) { WorkloadEditorSheet(modelStore: modelStore) }
        .sheet(isPresented: $showSnapshots) { SnapshotHistorySheet(modelStore: modelStore) }
        .sheet(item: $linkModel) { model in councilLinkSheet(model) }
        .alert("Save comparison", isPresented: $showSaveComparison) {
            TextField("Name", text: $saveCompName)
            Button("Save") {
                let title = saveCompName.trimmingCharacters(in: .whitespacesAndNewlines)
                if !title.isEmpty {
                    let metric = IntelligenceMetric(rawValue: sortMetricID) ?? .intelligence
                    modelStore.preferences.comparisons.append(
                        .init(name: title, modelIDs: selection, metric: metric, benchmarkIDs: prioritized.map(\.id))
                    )
                }
            }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Save roster", isPresented: $showSaveRoster) {
            TextField("Name", text: $saveRosterName)
            Button("Save") {
                let title = saveRosterName.trimmingCharacters(in: .whitespacesAndNewlines)
                if !title.isEmpty {
                    var items = modelStore.preferences.savedRosters ?? []
                    items.append(.init(name: title, modelIDs: modelStore.preferences.roster, baselineModelID: modelStore.preferences.baselineModelID))
                    modelStore.preferences.savedRosters = items
                }
            }
            Button("Cancel", role: .cancel) {}
        }
    }

    // MARK: - Main Column

    private func mainColumn(inlineInspector: Bool) -> some View {
        VStack(spacing: 10) {
            headerBar(inlineInspector: inlineInspector)
            if let issue = modelStore.issue {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                    Text(issue).lineLimit(2)
                    Spacer()
                }
                .font(.caption)
                .foregroundStyle(.orange)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .phoneGlassCard(cornerRadius: 12)
                .padding(.horizontal, inlineInspector ? 0 : 12)
            }

            if modelStore.catalog == nil {
                onboardingView(inlineInspector: inlineInspector)
            } else if usesPublishedDashboard && scope == .overview && showPublishedRoster {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        Button("Published Benchmarks", systemImage: "chevron.left") { showPublishedRoster = false }
                            .font(.subheadline.weight(.semibold))
                        overviewSection(inlineInspector: false, includeCharts: false)
                        if rosterModels.isEmpty {
                            Button("Manage your quota roster") { showProvidersAndTiers = true }
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.bottom, 60)
                }
            } else if let catalog = modelStore.catalog, usesPublishedDashboard && scope == .overview {
                ScrollView {
                    PublishedBenchmarksView(
                        modelStore: modelStore, catalog: catalog,
                        onInspect: { selectOrInspect($0, inlineInspector: false) },
                        onOpenCharts: { publishedChartModels = $0 },
                        onOpenRoster: { showPublishedRoster = true }
                    )
                    .padding(.horizontal, 14)
                    .padding(.bottom, 60)
                }
            } else if modelStore.preferences.roster.isEmpty && scope == .overview {
                quickRosterBuilder(inlineInspector: inlineInspector)
            } else {
                scopeBar(inlineInspector: inlineInspector)
                ScrollView {
                    LazyVStack(spacing: 12) {
                        switch scope {
                        case .overview: overviewSection(inlineInspector: inlineInspector)
                        case .compare: compareSection(inlineInspector: inlineInspector)
                        case .releases: releasesSection(inlineInspector: inlineInspector)
                        case .value: valueSection(inlineInspector: inlineInspector)
                        case .discover: discoverSection(inlineInspector: inlineInspector)
                        case .saved: savedSection(inlineInspector: inlineInspector)
                        }
                        Color.clear.frame(height: 54)
                    }
                    .padding(.horizontal, inlineInspector ? 0 : 12)
                    .padding(.bottom, 12)
                }
            }

            footerAttribution(inlineInspector: inlineInspector)
        }
        .padding(.top, 8)
    }

    private var scopeTitle: String {
        guard modelStore.catalog != nil else { return "Model Intelligence" }
        if scope == .saved { return "Saved" }
        guard usesPublishedDashboard, scope == .overview else { return "Model Intelligence" }
        return showPublishedRoster ? "Roster & quota" : "Published Benchmarks"
    }

    // MARK: - Header & Provenance

    private func headerBar(inlineInspector: Bool) -> some View {
        HStack(alignment: .center, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(scopeTitle)
                    .font(.title3.weight(.bold))
                    .lineLimit(usesPublishedDashboard ? 2 : 1)
                    .minimumScaleFactor(0.82)
                HStack(spacing: 5) {
                    if let cache = modelStore.catalog {
                        let freshness = modelStore.isOfflineCached ? "Offline cache" : (modelStore.isStale ? "Stale" : cache.fetchedAt.formatted(.relative(presentation: .named)))
                        Text(modelStore.isDemoCatalog ? "AA v\(cache.indexVersion.formatted())"
                             : "AA v\(cache.indexVersion.formatted()) · \(freshness)")
                            .foregroundStyle((modelStore.isOfflineCached || modelStore.isStale) ? Color.orange : Color.secondary)
                    } else {
                        Text("Personal workspace").foregroundStyle(.secondary)
                    }
                    if modelStore.isDemoCatalog {
                        Text(usesPublishedDashboard ? "Demo data" : "Test data")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(.orange)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Capsule().fill(Color.orange.opacity(0.16)))
                    } else if let council = modelStore.council {
                        Text("· Council \(council.total_comparisons)")
                            .foregroundStyle(.indigo)
                    }
                }
                .font(.caption2)
                .lineLimit(1)
            }
            Spacer()
            if !usesPublishedDashboard {
                Button { showPersonalize = true } label: {
                    Image(systemName: "slider.horizontal.3").font(.subheadline.weight(.semibold))
                        .frame(width: 32, height: 32)
                }
                .buttonStyle(.bordered)
                .clipShape(Circle())
                .accessibilityLabel("Customize benchmarks and baseline")
                .accessibilityIdentifier("models-customize-button")
            }

            if modelStore.refreshing {
                ProgressView().frame(width: 32, height: 32)
            } else {
                Button { Task { await modelStore.refresh() } } label: {
                    Image(systemName: "arrow.clockwise").font(.subheadline.weight(.semibold))
                        .frame(width: 32, height: 32)
                }
                .buttonStyle(.bordered)
                .clipShape(Circle())
                .disabled(!modelStore.configured && !modelStore.isDemoCatalog)
                .accessibilityLabel("Refresh catalog")
            }

            Menu {
                if usesPublishedDashboard {
                    if modelStore.catalog != nil && scope == .overview {
                        Section {
                            ForEach(ModelWorkspaceScope.allCases.filter { $0 != .overview }) { item in
                                Button(item.title, systemImage: item.symbol) { scope = item }
                                    .accessibilityIdentifier("models-scope-\(item.rawValue)")
                            }
                        }
                    }
                    Button("Benchmark providers", systemImage: "person.2") { showBenchmarkProviders = true }
                    Button("Customize Benchmarks", systemImage: "slider.horizontal.3") { showPersonalize = true }
                } else {
                    Button("Providers & reasoning tiers", systemImage: "checklist") { showProvidersAndTiers = true }
                }
                Button("API key", systemImage: "key") { showKey = true }
                Button("Council evidence & sync", systemImage: "person.badge.shield.checkmark") { showCouncilSync = true }
                Button("Workloads", systemImage: "dial.medium") { showWorkloads = true }
                if !(modelStore.catalog != nil && scope == .overview) {
                    Button("Saved", systemImage: "bookmark") { scope = .saved }
                }
                #if DEBUG
                Divider()
                if modelStore.isDemoCatalog {
                    Button("Exit demo catalog", systemImage: "xmark.circle") { modelStore.exitDemoCatalog() }
                } else {
                    Button("Preview demo catalog", systemImage: "sparkles.rectangle.stack") { modelStore.activateDemoCatalog() }
                }
                #endif
            } label: {
                Image(systemName: "ellipsis.circle").font(.title3)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Model settings")
            .accessibilityIdentifier("benchmark-options")
        }
        .padding(.horizontal, inlineInspector ? 0 : 14)
    }

    // MARK: - Onboarding & Quick Roster Builder

    private func onboardingView(inlineInspector: Bool) -> some View {
        ScrollView {
            VStack(spacing: 16) {
                Image(systemName: "chart.xyaxis.line")
                    .font(.system(size: 46, weight: .light))
                    .foregroundStyle(Color.accentColor)
                Text("Your personal model dashboard")
                    .font(.title3.weight(.bold))
                Text("Connect Artificial Analysis’s free API to compare the exact model & reasoning variants you use, estimate API workload costs, track new releases against your roster, and pair them with your Council evidence.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                VStack(spacing: 10) {
                    if !modelStore.configured {
                        Button("Add free API key", systemImage: "key.fill") { showKey = true }
                            .buttonStyle(.borderedProminent)
                    } else {
                        Button("Load catalog", systemImage: "arrow.down.circle.fill") { Task { await modelStore.refresh() } }
                            .buttonStyle(.borderedProminent)
                    }
                    Link("Get a free API key at artificialanalysis.ai", destination: URL(string: "https://artificialanalysis.ai/data-api")!)
                        .font(.caption.weight(.medium))
                    #if DEBUG
                    Button("Explore with demo catalog") { modelStore.activateDemoCatalog() }
                        .buttonStyle(.bordered)
                        .font(.caption)
                    #endif
                }
            }
            .padding(24)
            .phoneGlassCard(cornerRadius: 24)
            .padding(.horizontal, inlineInspector ? 0 : 16)
            .padding(.top, 28)
        }
    }

    private func quickRosterBuilder(inlineInspector: Bool) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                ProviderModelHierarchyView(
                    modelStore: modelStore,
                    activeReadings: roomies.trackedReadings,
                    showsHeaderSummary: false
                )
                HStack {
                    Button("Browse all \(catalogModels.count)") { scope = .discover }
                        .buttonStyle(.bordered)
                    Spacer()
                    Button("Open Overview (\(modelStore.preferences.roster.count))") {
                        modelStore.preferences.rosterInitializedFromProviders = true
                        scope = .overview
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(modelStore.preferences.roster.isEmpty)
                }
            }
            .padding(.horizontal, inlineInspector ? 0 : 12)
            .padding(.bottom, 16)
        }
    }

    // MARK: - Scope Bar

    private func scopeBar(inlineInspector: Bool) -> some View {
        let upgradeCount = modelStore.diffReport.map { $0.frontierUpgrades.count + $0.valueAlternatives.count } ?? 0
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 5) {
                ForEach(ModelWorkspaceScope.allCases) { item in
                    let active = scope == item
                    Button {
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.78)) { scope = item }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: item.symbol).font(.system(size: 10.5, weight: .semibold))
                            Text(item.title).font(.system(size: 11.5, weight: active ? .semibold : .medium))
                            if item == .releases && upgradeCount > 0 {
                                Text("\(upgradeCount)")
                                    .font(.system(size: 9.5, weight: .bold).monospacedDigit())
                                    .padding(.horizontal, 4.5)
                                    .padding(.vertical, 1)
                                    .background(Capsule().fill(active ? Color.accentColor : Color.green.opacity(0.25)))
                                    .foregroundStyle(active ? Color.white : Color.green)
                            }
                        }
                        .padding(.horizontal, 8.5)
                        .padding(.vertical, 6.5)
                        .foregroundStyle(active ? Color.primary : Color.secondary)
                        .background(Capsule().fill(active ? Color.accentColor.opacity(0.18) : Color.primary.opacity(0.05)))
                        .overlay(Capsule().strokeBorder(active ? Color.accentColor.opacity(0.55) : Color.white.opacity(0.16), lineWidth: 0.7))
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("models-scope-\(item.rawValue)")
                }
            }
            .padding(.horizontal, inlineInspector ? 0 : 12)
        }
    }

    // MARK: - 1. Overview (Immediate Personalized Decision Dashboard)

    @ViewBuilder
    private func overviewSection(inlineInspector: Bool, includeCharts: Bool = true) -> some View {
        let bridge = roomiesBridge
        let readyNow = modelStore.catalog.flatMap { bridge.bestAvailableNow(in: $0, preferences: modelStore.preferences) }
        let diff = modelStore.diffReport

        // Ready-now recommendation card linking live Roomies quota + roster quality
        if let rec = readyNow {
            HStack(spacing: 10) {
                if let pid = rec.context.providerID {
                    RoomVendorMark(id: pid, size: 22)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(rec.preferredModelIsConstrained ? "SWITCH RECOMMENDED" : "BEST READY IN YOUR ROSTER")
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundStyle(rec.preferredModelIsConstrained ? Color.orange : Color.green)
                    Text(rec.model.name)
                        .font(.subheadline.weight(.bold))
                        .lineLimit(1)
                    HStack(spacing: 6) {
                        if let rem = rec.context.bindingRemainingPercent {
                            Text("\(QuotaFormat.percent(rem)) left")
                                .foregroundStyle(.green)
                        }
                        if let reason = rec.constrainedReason {
                            Text("· \(reason)").foregroundStyle(.orange)
                        } else if let score = rec.model.value(for: primaryQualityBenchmark.id) {
                            Text("· \(primaryQualityBenchmark.shortTitle) \(ModelBrandStyle.formatValue(score, descriptor: primaryQualityBenchmark))")
                                .foregroundStyle(.secondary)
                        }
                    }
                    .font(.caption2.monospacedDigit())
                    .lineLimit(1)
                }
                Spacer(minLength: 4)
                Button("Inspect") { selectOrInspect(rec.model, inlineInspector: inlineInspector) }
                    .font(.caption2.weight(.semibold))
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
            .padding(12)
            .phoneGlassCard(cornerRadius: 16)
        }

        // Living Diff Digest Banner (only when meaningful updates haven't been dismissed)
        if let diff, diff.hasMeaningfulChanges, !modelStore.preferences.acknowledgedDigestIDs.contains(diff.digestID) {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Label("Since your last snapshot", systemImage: "sparkles")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(Color.accentColor)
                    Spacer()
                    Button("See all") { scope = .releases }
                        .font(.caption2.weight(.semibold))
                    Button { modelStore.acknowledgeDigest(diff.digestID) } label: {
                        Image(systemName: "xmark").font(.caption2).foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
                Text(digestSummaryText(diff))
                    .font(.caption)
                    .foregroundStyle(.primary)
            }
            .padding(12)
            .phoneGlassCard(cornerRadius: 16)
        }

        // Interactive Native Swift Chart Deck (omitted on Duo Book left leaf where right leaf hosts the deck)
        if includeCharts && externalSelectedModelID == nil {
            chartDeck(models: rosterModels) { selectOrInspect($0, inlineInspector: inlineInspector) }
        }

        // Roster header, quick Providers & Tiers toggle & sort menu
        HStack(spacing: 10) {
            Text("Your Roster (\(rosterModels.count))")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            Spacer()
            Button {
                showProvidersAndTiers = true
            } label: {
                Label("Providers & Tiers", systemImage: "checklist")
                    .font(.caption.weight(.semibold))
            }
            .accessibilityIdentifier("models-providers-tiers-button")
            Button("Save") { saveRosterName = ""; showSaveRoster = true }
                .font(.caption.weight(.medium))
            Menu {
                ForEach(prioritized) { desc in
                    Button {
                        sortMetricID = desc.id
                    } label: {
                        Label(desc.title, systemImage: sortMetricID == desc.id ? "checkmark" : "")
                    }
                }
            } label: {
                Label(activeSortDescriptor.shortTitle, systemImage: "arrow.up.arrow.down")
                    .font(.caption.weight(.semibold))
            }
        }
        .padding(.horizontal, 4)

        // Compact 1-tap reasoning-tier pill strip
        if let catalog = modelStore.catalog {
            let tiers = RosterHierarchyBuilder.availableTiers(in: catalog)
            if !tiers.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 5) {
                        ForEach(tiers) { tier in
                            let enabled = !modelStore.preferences.disabledReasoningTiers.contains(tier)
                            Button {
                                withAnimation(.spring(response: 0.22, dampingFraction: 0.8)) {
                                    modelStore.toggleReasoningTier(tier, activeReadings: roomies.trackedReadings)
                                }
                            } label: {
                                HStack(spacing: 3) {
                                    Image(systemName: enabled ? "checkmark" : "xmark")
                                        .font(.system(size: 8.5, weight: .bold))
                                    Text(tier.shortTitle)
                                        .font(.system(size: 11, weight: enabled ? .semibold : .medium))
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .foregroundStyle(enabled ? Color.primary : Color.secondary)
                                .background(Capsule().fill(enabled ? Color.accentColor.opacity(0.15) : Color.primary.opacity(0.04)))
                                .overlay(Capsule().strokeBorder(enabled ? Color.accentColor.opacity(0.45) : Color.secondary.opacity(0.2), lineWidth: 0.6))
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("overview-tier-toggle-\(tier.rawValue)")
                        }
                    }
                }
            }
        }

        ForEach(rosterModels) { model in
            modelCard(model, bridge: bridge, compactContext: false, inlineInspector: inlineInspector)
        }
    }

    private func chartDeck(
        models: [AAModel], benchmark: BenchmarkDescriptor? = nil, onInspect: @escaping (AAModel) -> Void
    ) -> some View {
        ModelIntelligenceChartDeck(
            models: models,
            baselineModel: baselineModel,
            workload: modelStore.preferences.activeWorkload,
            primaryBenchmark: benchmark ?? primaryQualityBenchmark,
            prioritizedBenchmarks: prioritized,
            mode: $chartMode,
            viewports: $modelStore.preferences.chartViewports,
            selectedModelID: selectedModelIDBinding,
            onInspect: onInspect
        )
    }

    // MARK: - 2. Compare (Saved & Ad-Hoc Multi-Variant Matrix)

    @ViewBuilder
    private func compareSection(inlineInspector: Bool) -> some View {
        let compared = (modelStore.catalog?.sorted(catalogModels.filter { selection.contains($0.id) }, benchmarkID: sortMetricID) ?? [])

        HStack(spacing: 10) {
            Button("Add Roster") { selection.formUnion(modelStore.preferences.roster) }
                .buttonStyle(.bordered)
            Menu {
                if modelStore.preferences.comparisons.isEmpty {
                    Text("No saved comparisons yet")
                }
                ForEach(modelStore.preferences.comparisons) { saved in
                    Button(saved.name) {
                        selection = saved.modelIDs
                        sortMetricID = saved.metric.rawValue
                    }
                }
            } label: {
                Text("Saved")
            }
            .buttonStyle(.bordered)
            Spacer()
            Button("Save") { saveCompName = ""; showSaveComparison = true }
                .disabled(selection.isEmpty)
            Button("Clear") { selection.removeAll() }
                .disabled(selection.isEmpty)
        }
        .font(.caption.weight(.semibold))

        if compared.isEmpty {
            VStack(spacing: 10) {
                Image(systemName: "rectangle.split.2x1").font(.title).foregroundStyle(.secondary)
                Text("No models selected to compare").font(.subheadline.weight(.semibold))
                Text("Tap Add Roster, pick a saved comparison, or check variants in Catalog.")
                    .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
                Button("Load my roster") { selection.formUnion(modelStore.preferences.roster) }
                    .buttonStyle(.borderedProminent)
            }
            .padding(20)
            .frame(maxWidth: .infinity)
            .phoneGlassCard(cornerRadius: 18)
        } else {
            comparisonMatrixCard(models: compared)
            let bridge = roomiesBridge
            ForEach(compared) { m in modelCard(m, bridge: bridge, compactContext: true, inlineInspector: inlineInspector) }
        }
    }

    private func comparisonMatrixCard(models: [AAModel]) -> some View {
        let cols = prioritized + [.canonical(.inputPrice), .canonical(.outputPrice)].filter { c in
            !prioritized.contains(where: { $0.id == c.id })
        }

        return VStack(alignment: .leading, spacing: 10) {
            Text("Side-by-side Matrix")
                .font(.headline)
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Metric").font(.caption.bold()).frame(height: 44, alignment: .bottomLeading)
                    ForEach(cols) { desc in
                        let rowLabel = (desc.unit == "pts" || desc.shortTitle.contains(desc.unit)) ? desc.shortTitle : "\(desc.shortTitle) (\(desc.unit))"
                        Text(rowLabel)
                            .font(.caption2.weight(.semibold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                            .frame(height: 30, alignment: .leading)
                    }
                    Divider().frame(height: 8)
                    Text("Council")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.indigo)
                        .frame(height: 28, alignment: .leading)
                }
                .frame(width: 82, alignment: .leading)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 10) {
                        ForEach(models) { m in
                            VStack(alignment: .leading, spacing: 0) {
                                Text(m.name)
                                    .font(.caption2.weight(.bold))
                                    .lineLimit(2)
                                    .minimumScaleFactor(0.85)
                                    .frame(width: 108, height: 44, alignment: .bottomLeading)
                                ForEach(cols) { desc in
                                    let val = m.value(for: desc.id)
                                    let isBest = isRowBest(value: val, in: models, descriptor: desc)
                                    Text(ModelBrandStyle.formatValue(val, descriptor: desc))
                                        .font(.caption.monospacedDigit().weight(isBest ? .bold : .regular))
                                        .foregroundStyle(isBest ? Color.green : (val == nil ? Color.secondary : Color.primary))
                                        .frame(width: 108, height: 30, alignment: .leading)
                                }
                                Divider().frame(width: 108, height: 8)
                                Text(councilSummaryShort(for: m))
                                    .font(.caption2.monospacedDigit().weight(.semibold))
                                    .foregroundStyle(.indigo)
                                    .lineLimit(1)
                                    .frame(width: 108, height: 28, alignment: .leading)
                            }
                        }
                    }
                }
            }
            Text("Green marks the leader in each row. — means unavailable, never zero. Council scores are kept separate.")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .padding(14)
        .phoneGlassCard(cornerRadius: 18)
    }

    // MARK: - 3. Releases ("Worth Your Attention?" Living Radar)

    @ViewBuilder
    private func releasesSection(inlineInspector: Bool) -> some View {
        let diff = modelStore.diffReport
        if let diff {
            if let shift = diff.methodologyChanged {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "exclamationmark.arrow.triangle.2.circlepath")
                        .foregroundStyle(.orange)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("AA methodology updated: v\(shift.fromVersion.formatted()) → v\(shift.toVersion.formatted())")
                            .font(.subheadline.weight(.bold))
                        Text("Cross-version score shifts reflect the updated index definition, not necessarily model regressions.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                .padding(12)
                .phoneGlassCard(cornerRadius: 16)
            }

            if !diff.priceChanges.isEmpty {
                let groupedOrder: [(id: String, model: AAModel, changes: [ModelPriceChange])] = {
                    var seen: [String: Int] = [:]
                    var out: [(String, AAModel, [ModelPriceChange])] = []
                    for ch in diff.priceChanges {
                        if let idx = seen[ch.model.id] {
                            out[idx].2.append(ch)
                        } else {
                            seen[ch.model.id] = out.count
                            out.append((ch.model.id, ch.model, [ch]))
                        }
                    }
                    return out
                }()
                VStack(alignment: .leading, spacing: 8) {
                    Text("Pricing Changes").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    ForEach(groupedOrder.prefix(5), id: \.id) { group in
                        let inScope = group.changes.contains(where: \.isInUserScope)
                        VStack(alignment: .leading, spacing: 2) {
                            HStack {
                                Text(group.model.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                                Spacer()
                                if inScope {
                                    Text("On your list").font(.system(size: 9.5, weight: .semibold)).foregroundStyle(.secondary)
                                }
                            }
                            Text(group.changes.map { ch in
                                let short = ch.metric == .inputPrice ? "In" : (ch.metric == .outputPrice ? "Out" : ch.metric.shortTitle)
                                return "\(short) \(ModelBrandStyle.formatPrice(ch.oldPrice)) → \(ModelBrandStyle.formatPrice(ch.newPrice))"
                            }.joined(separator: "  ·  "))
                            .font(.caption.monospacedDigit().weight(.semibold))
                            .foregroundStyle(group.changes.allSatisfy(\.isDrop) ? Color.green : Color.orange)
                        }
                    }
                }
                .padding(12)
                .phoneGlassCard(cornerRadius: 16)
            }

            releaseGroup(title: "Beats Your Roster", color: .green, items: diff.frontierUpgrades, inlineInspector: inlineInspector)
            releaseGroup(title: "Smarter Value / Speed Alternatives", color: .accentColor, items: diff.valueAlternatives, inlineInspector: inlineInspector)
            releaseGroup(title: "New Variants of Models You Use", color: .indigo, items: diff.familyVariants, inlineInspector: inlineInspector)

            if !diff.belowFrontier.isEmpty {
                DisclosureGroup(isExpanded: $showBelowFrontier) {
                    VStack(spacing: 8) {
                        ForEach(diff.belowFrontier) { item in
                            releaseCard(item, accent: .secondary, inlineInspector: inlineInspector)
                        }
                    }
                    .padding(.top, 8)
                } label: {
                    Text("Other recent releases below your frontier (\(diff.belowFrontier.count))")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                .padding(12)
                .phoneGlassCard(cornerRadius: 16)
            }
        } else {
            Text("Load a catalog to evaluate new releases against your roster.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private func releaseGroup(title: String, color: Color, items: [ReleaseEvaluation], inlineInspector: Bool) -> some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("\(title) (\(items.count))")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(color)
                    .padding(.horizontal, 4)
                ForEach(items) { item in
                    releaseCard(item, accent: color, inlineInspector: inlineInspector)
                }
            }
        }
    }

    private func releaseCard(_ eval: ReleaseEvaluation, accent: Color, inlineInspector: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(eval.model.name).font(.subheadline.weight(.bold))
                        if eval.isNewlyAddedToCatalog {
                            Text("NEW").font(.system(size: 9, weight: .bold))
                                .padding(.horizontal, 5).padding(.vertical, 1.5)
                                .background(Capsule().fill(Color.green.opacity(0.16)))
                                .foregroundStyle(.green)
                        }
                    }
                    Text("\(eval.model.model_creator.name) · \(eval.model.release_date ?? "Unknown date")")
                        .font(.caption2).foregroundStyle(.secondary)
                }
                Spacer()
                Text(eval.headlineReason)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(accent)
                    .multilineTextAlignment(.trailing)
            }
            HStack(spacing: 10) {
                ForEach(prioritized.prefix(3)) { desc in
                    let val = eval.model.value(for: desc.id)
                    let delta = eval.deltasVsBaseline[desc.id]
                    VStack(alignment: .leading, spacing: 1) {
                        Text(desc.shortTitle).font(.system(size: 9.5)).foregroundStyle(.secondary)
                        HStack(spacing: 3) {
                            Text(ModelBrandStyle.formatValue(val, descriptor: desc))
                                .font(.caption.monospacedDigit().weight(.semibold))
                            if let d = delta, abs(d) > 0.05 {
                                Text(ModelBrandStyle.formatDelta(d, descriptor: desc))
                                    .font(.system(size: 9.5).monospacedDigit().weight(.semibold))
                                    .foregroundStyle(d > 0 ? Color.green : Color.orange)
                            }
                        }
                    }
                }
                Spacer()
                if baselineModel != nil {
                    Text("Δ vs base").font(.system(size: 9)).foregroundStyle(.secondary)
                }
                Button { modelStore.toggleRoster(eval.model.id) } label: {
                    Image(systemName: modelStore.preferences.roster.contains(eval.model.id) ? "checkmark.circle.fill" : "plus.circle")
                }
                Button { selectOrInspect(eval.model, inlineInspector: inlineInspector) } label: {
                    Image(systemName: "info.circle")
                }
            }
            .buttonStyle(.plain)
        }
        .padding(12)
        .phoneGlassCard(cornerRadius: 16)
    }

    // MARK: - 4. Value (Workload Cost Estimator vs Active Roomies Subscriptions)

    @ViewBuilder
    private func valueSection(inlineInspector: Bool) -> some View {
        let workload = modelStore.preferences.activeWorkload
        let scopeModels = Array(Set(rosterModels.map(\.id)).union(modelStore.preferences.watchlist))
            .compactMap { modelStore.catalog?.model(id: $0) }

        // Representative Workload Picker Card
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Representative Workload")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text(workload.name)
                        .font(.headline)
                    Text(workload.summary)
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Edit", systemImage: "slider.horizontal.3") { showWorkloads = true }
                    .font(.caption.weight(.semibold))
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(modelStore.preferences.workloads) { w in
                        let active = w.id == workload.id
                        Button {
                            modelStore.preferences.selectedWorkloadID = w.id
                        } label: {
                            Text(w.name)
                                .font(.caption.weight(active ? .semibold : .medium))
                                .padding(.horizontal, 10).padding(.vertical, 5)
                                .background(Capsule().fill(active ? Color.accentColor.opacity(0.18) : Color.primary.opacity(0.05)))
                                .foregroundStyle(active ? Color.primary : Color.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(14)
        .phoneGlassCard(cornerRadius: 18)

        // Estimated API Cost Bar Chart
        VStack(alignment: .leading, spacing: 8) {
            Text("Estimated Monthly API Cost (List Prices)")
                .font(.headline)
            Text("If you ran this workload purely via API token billing. Flat-rate subscriptions are separated below.")
                .font(.caption2).foregroundStyle(.secondary)
            WorkloadCostBarChart(models: scopeModels, workload: workload, onSelect: { selectOrInspect($0, inlineInspector: inlineInspector) })
        }
        .padding(14)
        .phoneGlassCard(cornerRadius: 18)

        // Clear Separation: Actual Roomies Subscriptions & Logged Usage
        let macSilent = roomies.macIsSilent && roomies.snapshot.hasRealData
        let subs = AmbientIntelligence.subscriptionIntelligence(readings: roomies.intelligenceReadings, banked: [], now: roomies.now, macSilent: macSilent)
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Your Active Roomies Subscriptions")
                    .font(.headline)
                Spacer()
                if subs.knownMonthlySpendUSD > 0 {
                    Text("$\(Int(subs.knownMonthlySpendUSD))/mo")
                        .font(.subheadline.monospacedDigit().weight(.bold))
                }
            }
            Text("Included flat-rate allowances and actual logged usage are tracked separately from AA API token prices.")
                .font(.caption2).foregroundStyle(.secondary)
            ForEach(roomies.trackedReadings.prefix(8)) { r in
                let synced = SyncedUsageSummary.from(balances: r.quota.balances)
                let val = UsageCost.planValuation(vendorRaw: r.id.rawValue, plan: r.quota.plan ?? "")
                HStack {
                    RoomVendorMark(id: r.id, size: 17)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(r.quota.name).font(.caption.weight(.semibold))
                        Text(r.quota.plan ?? "Plan unknown").font(.caption2).foregroundStyle(.secondary)
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 1) {
                        if let val, !val.isFreeQuota {
                            Text("$\(Int(val.monthly))/mo flat").font(.caption2.monospacedDigit().weight(.semibold))
                        }
                        if let synced {
                            Text("7d actual: \(UsageCost.formatWholeUSD(synced.weekUSD)) est.")
                                .font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .padding(14)
        .phoneGlassCard(cornerRadius: 18)
    }

    // MARK: - 5. Discover / Catalog

    @ViewBuilder
    private func discoverSection(inlineInspector: Bool) -> some View {
        let filtered = filteredCatalog()
        let bridge = roomiesBridge

        HStack {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("Search models or creators", text: $query)
                #if os(iOS)
                .textInputAutocapitalization(.never)
                #endif
                .autocorrectionDisabled()
            Menu {
                ForEach(modelStore.catalog?.availableBenchmarks() ?? []) { desc in
                    Button {
                        sortMetricID = desc.id
                    } label: {
                        Label(desc.title, systemImage: sortMetricID == desc.id ? "checkmark" : "")
                    }
                }
            } label: {
                Label(activeSortDescriptor.shortTitle, systemImage: "arrow.up.arrow.down")
                    .font(.caption.weight(.semibold))
            }
        }
        .padding(10)
        .phoneGlassCard(cornerRadius: 14)

        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                filterChip("Watchlist", active: watchlistOnly) { watchlistOnly.toggle() }
                filterChip("Reasoning tiers", active: variantsOnly) { variantsOnly.toggle() }
                filterChip("All creators", active: creatorFilter == nil) { creatorFilter = nil }
                ForEach(creators, id: \.self) { creator in
                    filterChip(creator, active: creatorFilter == creator) {
                        creatorFilter = (creatorFilter == creator) ? nil : creator
                    }
                }
            }
        }

        if filtered.isEmpty {
            Text("No matching models").font(.subheadline).foregroundStyle(.secondary).padding(24)
        } else {
            ForEach(filtered) { model in
                modelCard(model, bridge: bridge, compactContext: false, inlineInspector: inlineInspector)
            }
        }
    }

    private func filteredCatalog() -> [AAModel] {
        var list = catalogModels
        if watchlistOnly { list = list.filter { modelStore.preferences.watchlist.contains($0.id) } }
        if variantsOnly { list = list.filter { $0.reasoningVariant.isDistinctVariant } }
        if let creatorFilter { list = list.filter { $0.model_creator.name == creatorFilter } }
        if !query.isEmpty {
            list = list.filter { "\($0.name) \($0.model_creator.name) \($0.slug)".localizedCaseInsensitiveContains(query) }
        }
        return modelStore.catalog?.sorted(list, benchmarkID: sortMetricID) ?? list
    }

    // MARK: - Model Row Card

    private func modelCard(_ model: AAModel, bridge: RoomiesModelBridge, compactContext: Bool, inlineInspector: Bool) -> some View {
        let isBase = baselineModel?.id == model.id
        let isFav = modelStore.preferences.favorites.contains(model.id)
        let inRoster = modelStore.preferences.roster.contains(model.id)
        let inWatch = modelStore.preferences.watchlist.contains(model.id)
        let inCompare = selection.contains(model.id)
        let rCtx = bridge.context(for: model, preferences: modelStore.preferences)
        let cost = WorkloadCostEstimator.estimate(for: model, workload: modelStore.preferences.activeWorkload)
        let isSelected = selectedModelIDBinding.wrappedValue == model.id
        let link = modelStore.preferences.councilLinks[model.id]
        let councilEntry = link.flatMap { id in modelStore.council?.global.first(where: { $0.id == id }) }

        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 8) {
                if let pid = rCtx.providerID ?? ModelBrandStyle.providerID(for: model) {
                    RoomVendorMark(id: pid, size: 18)
                } else {
                    Circle().fill(ModelBrandStyle.color(for: model)).frame(width: 14, height: 14).padding(.top, 3)
                }
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        Text(model.name)
                            .font(.subheadline.weight(.bold))
                            .lineLimit(2)
                        if isBase {
                            Text("BASE")
                                .font(.system(size: 8.5, weight: .bold))
                                .foregroundStyle(Color.accentColor)
                                .padding(.horizontal, 5).padding(.vertical, 1.5)
                                .background(Capsule().fill(Color.accentColor.opacity(0.16)))
                        } else if isFav {
                            Image(systemName: "heart.fill").font(.caption2).foregroundStyle(.pink)
                        }
                    }
                    HStack(spacing: 5) {
                        Text(model.model_creator.name)
                        if let tier = model.reasoningVariant.variantLabel {
                            Text("· \(tier)")
                        }
                        if let cost {
                            Text("· \(ModelBrandStyle.formatMonthlyUSD(cost.monthlyUSD))")
                        }
                    }
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                }
                Spacer(minLength: 4)
                VStack(alignment: .trailing, spacing: 1) {
                    Text(ModelBrandStyle.formatValue(model.value(for: activeSortDescriptor.id), descriptor: activeSortDescriptor))
                        .font(.title3.monospacedDigit().weight(.bold))
                    Text(activeSortDescriptor.shortTitle)
                        .font(.system(size: 9.5))
                        .foregroundStyle(.secondary)
                }
            }

            // Prioritized benchmarks compact grid
            if !compactContext {
                HStack(spacing: 12) {
                    ForEach(prioritized.filter { $0.id != activeSortDescriptor.id }.prefix(3)) { desc in
                        let val = model.value(for: desc.id)
                        let delta = (baselineModel != nil && !isBase)
                            ? AACatalog.directionalDelta(model: model, vs: baselineModel!, benchmarkID: desc.id)
                            : nil
                        VStack(alignment: .leading, spacing: 1) {
                            HStack(spacing: 3) {
                                Text(ModelBrandStyle.formatValue(val, descriptor: desc))
                                    .font(.caption.monospacedDigit().weight(.semibold))
                                if let d = delta, abs(d) > 0.05 {
                                    Text(ModelBrandStyle.formatDelta(d, descriptor: desc))
                                        .font(.system(size: 9).monospacedDigit().weight(.semibold))
                                        .foregroundStyle(d > 0 ? Color.green : Color.orange)
                                }
                            }
                            Text(desc.shortTitle)
                                .font(.system(size: 9.5))
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                }
            }

            // Roomies Quota Strip
            if let pName = rCtx.providerName, let rem = rCtx.bindingRemainingPercent, let state = rCtx.poolState {
                let tint: Color = state == .verifiedReady ? .green : (state == .verifiedLow ? .orange : (state == .verifiedExhausted ? .red : .secondary))
                HStack(spacing: 5) {
                    Circle().fill(tint).frame(width: 6, height: 6)
                    Text("\(pName) \(QuotaFormat.percent(rem)) left" + (rCtx.resetCountdown.map { " · resets \($0)" } ?? ""))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(tint == .green ? Color.secondary : tint)
                    if rCtx.isIncludedInActivePlan {
                        Text("· Plan incl.").font(.caption2).foregroundStyle(.secondary)
                    }
                    Spacer()
                }
            }

            // Separate Council Evidence Strip
            if let link {
                HStack(spacing: 5) {
                    Image(systemName: "person.badge.shield.checkmark").font(.caption2).foregroundStyle(.indigo)
                    if let entry = councilEntry {
                        if let obs = entry.observedIndex {
                            Text("Council \(obs.formatted(.number.precision(.fractionLength(0...1)))) · \(entry.gateTier.label) · \(entry.n_raw) votes (n_eff \(entry.n_eff.formatted(.number.precision(.fractionLength(0...1)))))")
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(.indigo)
                                .lineLimit(1)
                                .minimumScaleFactor(0.85)
                        } else {
                            Text("Council linked · 0 comparisons yet")
                                .font(.caption2).foregroundStyle(.secondary)
                        }
                    } else {
                        Text("Council: \(link) not in report").font(.caption2).foregroundStyle(.secondary)
                    }
                    Spacer()
                }
            }

            // Action row
            HStack(spacing: 14) {
                Button { modelStore.toggleRoster(model.id) } label: {
                    Label("Roster", systemImage: inRoster ? "checkmark.circle.fill" : "plus.circle")
                        .foregroundStyle(inRoster ? Color.green : Color.secondary)
                }
                Button { modelStore.toggleWatch(model.id) } label: {
                    Image(systemName: inWatch ? "star.fill" : "star")
                        .foregroundStyle(inWatch ? Color.orange : Color.secondary)
                }
                Button {
                    if inCompare { selection.remove(model.id) } else { selection.insert(model.id) }
                } label: {
                    Image(systemName: inCompare ? "checkmark.square.fill" : "square")
                        .foregroundStyle(inCompare ? Color.accentColor : Color.secondary)
                }
                Spacer()
                Button { linkModel = model } label: {
                    Image(systemName: "link")
                        .foregroundStyle(link != nil ? Color.indigo : Color.secondary)
                }
                Button { selectOrInspect(model, inlineInspector: inlineInspector) } label: {
                    Image(systemName: "chevron.right.circle")
                        .foregroundStyle(.secondary)
                }
            }
            .font(.caption.weight(.medium))
            .buttonStyle(.plain)
        }
        .padding(12)
        .phoneGlassCard(cornerRadius: 16)
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(((inlineInspector || externalSelectedModelID != nil) && isSelected) ? Color.accentColor.opacity(0.85) : Color.clear, lineWidth: 1.5)
        )
        .contentShape(Rectangle())
        .onTapGesture { selectOrInspect(model, inlineInspector: inlineInspector) }
    }

    // MARK: - Helpers & Sheets

    private func selectOrInspect(_ model: AAModel, inlineInspector: Bool) {
        selectedModelIDBinding.wrappedValue = model.id
        if !inlineInspector && externalSelectedModelID == nil {
            inspectedModel = model
        }
    }

    private func filterChip(_ title: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.caption2.weight(active ? .bold : .medium))
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Capsule().fill(active ? Color.accentColor.opacity(0.20) : Color.primary.opacity(0.05)))
                .foregroundStyle(active ? Color.primary : Color.secondary)
        }
        .buttonStyle(.plain)
    }

    private func isRowBest(value: Double?, in models: [AAModel], descriptor: BenchmarkDescriptor) -> Bool {
        guard let value else { return false }
        let vals = models.compactMap { $0.value(for: descriptor.id) }
        guard vals.count > 1, let best = descriptor.lowerIsBetter ? vals.min() : vals.max() else { return false }
        return abs(value - best) < 0.0001
    }

    private func digestSummaryText(_ diff: CatalogDiffReport) -> String {
        var bullets: [String] = []
        if let m = diff.methodologyChanged {
            bullets.append("AA methodology updated v\(m.fromVersion.formatted()) → v\(m.toVersion.formatted())")
        }
        if !diff.frontierUpgrades.isEmpty {
            bullets.append("\(diff.frontierUpgrades.count) new release\(diff.frontierUpgrades.count == 1 ? "" : "s") beat your roster")
        }
        if !diff.valueAlternatives.isEmpty {
            bullets.append("\(diff.valueAlternatives.count) faster/cheaper alternative\(diff.valueAlternatives.count == 1 ? "" : "s")")
        }
        let drops = diff.priceChanges.filter { $0.isInUserScope && $0.isDrop }.count
        if drops > 0 {
            bullets.append("\(drops) price drop\(drops == 1 ? "" : "s") on your models")
        }
        return bullets.joined(separator: " · ")
    }

    private func councilSummaryShort(for model: AAModel) -> String {
        guard let link = modelStore.preferences.councilLinks[model.id] else { return "—" }
        guard let entry = modelStore.council?.global.first(where: { $0.id == link }),
              let obs = entry.observedIndex else { return "0 votes" }
        return "\(obs.formatted(.number.precision(.fractionLength(0...1)))) (n=\(entry.n_raw))"
    }

    private func footerAttribution(inlineInspector: Bool) -> some View {
        HStack {
            Link("Data: Artificial Analysis", destination: URL(string: "https://artificialanalysis.ai")!)
            Spacer()
            if let remaining = modelStore.quotaRemaining {
                Text("\(remaining) API calls left")
            } else if modelStore.isDemoCatalog {
                Text("Demo catalog · not live data")
                    .foregroundStyle(.orange)
            }
        }
        .font(.caption2)
        .foregroundStyle(.secondary)
        .padding(.horizontal, inlineInspector ? 0 : 14)
        .padding(.bottom, 6)
    }

    // MARK: - 6. Saved (Unified rosters, comparisons, history & reference)

    @ViewBuilder
    private func savedSection(inlineInspector: Bool) -> some View {
        let comparisons = modelStore.preferences.comparisons
        let rosters = modelStore.preferences.savedRosters ?? []
        let hasAnything = !comparisons.isEmpty || !rosters.isEmpty
            || !modelStore.preferences.roster.isEmpty || modelStore.preferences.baselineModelID != nil

        if !hasAnything {
            VStack(spacing: 10) {
                Image(systemName: "bookmark").font(.title).foregroundStyle(.secondary)
                Text("Nothing saved yet")
                    .font(.subheadline.weight(.semibold))
                Text("Save a comparison from Compare, a roster from Overview, or pick a reference baseline to keep it here.")
                    .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            .padding(24)
            .frame(maxWidth: .infinity)
            .phoneGlassCard(cornerRadius: 18)
        } else {
            if !comparisons.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Saved comparisons")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 4)
                    ForEach(comparisons) { saved in
                        HStack(spacing: 10) {
                            Image(systemName: "rectangle.split.2x1")
                                .foregroundStyle(.secondary)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(saved.name).font(.subheadline.weight(.semibold))
                                Text("\(saved.modelIDs.count) models · \(saved.metric.title)")
                                    .font(.caption2).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("Apply") {
                                selection = saved.modelIDs
                                sortMetricID = saved.metric.rawValue
                                scope = .compare
                            }
                            .font(.caption.weight(.semibold))
                            Button {
                                modelStore.preferences.comparisons.removeAll { $0.id == saved.id }
                            } label: {
                                Image(systemName: "minus.circle").foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(12)
                        .phoneGlassCard(cornerRadius: 14)
                    }
                }
            }

            if !rosters.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Saved rosters")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 4)
                    ForEach(rosters) { saved in
                        HStack(spacing: 10) {
                            Image(systemName: "person.2")
                                .foregroundStyle(.secondary)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(saved.name).font(.subheadline.weight(.semibold))
                                Text("\(saved.modelIDs.count) variants")
                                    .font(.caption2).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("Apply") {
                                modelStore.preferences.roster = saved.modelIDs
                                if let b = saved.baselineModelID { modelStore.preferences.baselineModelID = b }
                                scope = .overview
                            }
                            .font(.caption.weight(.semibold))
                            Button {
                                var items = modelStore.preferences.savedRosters ?? []
                                items.removeAll { $0.id == saved.id }
                                modelStore.preferences.savedRosters = items
                            } label: {
                                Image(systemName: "minus.circle").foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(12)
                        .phoneGlassCard(cornerRadius: 14)
                    }
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("History & reference")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 4)

                Button { showSnapshots = true } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "clock.arrow.circlepath").foregroundStyle(.secondary)
                        Text("Snapshot history")
                            .font(.subheadline)
                        Spacer()
                        Text("\(modelStore.history.snapshots.count) snapshots")
                            .font(.caption).foregroundStyle(.secondary)
                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                    }
                    .padding(12)
                    .phoneGlassCard(cornerRadius: 14)
                }
                .buttonStyle(.plain)

                HStack(spacing: 10) {
                    Image(systemName: "scope").foregroundStyle(.secondary)
                    Text("Reference baseline")
                        .font(.subheadline)
                    Spacer()
                    Menu {
                        Button("None") { modelStore.preferences.baselineModelID = nil }
                        ForEach(rosterModels) { m in
                            Button {
                                modelStore.setBaseline(m.id)
                            } label: {
                                if modelStore.preferences.baselineModelID == m.id {
                                    Label(m.name, systemImage: "checkmark")
                                } else {
                                    Text(m.name)
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text(baselineModel?.name ?? "None")
                                .font(.subheadline.weight(.medium))
                                .lineLimit(1)
                            Image(systemName: "chevron.up.chevron.down")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .accessibilityLabel("Reference baseline")
                }
                .padding(12)
                .phoneGlassCard(cornerRadius: 14)

                Button { showPersonalize = true } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "slider.horizontal.3").foregroundStyle(.secondary)
                        Text("Benchmarks & personalization")
                            .font(.subheadline)
                        Spacer()
                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                    }
                    .padding(12)
                    .phoneGlassCard(cornerRadius: 14)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func councilLinkSheet(_ model: AAModel) -> some View {
        let hint = model.model_creator.name.lowercased()
        let entries = (modelStore.council?.global ?? []).sorted { a, b in
            let am = a.id.lowercased().contains(hint.prefix(5))
            let bm = b.id.lowercased().contains(hint.prefix(5))
            if am != bm { return am }
            return a.id < b.id
        }

        return NavigationStack {
            List {
                if let report = modelStore.council {
                    Section("Council · \(report.total_comparisons) comparisons") {
                        Text("Pick the exact contestant matching \(model.name). Never guessed automatically.")
                            .font(.caption).foregroundStyle(.secondary)
                        Button("Unlink", role: .destructive) {
                            modelStore.preferences.councilLinks.removeValue(forKey: model.id)
                            linkModel = nil
                        }
                        ForEach(entries) { entry in
                            Button {
                                modelStore.preferences.councilLinks[model.id] = entry.id
                                linkModel = nil
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(entry.id).font(.subheadline)
                                    let scoreText = entry.observedIndex.map { $0.formatted(.number.precision(.fractionLength(0...1))) } ?? "no score yet"
                                    Text("\(entry.gateTier.label) · \(entry.n_raw) signals · \(scoreText)")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                } else {
                    Text("Import or sync a Council benchmark report first from the ⋯ menu.")
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Link Council Identity")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Done") { linkModel = nil } } }
        }
    }
}
#else
struct ModelIntelligenceView: View {
    enum LayoutMode { case compact, splitWide }
    var layoutMode: LayoutMode = .compact
    var externalSelectedModelID: Binding<String?>? = nil
    var usesPublishedDashboard = false
    var body: some View { EmptyView() }
}
#endif
