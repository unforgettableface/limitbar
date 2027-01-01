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
    @State private var presentation: Presentation = .bars
    @State private var expandedRanks = false

    private enum Presentation: String, CaseIterable, Identifiable {
        case bars = "Bars", radar = "Radar", columns = "Side-by-side"
        var id: String { rawValue }
    }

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

    private var rankedRows: [AAModel] {
        var ranked = PublishedBenchmarks.rankedModels(in: catalog, providers: providers,
            selectedIDs: comparisonIDs, preferences: preferences, lens: lens)
        if let guest, let fresh = catalog.model(id: guest.id), !ranked.contains(where: { $0.id == fresh.id }) {
            ranked.append(fresh)
            ranked.sort { a, b in
                let lhs = PublishedBenchmarks.score(a, for: lens)
                let rhs = PublishedBenchmarks.score(b, for: lens)
                if let lhs, let rhs, lhs != rhs { return lhs > rhs }
                if (lhs != nil) != (rhs != nil) { return lhs != nil }
                return a.id < b.id
            }
        }
        return ranked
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
                    selectedIDs: Set(rows.map(\.id)),
                    guestID: guest?.id,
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
        let ranked = rankedRows
        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Compare models").font(.headline)
                Spacer()
                Button("Add model", systemImage: "plus") { route = .add }
                    .font(.subheadline.weight(.semibold))
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("benchmark-add-model")
            }
            if ranked.isEmpty && models.isEmpty {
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
                Picker("Comparison view", selection: $presentation) {
                    ForEach(Presentation.allCases) { mode in Text(mode.rawValue).tag(mode) }
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("benchmark-presentation")

                HStack {
                    Label("\(models.count) selected", systemImage: "checkmark.circle")
                        .font(.subheadline.weight(.semibold))
                        .accessibilityIdentifier("benchmark-selection-count")
                    Spacer(minLength: 6)
                    lensPicker
                    if !models.isEmpty {
                        Button("Clear") { modelStore.preferences.publishedComparisonIDs = []; guest = nil }
                            .font(.footnote)
                            .accessibilityIdentifier("benchmark-clear-selection")
                    }
                }
                if presentation == .bars {
                    rankedCard(ranked, selected: Set(models.map(\.id)))
                } else if models.isEmpty {
                    ContentUnavailableView("Select models", systemImage: "checkmark.circle", description: Text("Choose models from the ranked bars to compare them."))
                    Button("Choose models") { presentation = .bars }
                        .buttonStyle(.borderedProminent)
                } else if presentation == .columns {
                    comparisonCard(models)
                } else {
                    PublishedRadarCard(models: models)
                }
                if PublishedBenchmarks.tradeoff(models, lens: lens) != nil {
                    tradeoffCard(models)
                }
                if models.count == 1 {
                    Text("Add another model to see the trade-off.").font(.footnote).foregroundStyle(.secondary)
                }
                if !models.isEmpty { evidence(models) }
            }
            Button("Roster & quota", systemImage: "person.2") { onOpenRoster() }
                .font(.subheadline.weight(.semibold))
                .padding(.vertical, 8)
                .accessibilityIdentifier("benchmark-open-roster")
        }
    }

    private func rankedCard(_ ranked: [AAModel], selected: Set<String>) -> some View {
        let ceiling = max(100, ranked.compactMap { PublishedBenchmarks.score($0, for: lens) }.max() ?? 100)
        let topIDs = Set(ranked.prefix(12).map(\.id))
        let shown = expandedRanks ? ranked : ranked.filter { topIDs.contains($0.id) || selected.contains($0.id) }
        return VStack(alignment: .leading, spacing: 8) {
            Text(lens.scoreTitle).font(.headline)
            Text("Select models to compare; tap a name for reasoning.")
                .font(.caption).foregroundStyle(.secondary)
            ForEach(shown) { model in
                rankedRow(model, selected: selected.contains(model.id), ceiling: ceiling)
                if model.id != shown.last?.id { Divider() }
            }
            if ranked.count > shown.count || expandedRanks && ranked.count > 12 {
                Button(expandedRanks ? "Show fewer models" : "Show all \(ranked.count) models") { expandedRanks.toggle() }
                    .font(.subheadline.weight(.semibold))
            }
            Text("Published AA scores · points. — means unavailable.")
                .font(.caption2).foregroundStyle(.secondary)
        }
        .padding(14)
        .phoneGlassCard(cornerRadius: 22)
    }

    private func rankedRow(_ model: AAModel, selected: Bool, ceiling: Double) -> some View {
        let score = PublishedBenchmarks.score(model, for: lens)
        let color = ModelBrandStyle.color(for: model)
        return HStack(alignment: .center, spacing: 8) {
            Button {
                if selected { remove(model) }
                else { modelStore.preferences.publishedComparisonIDs = comparisonIDs + [model.id] }
            } label: {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(selected ? Color.accentColor : Color.secondary)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(selected ? "Remove" : "Select") \(model.reasoningVariant.familyTitle) \(effortTitle(model))")
            .accessibilityAddTraits(selected ? [.isSelected] : [])
            .accessibilityIdentifier("benchmark-select-\(model.id)")
            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .center, spacing: 6) {
                    Button {
                        if guest?.id == model.id { onInspect(model) }
                        else { editTarget = model.id; route = .edit(model) }
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(model.reasoningVariant.familyTitle)
                                .font(.subheadline.weight(.semibold))
                                .fixedSize(horizontal: false, vertical: true)
                            Text(guest?.id == model.id ? "This session" : model.model_creator.name)
                                .font(.caption2).foregroundStyle(.secondary)
                        }
                        .frame(minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("benchmark-edit-\(model.id)")
                    Spacer(minLength: 2)
                    if selected { effortMenu(model) }
                    else { Text(effortTitle(model)).font(.caption).foregroundStyle(.secondary) }
                }
                HStack(spacing: 8) {
                    GeometryReader { proxy in
                        Capsule().fill(.quaternary)
                            .overlay(alignment: .leading) {
                                if let score, score >= 0 {
                                    Capsule().fill(color).frame(width: proxy.size.width * CGFloat(min(1, score / ceiling)))
                                }
                            }
                    }
                    .frame(height: 9)
                    .accessibilityHidden(true)
                    Text(ModelBrandStyle.formatValue(score))
                        .font(.subheadline.monospacedDigit().weight(.bold))
                        .frame(minWidth: 36, alignment: .trailing)
                        .accessibilityLabel(score.map { "\(lens.scoreTitle) \(ModelBrandStyle.formatValue($0)) points" } ?? "Score unavailable")
                }
                HStack(spacing: 6) {
                    Text(model.publishedCostPerTask.map { "\(costLabel($0)) / task" } ?? "Cost unavailable")
                        .font(.caption2).foregroundStyle(.secondary)
                    if let minimumScore, let score, score < minimumScore, selected {
                        Text("Below target").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .accessibilityElement(children: .contain)
    }

    private var lensPicker: some View {
        Menu {
            ForEach(PublishedBenchmarkLens.allCases) { option in
                Button {
                    modelStore.preferences.publishedLens = option
                } label: {
                    if lens == option { Label(option.title, systemImage: "checkmark") }
                    else { Text(option.title) }
                }
            }
        } label: {
            Label(lens.title, systemImage: "chevron.down")
                .font(.footnote.weight(.semibold))
        }
        .accessibilityLabel("Score basis: \(lens.title)")
        .accessibilityIdentifier("benchmark-task-role")
    }

    // MARK: - Apple-style side-by-side columns

    private let columnWidth: CGFloat = 176
    private let labelWidth: CGFloat = 104
    private let headerHeight: CGFloat = 108
    private let scoreRowHeight: CGFloat = 44
    private let metricRowHeight: CGFloat = 30

    private func comparisonCard(_ models: [AAModel]) -> some View {
        let metrics = evidenceMetrics(models)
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

            HStack(alignment: .top, spacing: 0) {
                // Labels stay fixed while only the model columns scroll.
                VStack(alignment: .leading, spacing: 0) {
                    Color.clear.frame(height: headerHeight)
                    rowLabel(lens.scoreTitle, height: scoreRowHeight)
                    rowLabel("Cost per task", height: metricRowHeight)
                    ForEach(metrics) { metric in
                        rowLabel(metric.title, height: metricRowHeight)
                    }
                }
                .frame(width: labelWidth, alignment: .leading)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 0) {
                        ForEach(models) { model in
                            VStack(alignment: .leading, spacing: 0) {
                                columnHeader(model)
                                    .frame(height: headerHeight, alignment: .topLeading)
                                scoreCell(model, ceiling: ceiling)
                                    .frame(height: scoreRowHeight, alignment: .leading)
                                costCell(model)
                                    .frame(height: metricRowHeight, alignment: .leading)
                                ForEach(metrics) { metric in
                                    metricCell(model, metric: metric, in: models)
                                        .frame(height: metricRowHeight, alignment: .leading)
                                }
                            }
                            .frame(width: columnWidth, alignment: .leading)
                            .overlay(alignment: .leading) {
                                Rectangle().fill(Color.primary.opacity(0.08)).frame(width: 0.5)
                            }
                        }
                    }
                }
            }
            .accessibilityElement(children: .contain)

            Text("— means unavailable, never zero. Tap a model to change it or its reasoning effort.")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .padding(16)
        .phoneGlassCard(cornerRadius: 22)
    }

    private func rowLabel(_ title: String, height: CGFloat) -> some View {
        Text(title)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.secondary)
            .lineLimit(2)
            .minimumScaleFactor(0.8)
            .frame(height: height, alignment: .leading)
    }

    private func columnHeader(_ model: AAModel) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            modelIdentity(model, color: ModelBrandStyle.color(for: model))
            effortMenu(model)
        }
    }

    /// Quick reasoning-effort switch straight from the comparison column.
    @ViewBuilder
    private func effortMenu(_ model: AAModel) -> some View {
        let variants = catalog.models
            .filter { $0.reasoningVariant.familyKey == model.reasoningVariant.familyKey }
            .sorted { ($0.reasoningVariant.effortRank ?? -1) < ($1.reasoningVariant.effortRank ?? -1) }
        if variants.count > 1 {
            Menu {
                ForEach(variants) { variant in
                    Button {
                        swapVariant(variant, replacing: model)
                    } label: {
                        if variant.id == model.id {
                            Label(effortTitle(variant), systemImage: "checkmark")
                        } else {
                            Text(effortTitle(variant))
                        }
                    }
                    .disabled(!PublishedComparisonSelection.canReplace(
                        model.id, with: variant.id, in: comparisonIDs, guestID: guest?.id
                    ))
                }
            } label: {
                HStack(spacing: 4) {
                    Text(effortTitle(model))
                        .font(.caption.weight(.semibold))
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 8, weight: .bold))
                }
                .foregroundStyle(Color.accentColor)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Capsule().fill(Color.accentColor.opacity(0.12)))
            }
            .accessibilityLabel("Reasoning effort for \(model.name)")
            .accessibilityIdentifier("benchmark-effort-\(model.id)")
        } else if model.reasoningVariant.variantLabel != nil {
            Text(effortTitle(model)).font(.caption).foregroundStyle(.secondary)
        }
    }

    private func effortTitle(_ model: AAModel) -> String {
        let label = model.reasoningVariant.variantLabel ?? "Default"
        return label.lowercased() == "xhigh" ? "Extra high" : label
    }

    private func swapVariant(_ new: AAModel, replacing old: AAModel) {
        guard new.id != old.id, PublishedComparisonSelection.canReplace(
            old.id, with: new.id, in: comparisonIDs, guestID: guest?.id
        ) else { return }
        if guest?.id == old.id {
            // A one-off must never rewrite the saved comparison or hide another column.
            guest = new
            return
        }
        let ids = comparisonIDs
        let updated = PublishedComparisonSelection.replacing(old.id, with: new.id, in: ids)
        if updated != ids { modelStore.preferences.publishedComparisonIDs = updated }
    }

    private func scoreCell(_ model: AAModel, ceiling: Double) -> some View {
        let score = PublishedBenchmarks.score(model, for: lens)
        let color = ModelBrandStyle.color(for: model)
        let belowMinimum = if let minimumScore, let score { score < minimumScore } else { false }
        return HStack(spacing: 8) {
            Text(score.map { "\(ModelBrandStyle.formatValue($0))" } ?? "—")
                .font(.title3.monospacedDigit().weight(.bold))
                .foregroundStyle(score == nil ? Color.secondary : Color.primary)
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
                .frame(width: 44, height: 6)
                .accessibilityHidden(true)
            }
            if belowMinimum {
                Text("Below target")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func costCell(_ model: AAModel) -> some View {
        Text(model.publishedCostPerTask.map(costLabel) ?? "—")
            .font(.subheadline.monospacedDigit().weight(.semibold))
            .foregroundStyle(model.publishedCostPerTask == nil ? .secondary : .primary)
            .accessibilityLabel(model.publishedCostPerTask.map { "\(costLabel($0)) per AA task" }
                ?? "Cost per AA task unavailable")
    }

    private func metricCell(_ model: AAModel, metric: BenchmarkDescriptor, in models: [AAModel]) -> some View {
        let value = model.value(for: metric.id)
        let isBest = isColumnBest(value: value, metric: metric, in: models)
        return Text(ModelBrandStyle.formatValue(value, descriptor: metric))
            .font(.caption.monospacedDigit().weight(isBest ? .semibold : .regular))
            .foregroundStyle(value == nil ? Color.secondary : Color.primary)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
    }

    private func isColumnBest(value: Double?, metric: BenchmarkDescriptor, in models: [AAModel]) -> Bool {
        guard let value else { return false }
        let vals = models.compactMap { $0.value(for: metric.id) }
        guard vals.count > 1, let extreme = metric.lowerIsBetter ? vals.min() : vals.max() else { return false }
        return abs(value - extreme) < 0.0001
    }

    private func modelIdentity(_ model: AAModel, color: Color, showOptions: Bool = true) -> some View {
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
                            if !showOptions {
                                Text(effortTitle(model))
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

            if showOptions {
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
                    Button {
                        minimumScore = minimumScore == nil ? scoreCeiling : nil
                    } label: {
                        HStack {
                            Text("Apply score target")
                            Spacer()
                            Image(systemName: minimumScore == nil ? "circle" : "checkmark.circle.fill")
                        }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityValue(minimumScore == nil ? "Off" : "On")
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
                if route?.editingModel != nil { editTarget = model.id }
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
