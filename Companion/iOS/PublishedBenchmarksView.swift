#if DEBUG || ROOMIES_INTERNAL_TEST
import LimitBarKit
import SwiftUI

struct PublishedBenchmarksView: View {
    @ObservedObject var modelStore: ModelIntelligenceStore
    @EnvironmentObject private var roomies: CompanionStore
    @Environment(\.dynamicTypeSize) private var typeSize

    let catalog: AACatalog
    var onInspect: (AAModel) -> Void
    var onOpenCharts: ([AAModel]) -> Void
    var onOpenRoster: () -> Void

    @State private var route: Route?
    @State private var editTarget: String?
    @State private var guest: AAModel?
    @State private var minimumScore: Double?
    @State private var showEvidence = false
    @State private var showTarget = false

    private enum Route: Identifiable {
        case providers, add, edit(AAModel)
        var id: String {
            switch self {
            case .providers: "providers"
            case .add: "add"
            case .edit(let model): "edit-\(model.id)"
            }
        }

        var editingModel: AAModel? {
            if case .edit(let model) = self { return model }
            return nil
        }
    }

    private var preferences: ModelIntelligencePreferences { modelStore.preferences }
    private var lens: PublishedBenchmarkLens { preferences.publishedLens }
    private var providers: Set<String> { preferences.publishedProviderIDs ?? [] }

    private var rows: [AAModel] {
        let catalogByID = Dictionary(catalog.models.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var seen = Set<String>()
        var models = comparisonIDs.compactMap { id -> AAModel? in
            guard seen.insert(id).inserted, let model = catalogByID[id],
                  providers.contains(RosterHierarchyBuilder.creatorKey(for: model)) else { return nil }
            return model
        }
        if let guest, let fresh = catalogByID[guest.id], seen.insert(guest.id).inserted { models.append(fresh) }
        return models
    }

    private var comparisonIDs: [String] {
        preferences.publishedComparisonIDs ?? PublishedBenchmarks.defaultComparison(
            from: PublishedBenchmarks.currentModels(in: catalog), providers: providers, preferences: preferences
        )
    }

    var body: some View {
        Group {
            if preferences.publishedProviderIDs == nil {
                setup
            } else {
                comparison
            }
        }
        .sheet(item: $route, onDismiss: { editTarget = nil }) { route in
            switch route {
            case .providers:
                NavigationStack {
                    BenchmarkProviderSettings(modelStore: modelStore, onConfirm: { self.route = nil })
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) {
                                Button("Close", systemImage: "xmark") { self.route = nil }.labelStyle(.iconOnly)
                            }
                        }
                }
            case .add, .edit:
                let currentCatalog = AACatalog(models: PublishedBenchmarks.currentModels(in: catalog),
                                               fetchedAt: catalog.fetchedAt, indexVersion: catalog.indexVersion)
                PublishedModelPicker(
                    providers: RosterHierarchyBuilder.buildTree(
                        catalog: currentCatalog, activeReadings: roomies.trackedReadings, preferences: preferences
                    ),
                    roster: providers,
                    editing: route.editingModel,
                    onSelect: select
                )
            }
        }
        .onChange(of: lens) { _, _ in minimumScore = nil }
    }

    private var setup: some View {
        VStack(alignment: .leading, spacing: 14) {
            Image(systemName: "point.3.connected.trianglepath.dotted")
                .font(.title2).foregroundStyle(Color.accentColor)
                .accessibilityHidden(true)
            Text("Which providers do you use?")
                .font(.title2.weight(.bold))
            Text("Choose who you want to benchmark. You can compare an occasional model without adding its provider to your list.")
                .font(.subheadline).foregroundStyle(.secondary)
            Button("Choose providers", systemImage: "slider.horizontal.3") { route = .providers }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("benchmark-choose-providers")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(20)
        .phoneGlassCard(cornerRadius: 24)
    }

    private var comparison: some View {
        let models = rows
        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Compare models").font(.headline)
                Spacer()
                Button("Add model", systemImage: "plus") { route = .add }
                    .font(.subheadline.weight(.semibold))
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("benchmark-add-model")
            }
            if models.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text(providers.isEmpty ? "Choose your providers" : "Add a model to compare")
                        .font(.headline)
                    Text(providers.isEmpty ? "Choose your regular providers or add a model for this session."
                         : "Pick a recently measured model and its published reasoning effort.")
                        .font(.subheadline).foregroundStyle(.secondary)
                    if providers.isEmpty { Button("Benchmark providers") { route = .providers } }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
                .phoneGlassCard(cornerRadius: 18)
            } else {
                lensPicker
                comparisonCard(models)
                if PublishedBenchmarks.tradeoff(models, lens: lens) != nil {
                    tradeoffCard(models)
                }
                if models.count == 1 {
                    Text("Add another model to see the trade-off.").font(.footnote).foregroundStyle(.secondary)
                }
                evidence(models)
            }
            Button("Roster & quota", systemImage: "person.2") { onOpenRoster() }
                .font(.subheadline.weight(.semibold))
                .padding(.vertical, 8)
                .accessibilityIdentifier("benchmark-open-roster")
        }
    }

    private var lensPicker: some View {
        Group {
            if typeSize.isAccessibilitySize {
                rolePicker.pickerStyle(.menu)
            } else {
                rolePicker.pickerStyle(.segmented)
            }
        }
        .accessibilityIdentifier("benchmark-task-role")
    }

    private var rolePicker: some View {
        Picker("Task role", selection: $modelStore.preferences.publishedLens) {
            ForEach(PublishedBenchmarkLens.allCases) { option in
                Text(option.title).tag(option)
            }
        }
    }

    private func comparisonCard(_ models: [AAModel]) -> some View {
        let ceiling = max(100, models.compactMap { PublishedBenchmarks.score($0, for: lens) }.max() ?? 100)
        return VStack(alignment: .leading, spacing: 11) {
            ViewThatFits(in: .horizontal) {
                HStack {
                    Text(lens.scoreTitle)
                    Spacer(minLength: 12)
                    Text("AA benchmark cost").foregroundStyle(.secondary)
                }
                VStack(alignment: .leading) {
                    Text(lens.scoreTitle)
                    Text("AA benchmark cost").foregroundStyle(.secondary)
                }
            }.font(.subheadline.weight(.semibold))

            ForEach(models) { model in
                let score = PublishedBenchmarks.score(model, for: lens)
                let color = ModelBrandStyle.color(for: model)
                let belowMinimum = if let minimumScore, let score { score < minimumScore } else { false }
                VStack(alignment: .leading, spacing: 7) {
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            modelIdentity(model, color: color)
                            Spacer(minLength: 4)
                            modelCost(model)
                        }
                        VStack(alignment: .leading, spacing: 6) {
                            modelIdentity(model, color: color)
                            modelCost(model)
                        }
                    }
                    HStack(spacing: 8) {
                        Text(score.map { "\(ModelBrandStyle.formatValue($0)) pts" } ?? "Unavailable")
                            .font(.caption.weight(.semibold).monospacedDigit())
                            .frame(minWidth: 60, alignment: .leading)
                            .accessibilityLabel(score.map { "\(lens.scoreTitle), \(ModelBrandStyle.formatValue($0)) points" }
                                                ?? "\(lens.scoreTitle) unavailable")
                        if let score {
                            GeometryReader { proxy in
                                Capsule()
                                    .fill(.quaternary)
                                    .overlay(alignment: .leading) {
                                        Capsule()
                                            .fill(color)
                                            .frame(width: proxy.size.width * max(0, min(1, score / ceiling)))
                                    }
                            }
                            .frame(height: 6)
                            .accessibilityHidden(true)
                        }
                        if belowMinimum {
                            Text("Below target").font(.caption2.weight(.medium)).foregroundStyle(.secondary)
                        }
                    }
                }
                if model.id != models.last?.id { Divider() }
            }
        }
        .padding(16)
        .phoneGlassCard(cornerRadius: 22)
    }

    private func modelIdentity(_ model: AAModel, color: Color) -> some View {
        HStack(alignment: .center, spacing: 8) {
            Button {
                if guest?.id == model.id {
                    onInspect(model)
                } else {
                    editTarget = model.id
                    route = .edit(model)
                }
            } label: {
                HStack(spacing: 8) {
                    Circle().fill(color).frame(width: 8, height: 8).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(model.reasoningVariant.familyTitle).font(.subheadline.weight(.semibold))
                            .fixedSize(horizontal: false, vertical: true)
                        let context = guest?.id == model.id ? "This session" : model.model_creator.name
                        HStack(spacing: 4) {
                            if let effort = model.reasoningVariant.variantLabel {
                                Text(effort)
                            }
                            Text(context).foregroundStyle(.secondary)
                            if guest?.id != model.id {
                                Image(systemName: "chevron.down").font(.caption2.weight(.semibold))
                                    .accessibilityHidden(true)
                            }
                        }
                        .font(.caption).foregroundStyle(Color.accentColor)
                    }
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(guest?.id == model.id ? "Shows benchmark details" : "Changes model or reasoning effort")
            .accessibilityIdentifier("benchmark-edit-\(model.id)")

            Menu {
                Button("Model details", systemImage: "info.circle") { onInspect(model) }
                Button("Remove from comparison", systemImage: "minus.circle", role: .destructive) { remove(model) }
            } label: {
                Image(systemName: "ellipsis").font(.caption.weight(.bold))
                    .frame(width: 40, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Options for \(model.name)")
        }
    }

    private func modelCost(_ model: AAModel) -> some View {
        Text(model.publishedCostPerTask.map(costLabel) ?? "Unavailable")
            .font(.subheadline.weight(.semibold).monospacedDigit())
            .foregroundStyle(model.publishedCostPerTask == nil ? .secondary : .primary)
            .accessibilityLabel(model.publishedCostPerTask.map { "\(costLabel($0)) per AA task" }
                ?? "Cost per AA task unavailable")
    }

    private func tradeoffCard(_ models: [AAModel]) -> some View {
        let scoreCeiling = ceil(models.compactMap { model in
            model.publishedCostPerTask == nil ? nil : PublishedBenchmarks.score(model, for: lens)
        }.max() ?? 0)
        return VStack(alignment: .leading, spacing: 7) {
            Label("The trade-off", systemImage: "scale.3d")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
            if let tradeoff = PublishedBenchmarks.tradeoff(models, lens: lens, minimumScore: minimumScore) {
                if tradeoff.value.id == tradeoff.strongest.id {
                    Text("\(tradeoff.value.name) has the highest score and lowest cost\(minimumScore == nil ? " among models with both values." : " among models meeting your target.")")
                } else {
                    Text("\(tradeoff.value.name) saves \(costLabel(tradeoff.savedUSDPerTask)) per benchmark task for \(ModelBrandStyle.formatValue(tradeoff.scoreGap)) fewer points versus \(tradeoff.strongest.name).")
                }
            } else {
                Text("No model with a published cost meets this score.")
            }
            if scoreCeiling > 0 {
                DisclosureGroup(isExpanded: $showTarget) {
                    Toggle("Apply score target", isOn: Binding(
                        get: { minimumScore != nil },
                        set: { minimumScore = $0 ? max(0, scoreCeiling - 5) : nil }
                    ))
                    .toggleStyle(.switch)
                    .accessibilityIdentifier("benchmark-score-target-enabled")
                    if let minimumScore {
                        Text("Minimum score: \(ModelBrandStyle.formatValue(minimumScore))")
                            .fontWeight(.semibold)
                        Slider(value: Binding(get: { min(minimumScore, scoreCeiling) }, set: { self.minimumScore = $0 }),
                               in: 0...scoreCeiling, step: 1)
                            .accessibilityLabel("Minimum \(lens.scoreTitle) score")
                            .accessibilityValue(ModelBrandStyle.formatValue(minimumScore))
                            .accessibilityIdentifier("benchmark-score-floor")
                    }
                } label: {
                    Text(minimumScore.map { "Score target · \(ModelBrandStyle.formatValue($0))" } ?? "Score target")
                        .fontWeight(.semibold)
                }
            }
        }
        .font(.footnote)
        .foregroundStyle(.primary)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(13)
        .background(Color.accentColor.opacity(0.09), in: RoundedRectangle(cornerRadius: 15))
    }

    private func evidence(_ models: [AAModel]) -> some View {
        DisclosureGroup(isExpanded: $showEvidence) {
            VStack(alignment: .leading, spacing: 13) {
                Text(roleExplanation)
                    .font(.footnote).foregroundStyle(.secondary)
                Button("Interactive charts", systemImage: "chart.xyaxis.line") { onOpenCharts(models) }
                    .accessibilityIdentifier("benchmark-open-charts")
                Text("AA benchmark cost is the reported USD per Intelligence Index evaluation task. The underlying task mix and measured API token usage determine the cost.")
                    .font(.caption).foregroundStyle(.secondary)
                ForEach(evidenceMetrics(models)) { metric in
                    VStack(alignment: .leading, spacing: 5) {
                        Text("\(metric.title) · \(metric.unit)").font(.footnote.weight(.semibold))
                        ForEach(models) { model in
                            HStack(alignment: .firstTextBaseline) {
                                Text(model.name)
                                Spacer(minLength: 8)
                                Text(model.value(for: metric.id).map { ModelBrandStyle.formatValue($0, descriptor: metric) } ?? "Unavailable")
                                    .monospacedDigit()
                            }
                            .font(.caption)
                        }
                    }
                    Divider()
                }
                Link("Artificial Analysis methodology", destination: URL(string: "https://artificialanalysis.ai/methodology/intelligence-benchmarking")!)
                if lens == .orchestrator {
                    Link("Decision Index · tool-use judgment", destination: URL(string: "https://artificialanalysis.ai/methodology/decision-index")!)
                } else if lens == .executor {
                    Link("Coding Agent Index · harness leaderboard", destination: URL(string: "https://artificialanalysis.ai/agents/coding-agents")!)
                }
                if !modelStore.isDemoCatalog {
                    Text("AA Intelligence Index v\(catalog.indexVersion.formatted()) · Fetched \(catalog.fetchedAt.formatted(date: .abbreviated, time: .shortened))")
                        .font(.caption.weight(.semibold))
                }
                Text("The quick picker includes dated releases with recent API throughput measurements. App and account availability can differ.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .padding(.top, 9)
        } label: {
            Label("Benchmarks & evidence", systemImage: "list.bullet.rectangle")
                .font(.subheadline.weight(.semibold))
        }
        .padding(14)
        .phoneGlassCard(cornerRadius: 16)
    }

    private func evidenceMetrics(_ models: [AAModel]) -> [BenchmarkDescriptor] {
        let priority = preferences.visiblePrioritizedBenchmarks
        let roleSignals: [String] = switch lens {
        case .overall: [IntelligenceMetric.firstAnswer.rawValue]
        case .orchestrator: ["eval:artificial_analysis_strategy_and_ops_index", IntelligenceMetric.firstAnswer.rawValue]
        case .executor: ["eval:artificial_analysis_engineering_index", IntelligenceMetric.speed.rawValue]
        }
        let extra = roleSignals.filter { id in
            !preferences.hiddenBenchmarks.contains(id) && !priority.contains { $0.id == id }
        }.map(BenchmarkDescriptor.resolve)
        return (priority + extra).filter { metric in
            metric.id != lens.scoreMetric.rawValue && models.contains { $0.value(for: metric.id) != nil }
        }
    }

    private var roleExplanation: String {
        switch lens {
        case .overall: "Use the Intelligence Index for a broad shortlist, then look at benchmarks that match your task."
        case .orchestrator: "The Agentic Index is a signal for multi-step tool use. Check tool selection, handoffs and recovery in your own workflow."
        case .executor: "Use the Model Coding Index for coding capability. The Coding Agent Index measures the full model, effort and harness together."
        }
    }

    private func select(_ model: AAModel, once: Bool) {
        if once {
            guest = model
        } else {
            var ids = comparisonIDs
            if !ids.contains(model.id) {
                if let editTarget, let index = ids.firstIndex(of: editTarget) {
                    ids[index] = model.id
                } else {
                    ids.append(model.id)
                }
                modelStore.preferences.publishedComparisonIDs = ids
                editTarget = model.id
            }
            if guest?.id == model.id { guest = nil }
        }
    }

    private func remove(_ model: AAModel) {
        if guest?.id == model.id { guest = nil }
        modelStore.preferences.publishedComparisonIDs = comparisonIDs.filter { $0 != model.id }
    }

    private func costLabel(_ cost: Double) -> String {
        let style = FloatingPointFormatStyle<Double>.Currency(code: "USD")
        if cost > 0 && cost < 0.00001 { return "<" + 0.00001.formatted(style.precision(.fractionLength(5))) }
        return cost.formatted(style.precision(.fractionLength(cost > 0 && cost < 0.01 ? 2...5 : 2...2)))
    }
}
#endif
