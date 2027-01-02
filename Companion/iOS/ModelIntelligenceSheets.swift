import LimitBarKit
import SwiftUI
#if DEBUG || ROOMIES_INTERNAL_TEST

// MARK: - Shared Model Detail & Baseline Inspector (Modal Sheet on iPhone, Pinned Pane on iPad/Duo Book)

struct ModelDetailInspectorView: View {
    let model: AAModel
    @ObservedObject var modelStore: ModelIntelligenceStore
    @EnvironmentObject var roomies: CompanionStore
    var showsDismiss: Bool = true
    var onDismiss: (() -> Void)? = nil
    var onRequestCouncilLink: (AAModel) -> Void

    private var catalog: AACatalog? { modelStore.catalog }
    private var baseline: AAModel? {
        modelStore.preferences.effectiveBaselineID(in: catalog).flatMap { catalog?.model(id: $0) }
    }
    private var isBaseline: Bool { baseline?.id == model.id }
    private var isFavorite: Bool { modelStore.preferences.favorites.contains(model.id) }
    private var inRoster: Bool { modelStore.preferences.roster.contains(model.id) }
    private var inWatchlist: Bool { modelStore.preferences.watchlist.contains(model.id) }

    var body: some View {
        let macSilent = roomies.macIsSilent && roomies.snapshot.hasRealData
        let bridge = RoomiesModelBridge(readings: roomies.intelligenceReadings, now: roomies.now, macSilent: macSilent)
        let rCtx = bridge.context(for: model, preferences: modelStore.preferences)
        let workload = modelStore.preferences.activeWorkload
        let cost = WorkloadCostEstimator.estimate(for: model, workload: workload)
        let councilLink = modelStore.preferences.councilLinks[model.id]
        let councilGlobal = councilLink.flatMap { id in modelStore.council?.global.first(where: { $0.id == id }) }
        let councilCategories = councilLink.map { id in modelStore.council?.categoryEntries(for: id) ?? [] } ?? []
        let allBenchmarks = catalog?.availableBenchmarks() ?? IntelligenceMetric.allCases.map(BenchmarkDescriptor.canonical)
        let prevSnap = catalog.flatMap { modelStore.history.previous(before: $0) }
        let prevModel = prevSnap?.model(id: model.id)
        let methodologyShifted = (prevSnap != nil && catalog != nil && prevSnap!.indexVersion != catalog!.indexVersion)

        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                // Header card
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .top, spacing: 10) {
                        if let pid = rCtx.providerID ?? ModelBrandStyle.providerID(for: model) {
                            RoomVendorMark(id: pid, size: 24)
                        } else {
                            Circle().fill(ModelBrandStyle.color(for: model)).frame(width: 20, height: 20)
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text(model.name)
                                .font(.headline)
                            Text("\(model.model_creator.name) · \(model.release_date ?? "Release date unknown")")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        if showsDismiss {
                            Button { onDismiss?() } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.title3)
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    HStack(spacing: 6) {
                        if isBaseline {
                            statusPill("BASELINE", color: .accentColor)
                        }
                        if let tier = model.reasoningVariant.variantLabel {
                            statusPill(tier, color: .secondary)
                        }
                        if let access = modelStore.preferences.accessOverrides[model.id] {
                            statusPill(access.title, color: .teal)
                        }
                    }

                    // Primary quick actions
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                        Button { modelStore.toggleRoster(model.id) } label: {
                            Label(inRoster ? "In Roster" : "Add to Roster", systemImage: inRoster ? "checkmark.circle.fill" : "plus.circle")
                                .font(.caption.weight(.semibold))
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .tint(inRoster ? .green : .accentColor)

                        Button { modelStore.setBaseline(model.id) } label: {
                            Label(isBaseline ? "Baseline" : "Set Baseline", systemImage: isBaseline ? "scope" : "target")
                                .font(.caption.weight(.semibold))
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .disabled(isBaseline)

                        Button { modelStore.toggleFavorite(model.id) } label: {
                            Label(isFavorite ? "Favorited" : "Favorite", systemImage: isFavorite ? "heart.fill" : "heart")
                                .font(.caption.weight(.semibold))
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .tint(isFavorite ? .pink : .secondary)

                        Button { modelStore.toggleWatch(model.id) } label: {
                            Label(inWatchlist ? "Watching" : "Watchlist", systemImage: inWatchlist ? "star.fill" : "star")
                                .font(.caption.weight(.semibold))
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .tint(inWatchlist ? .orange : .secondary)
                    }
                }
                .padding(14)
                .phoneGlassCard(cornerRadius: 18)

                // Roomies subscription & live quota card
                if let pName = rCtx.providerName {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("Roomies Access · \(pName)")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                            Spacer()
                            if let state = rCtx.poolState {
                                let label: String = switch state {
                                case .verifiedReady: "Ready"
                                case .verifiedLow: "Low"
                                case .verifiedExhausted: "Exhausted"
                                case .staleUnverified: "Stale"
                                case .unknownUnavailable: "Unavailable"
                                }
                                let color: Color = switch state {
                                case .verifiedReady: .green
                                case .verifiedLow: .orange
                                case .verifiedExhausted: .red
                                default: .secondary
                                }
                                statusPill(label, color: color)
                            }
                        }
                        HStack(spacing: 12) {
                            if let rem = rCtx.bindingRemainingPercent {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text("\(QuotaFormat.percent(rem)) left")
                                        .font(.title3.monospacedDigit().weight(.bold))
                                    Text(rCtx.bindingWindowLabel ?? "Pool")
                                        .font(.caption2).foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                            if let plan = rCtx.planSummary {
                                VStack(alignment: .trailing, spacing: 1) {
                                    Text(plan).font(.subheadline.weight(.semibold))
                                    if let mo = rCtx.planMonthlyUSD {
                                        Text("Flat plan · $\(Int(mo))/mo")
                                            .font(.caption2).foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                        if let cd = rCtx.resetCountdown {
                            Text("Resets in \(cd)").font(.caption2).foregroundStyle(.secondary)
                        }
                        if let actualUSD = rCtx.weekActualUsageUSD {
                            Text("Roomies 7-day actual logged usage: \(UsageCost.formatWholeUSD(actualUSD)) est. (distinct from API pricing)")
                                .font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                    .padding(14)
                    .phoneGlassCard(cornerRadius: 18)
                }

                // Council personal evidence (explicitly separated from AA scores)
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Label("Your Council Evidence", systemImage: "person.badge.shield.checkmark")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.indigo)
                        Spacer()
                        Button(councilLink == nil ? "Link" : "Change") {
                            onRequestCouncilLink(model)
                        }
                        .font(.caption.weight(.semibold))
                    }
                    if let link = councilLink {
                        if let entry = councilGlobal {
                            if let obs = entry.observedIndex {
                                HStack(alignment: .firstTextBaseline) {
                                    Text(obs.formatted(.number.precision(.fractionLength(0...1))))
                                        .font(.title2.monospacedDigit().weight(.bold))
                                        .foregroundStyle(.indigo)
                                    Text("personal index")
                                        .font(.caption).foregroundStyle(.secondary)
                                    Spacer()
                                    statusPill(entry.gateTier.label, color: entry.gateTier == .verified ? .green : .indigo)
                                }
                                Text("95% CI \(entry.index_ci_low.formatted(.number.precision(.fractionLength(0...1))))–\(entry.index_ci_high.formatted(.number.precision(.fractionLength(0...1)))) · \(entry.n_raw) votes (\(entry.n_eff.formatted(.number.precision(.fractionLength(0...1)))) eff.)")
                                    .font(.caption2).foregroundStyle(.secondary)
                                if let w = entry.wins, let l = entry.losses {
                                    let t = entry.ties ?? 0
                                    Text("Record: \(w)W / \(l)L / \(t)T" + (entry.ecao_usd.map { String(format: " · ECAO $%.2f", $0) } ?? ""))
                                        .font(.caption2).foregroundStyle(.secondary)
                                }
                                if !councilCategories.isEmpty {
                                    Divider().opacity(0.4)
                                    ForEach(councilCategories, id: \.category) { item in
                                        HStack {
                                            Text(item.category).font(.caption2).foregroundStyle(.secondary)
                                            Spacer()
                                            Text(item.entry.observedIndex.map { $0.formatted(.number.precision(.fractionLength(0...1))) } ?? "—")
                                                .font(.caption.monospacedDigit().weight(.semibold))
                                            Text("(\(item.entry.n_raw))").font(.caption2).foregroundStyle(.secondary)
                                        }
                                    }
                                }
                            } else {
                                Text("Linked to \(link) · 0 personal comparisons recorded yet. No personal score shown.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        } else {
                            Text("Linked to \(link) — absent from current Council report.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    } else {
                        Text("Not linked to a Council contestant yet. Explicit mapping ensures reasoning variants never mix.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Text("Kept separate from Artificial Analysis benchmarks.")
                        .font(.caption2).foregroundStyle(.tertiary)
                }
                .padding(14)
                .phoneGlassCard(cornerRadius: 18)

                // Workload API Cost Estimate
                VStack(alignment: .leading, spacing: 8) {
                    Text("API Cost · \(workload.name)")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    if let cost {
                        HStack {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(ModelBrandStyle.formatMonthlyUSD(cost.monthlyUSD))
                                    .font(.title3.monospacedDigit().weight(.bold))
                                Text("est. API spend / month")
                                    .font(.caption2).foregroundStyle(.secondary)
                            }
                            Spacer()
                            VStack(alignment: .trailing, spacing: 1) {
                                Text(String(format: "$%.4f / run", cost.perRunUSD))
                                    .font(.subheadline.monospacedDigit().weight(.semibold))
                                Text(String(format: "$%.2f / day", cost.dailyUSD))
                                    .font(.caption2).foregroundStyle(.secondary)
                            }
                        }
                        HStack(spacing: 12) {
                            Text("Input: \(ModelBrandStyle.formatPrice(model.value(.inputPrice)))/1M")
                            Text("Output: \(ModelBrandStyle.formatPrice(model.value(.outputPrice)))/1M")
                        }
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                    } else {
                        Text("Unavailable — missing AA input or output token pricing. Never fabricated or assumed $0.")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                }
                .padding(14)
                .phoneGlassCard(cornerRadius: 18)

                // Full Benchmark Table vs Baseline & Previous Snapshot
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Artificial Analysis Metrics")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Spacer()
                        if methodologyShifted, let prevSnap, let catalog {
                            Text("v\(prevSnap.indexVersion.formatted())→v\(catalog.indexVersion.formatted())")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.orange)
                        }
                    }
                    ForEach(allBenchmarks) { desc in
                        let val = model.value(for: desc.id)
                        let deltaBase = (baseline != nil && !isBaseline)
                            ? AACatalog.directionalDelta(model: model, vs: baseline!, benchmarkID: desc.id)
                            : nil
                        let snapDelta = prevModel.flatMap { old in
                            AACatalog.directionalDelta(model: model, vs: old, benchmarkID: desc.id)
                        }
                        HStack {
                            Text(desc.title)
                                .font(.caption)
                                .foregroundStyle(modelStore.preferences.hiddenBenchmarks.contains(desc.id) ? .tertiary : .primary)
                            Spacer()
                            if let d = deltaBase, abs(d) > 0.05 {
                                Text(ModelBrandStyle.formatDelta(d, descriptor: desc))
                                    .font(.caption2.monospacedDigit().weight(.semibold))
                                    .foregroundStyle(d > 0 ? Color.green : Color.orange)
                            }
                            if let sd = snapDelta, abs(sd) > 0.05 {
                                Text(methodologyShifted ? "Δ\(sd > 0 ? "+" : "")\(sd.formatted(.number.precision(.fractionLength(0...1))))*" : "(\(sd > 0 ? "+" : "")\(sd.formatted(.number.precision(.fractionLength(0...1)))))")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(methodologyShifted ? Color.orange : Color.secondary)
                            }
                            Text(ModelBrandStyle.formatValue(val, descriptor: desc))
                                .font(.caption.monospacedDigit().weight(.semibold))
                                .frame(minWidth: 50, alignment: .trailing)
                        }
                        .padding(.vertical, 1)
                    }
                    if methodologyShifted {
                        Text("* Methodology version changed between snapshots — treat deltas as cross-version, not same-scale regressions.")
                            .font(.caption2).foregroundStyle(.orange)
                    }
                    Text("— means unavailable from AA, not zero.")
                        .font(.caption2).foregroundStyle(.tertiary)
                }
                .padding(14)
                .phoneGlassCard(cornerRadius: 18)

                // Access override & Provider Link
                VStack(alignment: .leading, spacing: 8) {
                    Text("Personal Metadata").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    Picker("Access type", selection: Binding(
                        get: { modelStore.preferences.accessOverrides[model.id] ?? .evaluating },
                        set: { modelStore.preferences.accessOverrides[model.id] = $0 }
                    )) {
                        ForEach(ModelAccessKind.allCases) { kind in
                            Text(kind.title).tag(kind)
                        }
                    }
                    .font(.caption)
                }
                .padding(14)
                .phoneGlassCard(cornerRadius: 18)
            }
            .padding(showsDismiss ? 16 : 0)
        }
    }

    private func statusPill(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.system(size: 10, weight: .bold))
            .foregroundStyle(color)
            .padding(.horizontal, 7)
            .padding(.vertical, 2.5)
            .background(Capsule().fill(color.opacity(0.14)))
    }
}

// MARK: - Artificial Analysis API Key (stored-key state aware)

struct AAAPIKeySheet: View {
    @ObservedObject var modelStore: ModelIntelligenceStore
    @Environment(\.dismiss) private var dismiss
    @State private var keyEntry = ""

    var body: some View {
        NavigationStack {
            Form {
                if modelStore.configured {
                    Section {
                        Label("API key stored on this device", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                        if let remaining = modelStore.quotaRemaining {
                            LabeledContent("Free calls left today", value: "\(remaining)")
                        }
                        if let catalog = modelStore.catalog {
                            LabeledContent("Catalog", value: "AA v\(catalog.indexVersion.formatted()) · \(catalog.fetchedAt.formatted(date: .abbreviated, time: .shortened))")
                        }
                    } header: {
                        Text("Artificial Analysis")
                    } footer: {
                        Text("Your free key lives only in this device's Keychain (WhenUnlockedThisDeviceOnly). It is never backed up or synced.")
                    }
                } else {
                    Section {
                        Link("Create free key", destination: URL(string: "https://artificialanalysis.ai/data-api")!)
                    } header: {
                        Text("Connect Artificial Analysis")
                    } footer: {
                        Text("Free tier: up to 100 requests per 24h window. Get a key at artificialanalysis.ai, then paste it below.")
                    }
                }

                Section {
                    SecureField(modelStore.configured ? "Replace API key" : "Paste API key", text: $keyEntry)
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        #endif
                        .autocorrectionDisabled()
                    Button("Save key") {
                        modelStore.assignKey(keyEntry)
                        keyEntry = ""
                        if modelStore.configured { dismiss() }
                    }
                    .disabled(keyEntry.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    if modelStore.configured {
                        Button("Remove key", role: .destructive) {
                            modelStore.assignKey("")
                            dismiss()
                        }
                    }
                } header: {
                    Text(modelStore.configured ? "Replace or remove" : "Private device key")
                }

                Section {
                    Text("Internal personal use only. Catalog & preferences stay local and excluded from backup. API prices are never conflated with subscription fees.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Artificial Analysis")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { keyEntry = ""; dismiss() }
                }
            }
        }
    }
}

// MARK: - Personalize & Benchmarks Sheet

struct PersonalizeBenchmarksSheet: View {
    @ObservedObject var modelStore: ModelIntelligenceStore
    @Environment(\.dismiss) private var dismiss

    private var rosterModels: [AAModel] {
        (modelStore.catalog?.models ?? []).filter { modelStore.preferences.roster.contains($0.id) }
            .sorted { $0.name < $1.name }
    }

    var body: some View {
        NavigationStack {
            List {
                Section("Baseline Model") {
                    if rosterModels.isEmpty {
                        Text("Add models to your roster first to choose a baseline.")
                            .font(.caption).foregroundStyle(.secondary)
                    } else {
                        Picker("Reference baseline", selection: Binding(
                            get: { modelStore.preferences.baselineModelID ?? "" },
                            set: { modelStore.preferences.baselineModelID = $0.isEmpty ? nil : $0 }
                        )) {
                            Text("None").tag("")
                            ForEach(rosterModels) { m in
                                Text(m.name).tag(m.id)
                            }
                        }
                    }
                }

                Section {
                    Picker("Default overview chart", selection: $modelStore.preferences.defaultChartMode) {
                        ForEach(ModelChartMode.allCases) { mode in
                            Label(mode.title, systemImage: mode.symbol).tag(mode)
                        }
                    }
                    Picker("Default sort metric", selection: $modelStore.preferences.defaultSortMetricID) {
                        ForEach(modelStore.preferences.visiblePrioritizedBenchmarks) { desc in
                            Text(desc.title).tag(desc.id)
                        }
                    }
                    Picker("Default tab on open", selection: $modelStore.preferences.defaultScope) {
                        ForEach(ModelWorkspaceScope.allCases) { scope in
                            Text(scope.title).tag(scope)
                        }
                    }
                } header: {
                    Text("Saved Workspace Defaults")
                }

                Section {
                    ForEach(modelStore.preferences.prioritizedBenchmarks, id: \.self) { id in
                        let desc = BenchmarkDescriptor.resolve(id)
                        let hidden = modelStore.preferences.hiddenBenchmarks.contains(id)
                        HStack {
                            Image(systemName: hidden ? "eye.slash" : "eye.fill")
                                .foregroundStyle(hidden ? Color.secondary : Color.accentColor)
                                .frame(width: 20)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(desc.title)
                                    .font(.subheadline.weight(hidden ? .regular : .semibold))
                                    .foregroundStyle(hidden ? .secondary : .primary)
                                Text(desc.category.title + (desc.isDynamic ? " · catalog evaluation" : ""))
                                    .font(.caption2).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button(hidden ? "Show" : "Hide") {
                                modelStore.toggleBenchmarkHidden(id)
                            }
                            .font(.caption.weight(.semibold))
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                    }
                    .onMove { source, destination in
                        modelStore.moveBenchmarks(from: source, to: destination)
                    }
                } header: {
                    Text("Benchmarks That Matter (Drag to Reorder)")
                } footer: {
                    Text("The top visible quality benchmark drives charts, deltas, and Ready Now recommendations.")
                }
            }
            .environment(\.editMode, .constant(.active))
            .navigationTitle("Personalize")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .onAppear { modelStore.ensureAllBenchmarksInPriorityList() }
        }
    }
}

// MARK: - Council Sync & Import Sheet (Gated until Council ships)

#if ROOMIES_ENABLE_COUNCIL_UI
struct CouncilSyncSheet: View {
    @ObservedObject var modelStore: ModelIntelligenceStore
    @Environment(\.dismiss) private var dismiss
    @State private var endpointDraft = ""
    @State private var tokenDraft = ""
    @State private var showImporter = false

    var body: some View {
        NavigationStack {
            Form {
                Section("Current Personal Evidence") {
                    if let report = modelStore.council {
                        LabeledContent("Comparisons", value: "\(report.total_comparisons)")
                        LabeledContent("Contestants", value: "\(report.global.count)")
                        LabeledContent("Categories", value: "\(max(1, report.categories.count))")
                        LabeledContent("Generated", value: report.generated_at)
                        if let last = modelStore.lastCouncilSyncDate {
                            LabeledContent("Last synced", value: last.formatted(.relative(presentation: .named)))
                        }
                    } else {
                        Text("No Council report loaded yet.")
                            .foregroundStyle(.secondary)
                    }
                }

                Section("Import & Auto-Reload JSON") {
                    Button("Import Council benchmark JSON", systemImage: "square.and.arrow.down") {
                        showImporter = true
                    }
                    if modelStore.hasCouncilBookmark {
                        HStack {
                            Label("Auto-reload bookmark active", systemImage: "checkmark.circle.fill")
                                .font(.caption).foregroundStyle(.green)
                            Spacer()
                            Button("Clear", role: .destructive) { modelStore.clearCouncilBookmark() }
                                .font(.caption)
                        }
                    }
                    if ModelIntelligenceStore.hasLocalMacCouncilRuntime {
                        Button("Sync from local Mac Council CLI", systemImage: "arrow.triangle.2.circlepath") {
                            Task { await modelStore.syncCouncilIfAvailable(force: true) }
                        }
                    }
                }

                Section {
                    TextField("https://your-council-host", text: $endpointDraft)
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        #endif
                        .autocorrectionDisabled()
                    SecureField(modelStore.councilTokenConfigured ? "Replace Bearer token (optional)" : "Bearer token (optional)", text: $tokenDraft)
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        #endif
                        .autocorrectionDisabled()
                    HStack {
                        Button("Save & Sync") {
                            let clean = endpointDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                            modelStore.preferences.councilEndpointURL = clean.isEmpty ? nil : clean
                            if !tokenDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                modelStore.assignCouncilToken(tokenDraft)
                                tokenDraft = ""
                            }
                            Task { await modelStore.syncCouncilIfAvailable(force: true) }
                        }
                        Spacer()
                        if modelStore.councilSyncing { ProgressView() }
                    }
                    if modelStore.councilTokenConfigured {
                        Button("Remove saved token", role: .destructive) { modelStore.assignCouncilToken("") }
                    }
                } header: {
                    Text("Authorized Council Host Sync (Optional)")
                } footer: {
                    Text("Reads GET /preferences?mode=equal strictly read-only. Never sends prompts or merges Council votes into Artificial Analysis benchmarks.")
                }
            }
            .navigationTitle("Council Evidence")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .onAppear { endpointDraft = modelStore.preferences.councilEndpointURL ?? "" }
            .fileImporter(isPresented: $showImporter, allowedContentTypes: [.json]) { result in
                switch result {
                case .success(let url): modelStore.importCouncil(url)
                case .failure(let error): modelStore.issue = error.localizedDescription
                }
            }
        }
    }
}
#endif
#endif

// MARK: - Representative Workload Editor Sheet

struct WorkloadEditorSheet: View {
    @ObservedObject var modelStore: ModelIntelligenceStore
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var runsPerDay = 40.0
    @State private var inputTokens = 35_000
    @State private var outputTokens = 4_000
    @State private var editingID: UUID?

    var body: some View {
        NavigationStack {
            Form {
                Section("Saved Workloads") {
                    ForEach(modelStore.preferences.workloads) { w in
                        Button {
                            editingID = w.id
                            name = w.name
                            runsPerDay = w.runsPerDay
                            inputTokens = w.inputTokensPerRun
                            outputTokens = w.outputTokensPerRun
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(w.name).foregroundStyle(.primary)
                                    Text(w.summary).font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                if modelStore.preferences.selectedWorkloadID == w.id {
                                    Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.accentColor)
                                }
                            }
                        }
                    }
                    .onDelete { offsets in
                        for idx in offsets {
                            let id = modelStore.preferences.workloads[idx].id
                            modelStore.deleteWorkload(id: id)
                        }
                    }
                }

                Section(editingID == nil ? "Add Workload" : "Edit Workload") {
                    TextField("Name (e.g., PR Review Batch)", text: $name)
                    Stepper("Runs/day: \(Int(runsPerDay))", value: $runsPerDay, in: 1...2000, step: 5)
                    Stepper("Input tok/run: \(UsageCost.compactTokenCount(inputTokens))", value: $inputTokens, in: 500...500_000, step: 2_500)
                    Stepper("Output tok/run: \(UsageCost.compactTokenCount(outputTokens))", value: $outputTokens, in: 100...100_000, step: 500)
                    HStack {
                        Button(editingID == nil ? "Save New Workload" : "Update Workload") {
                            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !trimmed.isEmpty else { return }
                            let w = RepresentativeWorkload(
                                id: editingID ?? UUID(),
                                name: trimmed,
                                runsPerDay: runsPerDay,
                                inputTokensPerRun: inputTokens,
                                outputTokensPerRun: outputTokens
                            )
                            modelStore.saveWorkload(w)
                            editingID = nil
                            name = ""
                        }
                        .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        if editingID != nil {
                            Spacer()
                            Button("Cancel Edit") { editingID = nil; name = "" }
                        }
                    }
                }
            }
            .navigationTitle("Workloads")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}

#if DEBUG || ROOMIES_INTERNAL_TEST
// MARK: - Snapshot History Sheet

struct SnapshotHistorySheet: View {
    @ObservedObject var modelStore: ModelIntelligenceStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if modelStore.history.snapshots.isEmpty {
                    Text("No snapshots recorded yet.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(Array(modelStore.history.snapshots.reversed().enumerated()), id: \.offset) { idx, snap in
                        VStack(alignment: .leading, spacing: 3) {
                            HStack {
                                Text("AA v\(snap.indexVersion.formatted())")
                                    .font(.headline)
                                if idx == 0 {
                                    Text("LATEST")
                                        .font(.system(size: 9, weight: .bold))
                                        .padding(.horizontal, 6).padding(.vertical, 2)
                                        .background(Capsule().fill(Color.green.opacity(0.16)))
                                        .foregroundStyle(.green)
                                }
                                Spacer()
                                Text("\(snap.models.count) models")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                            Text(snap.fetchedAt.formatted(date: .abbreviated, time: .shortened))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .navigationTitle("Snapshot History")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}

// MARK: - Provider -> Model Family -> Reasoning Level Hierarchy Picker

struct ProviderRosterSheet: View {
    @ObservedObject var modelStore: ModelIntelligenceStore
    @EnvironmentObject private var roomies: CompanionStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                ProviderModelHierarchyView(
                    modelStore: modelStore,
                    activeReadings: roomies.trackedReadings,
                    showsHeaderSummary: true
                )
                .padding(14)
            }
            .background(PhoneBackdropView())
            .navigationTitle("Providers & Tiers")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}

struct ProviderModelHierarchyView: View {
    @ObservedObject var modelStore: ModelIntelligenceStore
    let activeReadings: [ProviderReading]
    var showsHeaderSummary: Bool = true

    @State private var expandedProviders: Set<String> = []
    @State private var expandedFamilies: Set<String> = []
    @State private var showAllFamiliesFor: Set<String> = []

    private var primaryQualityID: String {
        modelStore.preferences.visiblePrioritizedBenchmarks.first(where: { $0.category == .quality })?.id
            ?? IntelligenceMetric.intelligence.rawValue
    }

    private var tree: [RosterHierarchyBuilder.ProviderNode] {
        guard let catalog = modelStore.catalog else { return [] }
        return RosterHierarchyBuilder.buildTree(
            catalog: catalog,
            activeReadings: activeReadings,
            preferences: modelStore.preferences,
            primaryMetricID: primaryQualityID
        )
    }

    private var availableTiers: [CanonicalReasoningTier] {
        guard let catalog = modelStore.catalog else { return [] }
        return RosterHierarchyBuilder.availableTiers(in: catalog)
    }

    private var detectedNames: String {
        let names = tree.filter(\.isUsedInRoomies).map(\.displayName)
        return names.isEmpty ? "No direct labs detected" : names.joined(separator: ", ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Auto-select from active Roomies providers
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .center, spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(showsHeaderSummary ? "Your Roomies Providers" : "Pick providers, models & tiers")
                            .font(.subheadline.weight(.bold))
                        Text("Detected: \(detectedNames)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button {
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.8)) {
                            modelStore.syncRosterFromActiveProviders(activeReadings: activeReadings)
                        }
                    } label: {
                        Label("Auto-select", systemImage: "sparkles")
                            .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .accessibilityIdentifier("sync-roomies-providers-button")
                }

                Text("Tap a checkbox to toggle a whole provider or model family. Tap the arrow to unfold models and reasoning levels (e.g. Fable, Ultra, XHigh).")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .padding(12)
            .phoneGlassCard(cornerRadius: 16)

            // Quick global Reasoning Level toggles
            if !availableTiers.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Reasoning Levels")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text("1-tap across selected models")
                            .font(.system(size: 10))
                            .foregroundStyle(.tertiary)
                    }
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)], spacing: 6) {
                        ForEach(availableTiers) { tier in
                            let enabled = !modelStore.preferences.disabledReasoningTiers.contains(tier)
                            Button {
                                withAnimation(.spring(response: 0.24, dampingFraction: 0.8)) {
                                    modelStore.toggleReasoningTier(tier, activeReadings: activeReadings)
                                }
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: enabled ? "checkmark.circle.fill" : "circle")
                                        .font(.system(size: 11, weight: .semibold))
                                    Text(tier.title)
                                        .font(.caption.weight(enabled ? .semibold : .medium))
                                        .lineLimit(1)
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 6)
                                .foregroundStyle(enabled ? Color.primary : Color.secondary)
                                .background(
                                    Capsule().fill(enabled ? Color.accentColor.opacity(0.18) : Color.primary.opacity(0.05))
                                )
                                .overlay(
                                    Capsule().strokeBorder(enabled ? Color.accentColor.opacity(0.55) : Color.secondary.opacity(0.25), lineWidth: 0.8)
                                )
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("tier-toggle-\(tier.rawValue)")
                        }
                    }
                }
                .padding(12)
                .phoneGlassCard(cornerRadius: 16)
            }

            // Expandable Provider -> Model Family -> Reasoning Variant tree
            ForEach(tree) { provider in
                providerCard(provider)
            }
        }
    }

    private func providerCard(_ provider: RosterHierarchyBuilder.ProviderNode) -> some View {
        let selectedCount = provider.selectedCount(in: modelStore.preferences.roster)
        let isExpanded = expandedProviders.contains(provider.id)
        let stateIcon: String = {
            if selectedCount == 0 { return "circle" }
            if selectedCount == provider.allModelIDs.count { return "checkmark.circle.fill" }
            return "minus.circle.fill"
        }()

        let showAll = showAllFamiliesFor.contains(provider.id)
        let visibleFamilies: [RosterHierarchyBuilder.FamilyNode] = {
            if showAll || provider.families.count <= 8 { return provider.families }
            let selected = provider.families.filter { $0.selectedCount(in: modelStore.preferences.roster) > 0 }
            let rest = provider.families.filter { $0.selectedCount(in: modelStore.preferences.roster) == 0 }
            return selected + Array(rest.prefix(max(0, 8 - selected.count)))
        }()
        let hiddenCount = max(0, provider.families.count - visibleFamilies.count)

        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Button {
                    withAnimation(.spring(response: 0.24, dampingFraction: 0.82)) {
                        modelStore.toggleProviderNode(provider)
                    }
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: stateIcon)
                            .font(.title3)
                            .foregroundStyle(selectedCount > 0 ? Color.accentColor : Color.secondary)
                        if let pid = provider.roomiesProviderID {
                            RoomVendorMark(id: pid, size: 20)
                        } else {
                            ProviderInitialMark(name: provider.displayName, size: 20)
                        }
                        VStack(alignment: .leading, spacing: 1) {
                            HStack(spacing: 6) {
                                Text(provider.displayName)
                                    .font(.subheadline.weight(.bold))
                                    .foregroundStyle(.primary)
                                if provider.isUsedInRoomies {
                                    Text("Using")
                                        .font(.system(size: 9, weight: .bold))
                                        .foregroundStyle(.green)
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 1.5)
                                        .background(Capsule().fill(Color.green.opacity(0.15)))
                                }
                            }
                            Text("\(selectedCount) of \(provider.allModelIDs.count) variants · \(provider.families.count) families")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("provider-toggle-\(provider.id)")

                Button {
                    withAnimation(.spring(response: 0.26, dampingFraction: 0.82)) {
                        if isExpanded { expandedProviders.remove(provider.id) }
                        else { expandedProviders.insert(provider.id) }
                    }
                } label: {
                    Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 34, height: 34)
                        .background(Circle().fill(Color.primary.opacity(0.05)))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isExpanded ? "Collapse \(provider.displayName)" : "Expand \(provider.displayName)")
                .accessibilityIdentifier("provider-expand-\(provider.id)")
            }
            .padding(12)

            if isExpanded {
                Divider().opacity(0.35).padding(.horizontal, 12)
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(visibleFamilies) { family in
                        familyRow(family)
                    }
                    if hiddenCount > 0 {
                        Button("Show \(hiddenCount) more model families") {
                            showAllFamiliesFor.insert(provider.id)
                        }
                        .font(.caption.weight(.semibold))
                        .padding(.leading, 32)
                        .padding(.vertical, 6)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
            }
        }
        .phoneGlassCard(cornerRadius: 16)
    }

    private func familyRow(_ family: RosterHierarchyBuilder.FamilyNode) -> some View {
        let selCount = family.selectedCount(in: modelStore.preferences.roster)
        let isExpanded = expandedFamilies.contains(family.id)
        let icon: String = {
            if selCount == 0 { return "circle" }
            if selCount == family.variants.count { return "checkmark.circle.fill" }
            return "minus.circle.fill"
        }()

        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Button {
                    withAnimation(.spring(response: 0.22, dampingFraction: 0.85)) {
                        modelStore.toggleFamilyNode(family)
                    }
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: icon)
                            .font(.body)
                            .foregroundStyle(selCount > 0 ? Color.green : Color.secondary)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(family.title)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(selCount > 0 ? .primary : .secondary)
                            HStack(spacing: 6) {
                                if let top = family.topScore {
                                    Text("Top \(top.formatted(.number.precision(.fractionLength(0...1))))")
                                }
                                if family.variants.count > 1 {
                                    Text("· \(selCount)/\(family.variants.count) tiers")
                                } else if let tier = family.variants.first?.reasoningVariant.variantLabel {
                                    Text("· \(tier)")
                                }
                            }
                            .font(.system(size: 10).monospacedDigit())
                            .foregroundStyle(.secondary)
                        }
                        Spacer()
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("family-toggle-\(family.id)")

                if family.hasMultipleVariantsOrTier {
                    let preferred = RosterHierarchyBuilder.preferredVariant(in: family, preferences: modelStore.preferences)
                    Menu {
                        ForEach(family.variants) { variant in
                            Button {
                                modelStore.setFamilyReasoningVariant(variant, family: family)
                            } label: {
                                if variant.id == preferred.id {
                                    Label(variant.reasoningVariant.variantLabel ?? "Standard", systemImage: "checkmark")
                                } else {
                                    Text(variant.reasoningVariant.variantLabel ?? "Standard")
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 3) {
                            Text(preferred.reasoningVariant.variantLabel ?? "Std")
                                .font(.system(size: 10.5, weight: .semibold))
                                .lineLimit(1)
                            Image(systemName: "chevron.down")
                                .font(.system(size: 8, weight: .bold))
                        }
                        .foregroundStyle(Color.accentColor)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(Color.accentColor.opacity(0.12)))
                    }
                    .accessibilityLabel("Reasoning level for \(family.title)")
                    .accessibilityIdentifier("family-effort-\(family.id)")
                }

                if family.hasMultipleVariantsOrTier {
                    Button {
                        withAnimation(.spring(response: 0.24, dampingFraction: 0.82)) {
                            if isExpanded { expandedFamilies.remove(family.id) }
                            else { expandedFamilies.insert(family.id) }
                        }
                    } label: {
                        Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.secondary)
                            .frame(width: 28, height: 28)
                            .background(Circle().fill(Color.primary.opacity(0.04)))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(isExpanded ? "Collapse \(family.title) reasoning levels" : "Expand \(family.title) reasoning levels")
                    .accessibilityIdentifier("family-expand-\(family.id)")
                }
            }
            .padding(.vertical, 5)
            .padding(.leading, 8)

            if isExpanded {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(family.variants) { variant in
                        let on = modelStore.preferences.roster.contains(variant.id)
                        let isBase = modelStore.preferences.baselineModelID == variant.id
                        HStack(spacing: 8) {
                            Button {
                                withAnimation(.spring(response: 0.2, dampingFraction: 0.85)) {
                                    modelStore.toggleVariantModel(variant)
                                }
                            } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: on ? "checkmark.square.fill" : "square")
                                        .font(.subheadline)
                                        .foregroundStyle(on ? Color.accentColor : Color.secondary)
                                    Text(variant.reasoningVariant.variantLabel ?? "Standard")
                                        .font(.caption.weight(on ? .semibold : .regular))
                                        .foregroundStyle(on ? .primary : .secondary)
                                    if isBase {
                                        Text("BASE")
                                            .font(.system(size: 8.5, weight: .bold))
                                            .foregroundStyle(Color.accentColor)
                                            .padding(.horizontal, 4)
                                            .padding(.vertical, 1)
                                            .background(Capsule().fill(Color.accentColor.opacity(0.14)))
                                    }
                                    Spacer()
                                    let score = variant.value(for: primaryQualityID).map { $0.formatted(.number.precision(.fractionLength(0...1))) } ?? "—"
                                    let spd = variant.value(.speed).map { "\(Int($0)) tok/s" } ?? "—"
                                    Text("\(score) · \(spd)")
                                        .font(.system(size: 10).monospacedDigit())
                                        .foregroundStyle(.secondary)
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("variant-toggle-\(variant.id)")
                        }
                        .padding(.leading, 32)
                        .padding(.trailing, 8)
                        .padding(.vertical, 4)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(on ? 0.04 : 0.015)))
                    }
                }
                .padding(.bottom, 4)
            }
        }
    }
}
#endif
