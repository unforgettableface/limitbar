import LimitBarKit
import SwiftUI

// MARK: - Faithful Multi-Source Model Card (No Unshipped Council UI, No AA Leakage)

struct MultiSourceModelCardSheet: View {
    let model: UnifiedModelRecord
    @ObservedObject var modelStore: ModelIntelligenceStore
    @EnvironmentObject private var roomies: CompanionStore
    var showsDismiss: Bool = true
    var onDismiss: (() -> Void)? = nil

    private var snapshot: MultiSourceBenchmarkSnapshot { modelStore.multiSourceSnapshot }
    private var isSelected: Bool { modelStore.activeComparisonIDs.contains(model.id) }
    private var inRoster: Bool { modelStore.preferences.roster.contains(model.id) }
    private var inWatchlist: Bool { modelStore.preferences.watchlist.contains(model.id) }
    private var isBaseline: Bool { modelStore.preferences.baselineModelID == model.id }

    private var roomiesContext: ModelRoomiesContext {
        let macSilent = roomies.macIsSilent && roomies.snapshot.hasRealData
        let bridge = RoomiesModelBridge(readings: roomies.intelligenceReadings, now: roomies.now, macSilent: macSilent)
        let synthetic = AAModel(
            id: model.id,
            name: model.identity.displayTitle,
            slug: model.identity.familyKey,
            model_creator: .init(id: model.identity.providerKey, name: model.identity.providerDisplayName)
        )
        return bridge.context(for: synthetic, preferences: modelStore.preferences)
    }

    var body: some View {
        let rCtx = roomiesContext
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                headerCard(rCtx)

                if rCtx.providerName != nil {
                    roomiesQuotaCard(rCtx)
                }

                if let meta = model.metadata {
                    metadataCard(meta)
                }

                benchmarksBySourceSection

                provenanceDetailsSection
            }
            .padding(showsDismiss ? 16 : 0)
        }
        .accessibilityIdentifier("multisource-model-card")
    }

    private func headerCard(_ rCtx: ModelRoomiesContext) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                if let pid = rCtx.providerID ?? RosterHierarchyBuilder.roomiesProviderID(forKey: model.identity.providerKey) {
                    RoomVendorMark(id: pid, size: 24)
                } else {
                    ProviderInitialMark(name: model.identity.providerDisplayName, size: 24)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.identity.familyTitle)
                        .font(.headline)
                    Text("\(model.identity.providerDisplayName) · \(model.releaseDateString ?? "Release date unspecified")")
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
                pill(model.identity.shortEffortLabel,
                     color: model.identity.executionMode == .persistent ? .purple : .accentColor)
                pill(model.identity.availability.title,
                     color: model.identity.availability == .currentConsumer ? .green : .secondary)
                if model.metadata?.isOpenWeight == true {
                    pill("Open Weights", color: .teal)
                }
                if isBaseline {
                    pill("Reference", color: .blue)
                }
            }

            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                Button { modelStore.toggleComparisonModel(model.id) } label: {
                    Label(isSelected ? "In Comparison" : "Compare",
                          systemImage: isSelected ? "checkmark.circle.fill" : "plus.circle")
                        .font(.caption.weight(.semibold))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .tint(isSelected ? .accentColor : .secondary)

                Button { modelStore.toggleRoster(model.id) } label: {
                    Label(inRoster ? "Saved to Roster" : "Save to Roster",
                          systemImage: inRoster ? "checkmark.circle.fill" : "person.crop.circle.badge.plus")
                        .font(.caption.weight(.semibold))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .tint(inRoster ? .green : .secondary)

                Button { modelStore.toggleWatch(model.id) } label: {
                    Label(inWatchlist ? "On Watchlist" : "Watchlist",
                          systemImage: inWatchlist ? "bookmark.fill" : "bookmark")
                        .font(.caption.weight(.semibold))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .tint(inWatchlist ? .orange : .secondary)

                Button { modelStore.setBaseline(model.id) } label: {
                    Label(isBaseline ? "Reference" : "Set Reference",
                          systemImage: isBaseline ? "scope" : "target")
                        .font(.caption.weight(.semibold))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .disabled(isBaseline)
            }
        }
        .padding(14)
        .phoneGlassCard(cornerRadius: 18)
    }

    private func roomiesQuotaCard(_ rCtx: ModelRoomiesContext) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Observed Roomies Access · \(rCtx.providerName ?? "")")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                if let state = rCtx.poolState {
                    let (label, color): (String, Color) = switch state {
                    case .verifiedReady: ("Ready", .green)
                    case .verifiedLow: ("Low", .orange)
                    case .verifiedExhausted: ("Exhausted", .red)
                    case .staleUnverified: ("Stale", .secondary)
                    case .unknownUnavailable: ("Unavailable", .secondary)
                    }
                    pill(label, color: color)
                }
            }
            HStack(spacing: 12) {
                if let rem = rCtx.bindingRemainingPercent {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("\(QuotaFormat.percent(rem)) left")
                            .font(.title3.monospacedDigit().weight(.bold))
                        Text(rCtx.bindingWindowLabel ?? "Quota window")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if let plan = rCtx.planSummary {
                    VStack(alignment: .trailing, spacing: 1) {
                        Text(plan).font(.subheadline.weight(.semibold))
                        if let mo = rCtx.planMonthlyUSD {
                            Text("Flat plan · $\(Int(mo))/mo")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            if let reset = rCtx.resetCountdown {
                Text("Resets in \(reset)").font(.caption2).foregroundStyle(.secondary)
            }
            if let actualUSD = rCtx.weekActualUsageUSD {
                Text("Observed 7-day logged usage: \(UsageCost.formatWholeUSD(actualUSD)) est.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Text("Observed provider quota & subscription plans are separate from published benchmark scores and API list prices.")
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
        .padding(14)
        .phoneGlassCard(cornerRadius: 18)
    }

    private func metadataCard(_ meta: ModelMetadataRecord) -> some View {
        let workload = modelStore.preferences.activeWorkload
        let est = model.listPriceWorkloadEstimate(for: workload)
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Model Card Metadata")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                if let url = meta.sourceURL {
                    Link("OpenRouter", destination: url).font(.caption2.weight(.semibold))
                }
            }
            if let desc = meta.description, !desc.isEmpty {
                Text(desc)
                    .font(.caption)
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 14) {
                if let ctx = meta.contextLength {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(UsageCost.compactTokenCount(ctx))
                            .font(.subheadline.monospacedDigit().weight(.bold))
                        Text("Context window").font(.caption2).foregroundStyle(.secondary)
                    }
                }
                if let maxOut = meta.maxOutputTokens {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(UsageCost.compactTokenCount(maxOut))
                            .font(.subheadline.monospacedDigit().weight(.bold))
                        Text("Max output").font(.caption2).foregroundStyle(.secondary)
                    }
                }
                if !meta.inputModalities.isEmpty {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(meta.inputModalities.joined(separator: ", "))
                            .font(.caption.weight(.semibold))
                        Text("Inputs").font(.caption2).foregroundStyle(.secondary)
                    }
                }
                Spacer()
            }
            if meta.listInputPricePerMillionUSD != nil || meta.listOutputPricePerMillionUSD != nil {
                Divider()
                HStack {
                    Text("API List Pricing")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text("\(BenchmarkUnit.usdPerMillionTokens.format(meta.listInputPricePerMillionUSD)) in · \(BenchmarkUnit.usdPerMillionTokens.format(meta.listOutputPricePerMillionUSD)) out / 1M")
                        .font(.caption.monospacedDigit().weight(.semibold))
                }
                if let est {
                    Text("\(workload.name) API list estimate: $\(String(format: "%.2f", est.monthlyUSD))/mo (not subscription spend)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            if meta.matchedAtFamilyLevel {
                Text("Metadata matched at the \(model.identity.familyTitle) family level; benchmark scores remain variant-specific.")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(14)
        .phoneGlassCard(cornerRadius: 18)
    }

    private var benchmarksBySourceSection: some View {
        let grouped = Dictionary(grouping: Array(model.observationsByMetricID.values), by: \.sourceID)
        let sources = snapshot.orderedSources.filter { grouped[$0] != nil }

        return VStack(alignment: .leading, spacing: 12) {
            if sources.isEmpty {
                Text("No published benchmark scores recorded for this exact variant yet.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .phoneGlassCard(cornerRadius: 18)
            } else {
                ForEach(sources) { srcID in
                    let release = snapshot.sourceReleases[srcID]
                    let obsList = (grouped[srcID] ?? []).sorted { a, b in
                        let oa = snapshot.metrics[a.metricID]?.displayOrder ?? 100
                        let ob = snapshot.metrics[b.metricID]?.displayOrder ?? 100
                        return oa < ob
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text(release?.license.sourceName ?? srcID.rawValue)
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.secondary)
                            Spacer()
                            if let release {
                                Text("\(release.releaseVersion) · \(release.license.licenseID)")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }

                        ForEach(obsList, id: \.metricID) { obs in
                            let def = snapshot.metrics[obs.metricID]
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(def?.name ?? obs.metricID)
                                        .font(.caption.weight(.medium))
                                    if let unc = obs.uncertainty?.compactSummary(unit: obs.unit) {
                                        Text(unc)
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                Spacer(minLength: 6)
                                VStack(alignment: .trailing, spacing: 1) {
                                    Text(obs.unit.format(obs.value))
                                        .font(.subheadline.monospacedDigit().weight(.bold))
                                        .foregroundStyle(obs.value == nil ? .secondary : .primary)
                                    if let rank = obs.rank {
                                        Text("Rank #\(rank)")
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }

                        if let release {
                            Text(release.methodologySummary)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                            Link("Source & methodology", destination: release.methodologyURL ?? release.license.sourceURL)
                                .font(.caption2.weight(.semibold))
                        }
                    }
                    .padding(14)
                    .phoneGlassCard(cornerRadius: 18)
                }
            }
        }
    }

    private var provenanceDetailsSection: some View {
        DisclosureGroup("Exact variant identity & raw source aliases") {
            VStack(alignment: .leading, spacing: 6) {
                LabeledContent("Canonical ID", value: model.id)
                    .font(.caption2)
                if !model.identity.provenanceQualifiers.isEmpty {
                    LabeledContent("Upstream qualifiers", value: model.identity.provenanceQualifiers.joined(separator: ", "))
                        .font(.caption2)
                }
                ForEach(model.identity.rawSourceAliases.keys.sorted(by: { $0.rawValue < $1.rawValue }), id: \.self) { src in
                    if let aliases = model.identity.rawSourceAliases[src] {
                        LabeledContent(src.rawValue, value: aliases.joined(separator: ", "))
                            .font(.caption2)
                    }
                }
            }
            .padding(.top, 6)
        }
        .font(.caption.weight(.semibold))
        .padding(14)
        .phoneGlassCard(cornerRadius: 16)
    }

    private func pill(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.system(size: 10, weight: .bold))
            .foregroundStyle(color)
            .padding(.horizontal, 7)
            .padding(.vertical, 2.5)
            .background(Capsule().fill(color.opacity(0.14)))
    }
}

// MARK: - Saved Preferred Rosters & Comparisons Sheet

struct SavedRostersAndComparisonsSheet: View {
    @ObservedObject var modelStore: ModelIntelligenceStore
    @Environment(\.dismiss) private var dismiss

    private var savedComparisons: [SavedMultiSourceComparison] {
        modelStore.preferences.savedMultiSourceComparisons ?? []
    }

    private var savedRosters: [SavedPreferredRoster] {
        modelStore.preferences.savedPreferredRosters ?? []
    }

    var body: some View {
        NavigationStack {
            List {
                Section("Saved comparisons") {
                    if savedComparisons.isEmpty {
                        Text("Save a model comparison from Actions to switch back to it in one tap.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(savedComparisons) { saved in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(saved.name).font(.subheadline.weight(.semibold))
                                    let metricName = modelStore.multiSourceSnapshot.metrics[saved.primaryMetricID]?.shortName ?? saved.primaryMetricID
                                    Text("\(saved.modelIDs.count) variants · \(metricName)")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Button("Apply") {
                                    modelStore.applySavedMultiSourceComparison(saved)
                                    dismiss()
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                        }
                        .onDelete { offsets in
                            var list = savedComparisons
                            list.remove(atOffsets: offsets)
                            modelStore.preferences.savedMultiSourceComparisons = list
                        }
                    }
                }

                Section("Preferred rosters") {
                    if savedRosters.isEmpty {
                        Text("Save a preferred roster from Actions to keep your favorite model combinations handy.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(savedRosters) { saved in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(saved.name).font(.subheadline.weight(.semibold))
                                    Text("\(saved.modelIDs.count) variants")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Button("Apply") {
                                    modelStore.applySavedPreferredRoster(saved)
                                    dismiss()
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                        }
                        .onDelete { offsets in
                            var list = savedRosters
                            list.remove(atOffsets: offsets)
                            modelStore.preferences.savedPreferredRosters = list
                        }
                    }
                }
            }
            .navigationTitle("Saved")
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

// MARK: - Grouped Model Settings Sheet (Off Main Workspace)

struct ModelSettingsSheet: View {
    @ObservedObject var modelStore: ModelIntelligenceStore
    @EnvironmentObject private var roomies: CompanionStore
    @Environment(\.dismiss) private var dismiss
    @State private var showWorkloads = false

    private var snapshot: MultiSourceBenchmarkSnapshot { modelStore.multiSourceSnapshot }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ForEach(BenchmarkSourceID.defaultPublicSources) { srcID in
                        sourceRow(srcID)
                    }
                    Button {
                        Task { await modelStore.refreshMultiSource() }
                    } label: {
                        HStack {
                            Label("Refresh enabled sources", systemImage: "arrow.clockwise")
                            Spacer()
                            if !modelStore.refreshingSources.isEmpty {
                                ProgressView()
                            }
                        }
                    }
                    .disabled(!modelStore.refreshingSources.isEmpty)
                    .accessibilityIdentifier("model-settings-refresh-all")
                } header: {
                    Text("Independent Data Sources")
                } footer: {
                    Text("Retrieves published results and public model metadata only — no paid inference or API keys required. Each adapter refreshes independently and retains local snapshots offline.")
                }

                Section("Providers & Workloads") {
                    NavigationLink("Benchmark providers") {
                        BenchmarkProviderSettings(modelStore: modelStore)
                    }
                    Button {
                        showWorkloads = true
                    } label: {
                        LabeledContent("Representative workload", value: modelStore.preferences.activeWorkload.name)
                    }
                }

                Section("Release History") {
                    let historySources = snapshot.orderedSources
                    if historySources.isEmpty {
                        Text("No release history recorded yet.")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(historySources) { srcID in
                            let releases = modelStore.multiSourceHistory.releaseHistory[srcID]
                                ?? snapshot.sourceReleases[srcID].map { [$0] } ?? []
                            if let latest = releases.last {
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack {
                                        Text(latest.license.sourceName).font(.subheadline.weight(.semibold))
                                        Spacer()
                                        Text(latest.releaseVersion).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                                    }
                                    Text("\(releases.count) recorded release\(releases.count == 1 ? "" : "s") · \(latest.modelCount) models")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }

                Section {
                    LabeledContent("Artificial Analysis") {
                        Text("Disabled (written permission pending)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    Text("Restricted Connectors")
                } footer: {
                    Text("Artificial Analysis scores and derived indexes are excluded from customer-facing Roomies until written reuse permission is obtained.")
                }

                Section("Licenses & Attribution") {
                    NavigationLink("Open-source & open-data notices") {
                        AcknowledgementsView()
                    }
                }
            }
            .navigationTitle("Model Settings")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .sheet(isPresented: $showWorkloads) {
                WorkloadEditorSheet(modelStore: modelStore)
            }
        }
    }

    private func sourceRow(_ srcID: BenchmarkSourceID) -> some View {
        let release = snapshot.sourceReleases[srcID]
        let freshness = snapshot.freshness(for: srcID)
        let isRefreshing = modelStore.refreshingSources.contains(srcID)
        let errorMsg = modelStore.sourceIssues[srcID]
        let title: String = {
            switch srcID {
            case .liveBench: return "LiveBench 2.0"
            case .arena: return "Arena Leaderboard"
            case .epochAI: return "Epoch AI (Internal)"
            case .openRouter: return "OpenRouter Metadata"
            default: return srcID.rawValue
            }
        }()
        let licenseTag: String = {
            switch srcID {
            case .liveBench, .arena, .epochAI: return "CC BY 4.0"
            case .openRouter: return "API Metadata"
            default: return release?.license.licenseID ?? ""
            }
        }()

        return VStack(alignment: .leading, spacing: 6) {
            Toggle(isOn: Binding(
                get: { modelStore.isSourceEnabled(srcID) },
                set: { modelStore.setSourceEnabled(srcID, enabled: $0) }
            )) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(title).font(.subheadline.weight(.semibold))
                        Text(licenseTag)
                            .font(.system(size: 9.5, weight: .bold))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Capsule().fill(Color.secondary.opacity(0.14)))
                    }
                    HStack(spacing: 6) {
                        if let release {
                            Text("v\(release.releaseVersion)")
                            Text("· \(freshness.label)")
                                .foregroundStyle(freshness == .stale ? Color.orange : Color.secondary)
                        } else {
                            Text("Not loaded yet")
                        }
                    }
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                }
            }
            if let errorMsg {
                Text(errorMsg)
                    .font(.caption2)
                    .foregroundStyle(.orange)
            }
            if modelStore.isSourceEnabled(srcID) {
                HStack {
                    Button(isRefreshing ? "Refreshing…" : "Refresh \(title)") {
                        Task { await modelStore.refreshMultiSource(sources: [srcID]) }
                    }
                    .font(.caption.weight(.semibold))
                    .disabled(isRefreshing)
                    Spacer()
                }
            }
        }
        .padding(.vertical, 2)
    }
}
