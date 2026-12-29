#if DEBUG || ROOMIES_INTERNAL_TEST
import Charts
import LimitBarKit
import SwiftUI

// MARK: - Formatting & Brand Styling

enum ModelBrandStyle {
    static func color(for model: AAModel) -> Color {
        let key = "\(model.model_creator.id) \(model.model_creator.name)".lowercased()
        if key.contains("anthropic") { return .roomClaude }
        if key.contains("openai") { return .roomCodex }
        if key.contains("google") { return Color(red: 0.28, green: 0.54, blue: 0.98) }
        if key.contains("xai") || key.contains("x.ai") { return .roomGrokBot }
        if key.contains("deepseek") { return Color(red: 0.14, green: 0.65, blue: 0.72) }
        if key.contains("qwen") || key.contains("alibaba") { return .roomOpenRouter }
        if key.contains("meta") || key.contains("llama") { return .roomCopilot }
        if key.contains("mistral") { return .orange }
        let hash = UInt(bitPattern: model.model_creator.id.hashValue)
        let palette: [Color] = [.teal, .indigo, .pink, .mint, .cyan, .brown]
        return palette[Int(hash % UInt(palette.count))]
    }

    static func providerID(for model: AAModel) -> ProviderID? {
        let key = "\(model.model_creator.id) \(model.model_creator.name)".lowercased()
        if key.contains("anthropic") { return .claude }
        if key.contains("openai") { return .codex }
        if key.contains("google") { return .gemini }
        if key.contains("xai") || key.contains("x.ai") { return .grok }
        if key.contains("github") { return .copilot }
        if key.contains("cursor") { return .cursor }
        if key.contains("kiro") { return .kiro }
        if key.contains("amp") { return .amp }
        return nil
    }

    static func formatValue(_ value: Double?, descriptor: BenchmarkDescriptor? = nil) -> String {
        guard let value, value.isFinite else { return "—" }
        if let desc = descriptor, desc.category == .cost {
            return formatPrice(value)
        }
        if value == 0 { return "0" }
        if abs(value) >= 100 { return value.formatted(.number.precision(.fractionLength(0...1))) }
        return value.formatted(.number.precision(.fractionLength(0...1)))
    }

    static func formatPrice(_ value: Double?) -> String {
        guard let value, value.isFinite else { return "—" }
        if value == 0 { return "$0" }
        if value < 0.01 { return String(format: "$%.4f", value) }
        if value < 1 { return String(format: "$%.2f", value) }
        return String(format: "$%.2f", value)
    }

    static func formatMonthlyUSD(_ value: Double?) -> String {
        guard let value, value.isFinite else { return "—" }
        if value == 0 { return "$0/mo" }
        if value < 1 { return String(format: "$%.2f/mo", value) }
        if value < 100 { return String(format: "$%.1f/mo", value) }
        return String(format: "$%.0f/mo", value)
    }

    static func formatDelta(_ delta: Double?, descriptor: BenchmarkDescriptor) -> String {
        guard let delta, delta.isFinite else { return "—" }
        let sign = delta > 0 ? "+" : ""
        if descriptor.category == .cost {
            return "\(sign)$\(abs(delta).formatted(.number.precision(.fractionLength(0...2))))"
        }
        return "\(sign)\(delta.formatted(.number.precision(.fractionLength(0...1))))"
    }
}

// MARK: - Interactive Chart Deck Container

struct ModelIntelligenceChartDeck: View {
    let models: [AAModel]
    let baselineModel: AAModel?
    let workload: RepresentativeWorkload
    let primaryBenchmark: BenchmarkDescriptor
    let prioritizedBenchmarks: [BenchmarkDescriptor]
    @Binding var mode: ModelChartMode
    @Binding var viewports: [String: ChartViewport]
    @Binding var selectedModelID: String?
    var onInspect: (AAModel) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(ModelChartMode.allCases) { item in
                        let active = mode == item
                        Button {
                            mode = item
                        } label: {
                            Text(item.title)
                                .font(.subheadline.weight(active ? .semibold : .medium))
                                .padding(.horizontal, 10)
                                .frame(minHeight: 36)
                                .foregroundStyle(active ? Color.primary : Color.secondary)
                                .background(Capsule().fill(active ? Color.accentColor.opacity(0.17) : Color.clear))
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(active ? .isSelected : [])
                        .accessibilityIdentifier("chart-mode-\(item.rawValue)")
                    }
                }
            }

            switch mode {
            case .valueFrontier:
                ValueFrontierChartView(
                    models: models,
                    baselineModel: baselineModel,
                    workload: workload,
                    benchmark: primaryBenchmark,
                    viewport: viewport([mode.rawValue, primaryBenchmark.id, workload.id.uuidString]),
                    selectedModelID: $selectedModelID,
                    onInspect: onInspect
                )
            case .speedVsIntelligence:
                SpeedIntelligenceChartView(
                    models: models,
                    baselineModel: baselineModel,
                    benchmark: primaryBenchmark,
                    viewport: viewport([mode.rawValue, primaryBenchmark.id]),
                    selectedModelID: $selectedModelID,
                    onInspect: onInspect
                )
            case .reasoningReturns:
                ReasoningReturnsChartView(
                    models: models,
                    workload: workload,
                    benchmark: primaryBenchmark,
                    costViewport: viewport([mode.rawValue, primaryBenchmark.id, workload.id.uuidString, "cost"]),
                    effortViewport: viewport([mode.rawValue, primaryBenchmark.id, "effort"]),
                    selectedModelID: $selectedModelID,
                    onInspect: onInspect
                )
            case .benchmarkBars:
                BenchmarkBarsChartView(
                    models: models,
                    baselineModel: baselineModel,
                    benchmarks: Array(prioritizedBenchmarks.prefix(4)),
                    viewport: viewport([mode.rawValue] + Array(prioritizedBenchmarks.prefix(4)).map(\.id)),
                    selectedModelID: $selectedModelID,
                    onInspect: onInspect
                )
            }
        }
        .padding(14)
        .phoneGlassCard(cornerRadius: 20)
    }
    private func viewport(_ parts: [String]) -> Binding<ChartViewport> {
        let key = parts.joined(separator: "|")
        return Binding(get: { viewports[key] ?? .init() }, set: { range in
            viewports[key] = range == .init() ? nil : range
        })
    }

}

// MARK: - 1. Value Frontier (Quality vs Monthly Workload API Cost)

private struct ValueFrontierChartView: View {
    struct Datum: Identifiable {
        var id: String { model.id }
        let model: AAModel
        let costMonthly: Double
        let score: Double
        let isPareto: Bool
        let isBaseline: Bool
    }

    let models: [AAModel]
    let baselineModel: AAModel?
    let workload: RepresentativeWorkload
    let benchmark: BenchmarkDescriptor
    @Binding var viewport: ChartViewport
    @Binding var selectedModelID: String?
    var onInspect: (AAModel) -> Void

    private var computed: (points: [Datum], paretoLine: [Datum], omitted: Int) {
        let frontier = WorkloadCostEstimator.paretoFrontier(
            models: models,
            qualityMetricID: benchmark.id,
            costEstimator: { WorkloadCostEstimator.estimate(for: $0, workload: workload)?.monthlyUSD }
        )
        var pts: [Datum] = []
        var omitted = 0
        for m in models {
            guard let est = WorkloadCostEstimator.estimate(for: m, workload: workload),
                  let score = m.value(for: benchmark.id), score.isFinite, est.monthlyUSD.isFinite else {
                omitted += 1
                continue
            }
            pts.append(Datum(
                model: m,
                costMonthly: est.monthlyUSD,
                score: score,
                isPareto: frontier.contains(m.id),
                isBaseline: baselineModel?.id == m.id
            ))
        }
        let line = pts.filter(\.isPareto).sorted { $0.costMonthly < $1.costMonthly }
        return (pts, line, omitted)
    }

    private var selectedDatum: Datum? {
        guard let id = selectedModelID else { return nil }
        return computed.points.first { $0.id == id }
    }

    var body: some View {
        let data = computed
        let scores = data.points.map(\.score)
        let yMin = (scores.min() ?? 40) - 3
        let yMax = (scores.max() ?? 70) + 3
        let xMax = max(1, (data.points.map(\.costMonthly).max() ?? 10) * 1.12)

        VStack(alignment: .leading, spacing: 8) {
            if data.points.isEmpty {
                ContentUnavailableView("Pricing or score unavailable", systemImage: "chart.xyaxis.line",
                                       description: Text("Models missing AA token prices or \(benchmark.title) scores are never plotted at zero."))
                    .frame(height: 190)
            } else {
                ModelChartPlot(
                    plotID: "chart-value-frontier",
                    xDomain: 0...xMax,
                    yDomain: yMin...yMax,
                    xTitle: "\(workload.name) · est. API $/mo",
                    yTitle: benchmark.title,
                    onTap: { proxy, tap, size in
                        selectedModelID = ModelChartPoint.nearest(
                            data.points.map { ModelChartPoint(id: $0.id, x: $0.costMonthly, y: $0.score) },
                            to: tap, plot: proxy, size: size, selected: selectedModelID
                        )
                    },
                    saved: $viewport
                ) {
                    Chart {
                        ForEach(data.paretoLine) { pt in
                            LineMark(
                                x: .value("Monthly Cost", pt.costMonthly),
                                y: .value(benchmark.shortTitle, pt.score),
                                series: .value("Series", "Pareto Frontier")
                            )
                            .foregroundStyle(Color.accentColor.opacity(0.55))
                            .lineStyle(StrokeStyle(lineWidth: 2, dash: [5, 3]))
                        }
                        ForEach(data.points) { pt in
                            let active = selectedModelID == pt.id
                            PointMark(
                                x: .value("Monthly Cost", pt.costMonthly),
                                y: .value(benchmark.shortTitle, pt.score)
                            )
                            .foregroundStyle(ModelBrandStyle.color(for: pt.model))
                            .symbol(pt.isBaseline ? .diamond : .circle)
                            .symbolSize(active ? 160 : (pt.isBaseline ? 130 : (pt.isPareto ? 95 : 64)))
                            .accessibilityLabel(pt.model.name)
                            .accessibilityValue("\(benchmark.shortTitle) \(ModelBrandStyle.formatValue(pt.score, descriptor: benchmark))")
                        }
                    }
                    .frame(height: 208)
                }

                if let sel = selectedDatum {
                    chartCallout(
                        model: sel.model,
                        metricText: "\(benchmark.shortTitle) \(ModelBrandStyle.formatValue(sel.score, descriptor: benchmark))",
                        secondaryText: ModelBrandStyle.formatMonthlyUSD(sel.costMonthly),
                        deltaText: baselineModel.flatMap { AACatalog.directionalDelta(model: sel.model, vs: $0, benchmarkID: benchmark.id) }
                            .map { ModelBrandStyle.formatDelta($0, descriptor: benchmark) + " vs baseline" },
                        badge: sel.isBaseline ? "Baseline" : (sel.isPareto ? "Pareto optimal" : nil),
                        onInspect: { onInspect(sel.model) }
                    )
                }

                Text(data.omitted == 0 ? "◆ Baseline · Dashed line: value frontier" :
                     "◆ Baseline · Value frontier · \(data.omitted) with missing data")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: - 2. Speed vs Intelligence

private struct SpeedIntelligenceChartView: View {
    struct Datum: Identifiable {
        var id: String { model.id }
        let model: AAModel
        let speed: Double
        let score: Double
        let isPareto: Bool
        let isBaseline: Bool
    }

    let models: [AAModel]
    let baselineModel: AAModel?
    let benchmark: BenchmarkDescriptor
    @Binding var viewport: ChartViewport
    @Binding var selectedModelID: String?
    var onInspect: (AAModel) -> Void

    private var computed: (points: [Datum], paretoLine: [Datum], omitted: Int) {
        let frontier = WorkloadCostEstimator.speedParetoFrontier(models: models, qualityMetricID: benchmark.id)
        var pts: [Datum] = []
        var omitted = 0
        for m in models {
            guard let spd = m.value(.speed), let score = m.value(for: benchmark.id), score.isFinite, spd.isFinite else {
                omitted += 1
                continue
            }
            pts.append(Datum(
                model: m, speed: spd, score: score,
                isPareto: frontier.contains(m.id),
                isBaseline: baselineModel?.id == m.id
            ))
        }
        let line = pts.filter(\.isPareto).sorted { $0.speed < $1.speed }
        return (pts, line, omitted)
    }

    private var selectedDatum: Datum? {
        guard let id = selectedModelID else { return nil }
        return computed.points.first { $0.id == id }
    }

    var body: some View {
        let data = computed
        let scores = data.points.map(\.score)
        let yMin = (scores.min() ?? 40) - 3
        let yMax = (scores.max() ?? 70) + 3
        let xMax = max(10, (data.points.map(\.speed).max() ?? 100) * 1.12)

        VStack(alignment: .leading, spacing: 8) {
            if data.points.isEmpty {
                ContentUnavailableView("Speed or score unavailable", systemImage: "bolt.horizontal.fill",
                                       description: Text("Missing throughput measurements are kept unavailable rather than plotted as 0 tok/s."))
                    .frame(height: 190)
            } else {
                ModelChartPlot(
                    plotID: "chart-speed-intelligence",
                    xDomain: 0...xMax,
                    yDomain: yMin...yMax,
                    xTitle: "Output speed · tok/s",
                    yTitle: benchmark.title,
                    onTap: { proxy, tap, size in
                        selectedModelID = ModelChartPoint.nearest(
                            data.points.map { ModelChartPoint(id: $0.id, x: $0.speed, y: $0.score) },
                            to: tap, plot: proxy, size: size, selected: selectedModelID
                        )
                    },
                    saved: $viewport
                ) {
                    Chart {
                        ForEach(data.paretoLine) { pt in
                            LineMark(
                                x: .value("tok/s", pt.speed),
                                y: .value(benchmark.shortTitle, pt.score),
                                series: .value("Series", "Speed Frontier")
                            )
                            .foregroundStyle(Color.green.opacity(0.5))
                            .lineStyle(StrokeStyle(lineWidth: 2, dash: [5, 3]))
                        }
                        ForEach(data.points) { pt in
                            let active = selectedModelID == pt.id
                            PointMark(
                                x: .value("tok/s", pt.speed),
                                y: .value(benchmark.shortTitle, pt.score)
                            )
                            .foregroundStyle(ModelBrandStyle.color(for: pt.model))
                            .symbol(pt.isBaseline ? .diamond : .circle)
                            .symbolSize(active ? 160 : (pt.isBaseline ? 130 : (pt.isPareto ? 95 : 64)))
                            .accessibilityLabel(pt.model.name)
                            .accessibilityValue("\(benchmark.shortTitle) \(ModelBrandStyle.formatValue(pt.score, descriptor: benchmark))")
                        }
                    }
                    .frame(height: 208)
                }

                if let sel = selectedDatum {
                    chartCallout(
                        model: sel.model,
                        metricText: "\(benchmark.shortTitle) \(ModelBrandStyle.formatValue(sel.score, descriptor: benchmark))",
                        secondaryText: "\(Int(sel.speed.rounded())) tok/s",
                        deltaText: baselineModel?.value(.speed).map { base in
                            let ratio = sel.speed / max(base, 0.1)
                            return String(format: "%.2f× speed", ratio)
                        },
                        badge: sel.isBaseline ? "Baseline" : (sel.isPareto ? "Speed frontier" : nil),
                        onInspect: { onInspect(sel.model) }
                    )
                }

                Text(data.omitted == 0 ? "◆ Baseline · Dashed line: speed frontier" :
                     "◆ Baseline · Speed frontier · \(data.omitted) with missing data")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: - 3. Reasoning Diminishing Returns

private struct ReasoningReturnsChartView: View {
    let models: [AAModel]
    let workload: RepresentativeWorkload
    let benchmark: BenchmarkDescriptor
    @Binding var costViewport: ChartViewport
    @Binding var effortViewport: ChartViewport
    @Binding var selectedModelID: String?
    var onInspect: (AAModel) -> Void

    private var chartCurves: [WorkloadCostEstimator.ReasoningFamilyCurve] {
        WorkloadCostEstimator.reasoningCurves(in: models, metricID: benchmark.id, workload: workload)
    }

    private var reasoningXUsesEffortRank: Bool {
        chartCurves.contains { curve in
            let costs = Set(curve.steps.compactMap { $0.monthlyCostUSD.map { ($0 * 100).rounded() } })
            return costs.count <= 1
        } || chartCurves.contains { $0.steps.contains { $0.monthlyCostUSD == nil } }
    }

    var body: some View {
        let allCurves = chartCurves
        let useRank = reasoningXUsesEffortRank
        let plottable = allCurves.flatMap { curve in
            curve.steps.enumerated().compactMap { idx, step -> (curve: String, model: AAModel, label: String, x: Double, y: Double)? in
                guard let score = step.score else { return nil }
                guard let x = useRank ? Double(idx) : step.monthlyCostUSD, x.isFinite, score.isFinite else { return nil }
                return (curve.familyTitle, step.model, step.variantLabel, x, score)
            }
        }

        VStack(alignment: .leading, spacing: 10) {
            if plottable.isEmpty {
                ContentUnavailableView(
                    allCurves.isEmpty ? "No multi-tier families in view" : "Reasoning scores unavailable",
                    systemImage: "point.topleft.down.curvedto.point.bottomright.up",
                    description: Text("Add 2+ reasoning variants of the same model (e.g., Low, Medium, High) to see diminishing returns.")
                )
                .frame(height: 190)
            } else {
                let ys = plottable.map(\.y)
                let yMin = (ys.min() ?? 40) - 2.5
                let yMax = (ys.max() ?? 70) + 2.5
                let maxX = max(1, plottable.map(\.x).max() ?? 2)

                ModelChartPlot(
                    plotID: "chart-reasoning-returns",
                    xDomain: (useRank ? -0.25 : 0)...(useRank ? maxX + 0.25 : maxX * 1.1),
                    yDomain: yMin...yMax,
                    xTitle: useRank ? "Variant order" : "\(workload.name) · est. API $/mo",
                    yTitle: benchmark.title,
                    xTicks: useRank ? (0...Int(maxX)).map(Double.init) : nil,
                    xLabel: useRank ? { "Tier \(Int($0) + 1)" } : nil,
                    onTap: { proxy, tap, size in
                        selectedModelID = ModelChartPoint.nearest(
                            plottable.map { ModelChartPoint(id: $0.model.id, x: $0.x, y: $0.y) },
                            to: tap, plot: proxy, size: size, selected: selectedModelID
                        )
                    },
                    saved: useRank ? $effortViewport : $costViewport
                ) {
                    Chart {
                        ForEach(plottable, id: \.model.id) { item in
                            LineMark(
                                x: .value(useRank ? "Effort Tier" : "Monthly Cost", item.x),
                                y: .value(benchmark.shortTitle, item.y),
                                series: .value("Family", item.curve)
                            )
                            .foregroundStyle(ModelBrandStyle.color(for: item.model))
                            .lineStyle(StrokeStyle(lineWidth: 2.5))
                            .interpolationMethod(.monotone)

                            PointMark(
                                x: .value(useRank ? "Effort Tier" : "Monthly Cost", item.x),
                                y: .value(benchmark.shortTitle, item.y)
                            )
                            .foregroundStyle(ModelBrandStyle.color(for: item.model))
                            .symbolSize(selectedModelID == item.model.id ? 140 : 88)
                            .accessibilityLabel(item.model.name)
                            .accessibilityValue(item.label)
                        }
                    }
                    .frame(height: 208)
                }
                .id(useRank)

                if let selected = plottable.first(where: { $0.model.id == selectedModelID }) {
                    chartCallout(
                        model: selected.model,
                        metricText: "\(benchmark.shortTitle) \(ModelBrandStyle.formatValue(selected.y, descriptor: benchmark))",
                        secondaryText: useRank ? selected.label : ModelBrandStyle.formatMonthlyUSD(selected.x),
                        deltaText: nil,
                        badge: nil,
                        onInspect: { onInspect(selected.model) }
                    )
                }

                VStack(alignment: .leading, spacing: 8) {
                    ForEach(allCurves.prefix(3)) { curve in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 6) {
                                Circle()
                                    .fill(curve.steps.first.map { ModelBrandStyle.color(for: $0.model) } ?? Color.accentColor)
                                    .frame(width: 8, height: 8)
                                Text("\(curve.familyTitle) · \(curve.creatorName)")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.secondary)
                            }
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 6) {
                                    ForEach(curve.steps) { step in
                                        Button {
                                            selectedModelID = step.model.id
                                            onInspect(step.model)
                                        } label: {
                                            VStack(alignment: .leading, spacing: 2) {
                                                Text(step.variantLabel)
                                                    .font(.caption2.weight(.bold))
                                                Text(ModelBrandStyle.formatValue(step.score, descriptor: benchmark))
                                                    .font(.subheadline.monospacedDigit().weight(.semibold))
                                                if let d = step.deltaScoreFromPrevious {
                                                    let costChanged = (step.costMultiplierFromPrevious.map { abs($0 - 1.0) > 0.05 } ?? false)
                                                    let detail: String = {
                                                        if costChanged, let cm = step.costMultiplierFromPrevious {
                                                            return String(format: " · %.1f× $", cm)
                                                        }
                                                        if let sm = step.speedMultiplierFromPrevious {
                                                            return String(format: " · %.2f× spd", sm)
                                                        }
                                                        return ""
                                                    }()
                                                    Text("\(d >= 0 ? "+" : "")\(d.formatted(.number.precision(.fractionLength(0...1))))\(detail)")
                                                        .font(.system(size: 9.5).monospacedDigit())
                                                        .foregroundStyle(d >= 3 ? Color.green : Color.orange)
                                                } else {
                                                    Text(step.monthlyCostUSD.map { ModelBrandStyle.formatMonthlyUSD($0) } ?? "Base tier")
                                                        .font(.system(size: 9.5))
                                                        .foregroundStyle(.secondary)
                                                }
                                            }
                                            .padding(.horizontal, 9)
                                            .padding(.vertical, 6)
                                            .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.05)))
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}

// MARK: - 4. Prioritized Benchmarks Bar Comparison

private struct BenchmarkBarsChartView: View {
    struct BarDatum: Identifiable {
        var id: String { "\(model.id)|\(bench.id)" }
        let model: AAModel
        let bench: BenchmarkDescriptor
        let value: Double
        let y: Double
        let color: Color
    }

    let models: [AAModel]
    let baselineModel: AAModel?
    let benchmarks: [BenchmarkDescriptor]
    @Binding var viewport: ChartViewport
    @Binding var selectedModelID: String?
    var onInspect: (AAModel) -> Void
    @State private var selectedBenchmark: String?

    private var shownModels: [AAModel] { Array(models.prefix(7)) }
    private var quality: [BenchmarkDescriptor] { benchmarks.filter { $0.category == .quality } }
    private let palette: [Color] = [.teal, .indigo, .orange, .pink]

    private var barRows: [BarDatum] {
        shownModels.enumerated().flatMap { modelIndex, model in
            quality.enumerated().compactMap { index, bench in
                guard let value = model.value(for: bench.id), value.isFinite else { return nil }
                let offset = (Double(index) - Double(quality.count - 1) / 2) * 0.19
                return BarDatum(model: model, bench: bench, value: value,
                                y: Double(shownModels.count - 1 - modelIndex) - offset,
                                color: palette[index % palette.count])
            }
        }
    }

    var body: some View {
        let rows = barRows
        let unavailable = shownModels.count * quality.count - rows.count
        let xMin = min(0, rows.map(\.value).min() ?? 0)
        let xMax = max(1, rows.map(\.value).max() ?? 0)
        VStack(alignment: .leading, spacing: 8) {
            if rows.isEmpty {
                ContentUnavailableView("No quality scores available", systemImage: "chart.bar.xaxis",
                                       description: Text("Reorder or enable quality benchmarks in Customize."))
                    .frame(height: 180)
            } else {
                ModelChartPlot(
                    plotID: "chart-benchmark-bars",
                    xDomain: (xMin < 0 ? xMin * 1.06 : 0)...(xMax * 1.06),
                    yDomain: -0.55...(Double(shownModels.count) - 0.45),
                    xTitle: "Benchmark score",
                    yTitle: "Models",
                    yTicks: shownModels.indices.map(Double.init),
                    yLabel: { value in compactLabel(shownModels[shownModels.count - 1 - Int(value)]) },
                    onTap: { proxy, tap, size in
                        guard let row = rows.min(by: { distance($0, tap: tap, proxy: proxy, size: size) <
                            distance($1, tap: tap, proxy: proxy, size: size) }),
                              distance(row, tap: tap, proxy: proxy, size: size) < 14 else {
                            selectedModelID = nil
                            selectedBenchmark = nil
                            return
                        }
                        selectedModelID = row.model.id
                        selectedBenchmark = row.bench.id
                    },
                    saved: $viewport
                ) {
                    Chart(rows) { row in
                        BarMark(xStart: .value("Zero", 0.0), xEnd: .value("Score", row.value),
                                y: .value("Model and benchmark", row.y), height: .fixed(5))
                            .foregroundStyle(row.color.opacity(selectedModelID == row.model.id ? 1 : 0.8))
                            .cornerRadius(2)
                            .accessibilityLabel("\(row.model.name), \(row.bench.title)")
                            .accessibilityValue(ModelBrandStyle.formatValue(row.value, descriptor: row.bench))
                    }
                    .frame(height: max(165, CGFloat(shownModels.count) * 37))
                }

                if let row = rows.first(where: { $0.model.id == selectedModelID && $0.bench.id == selectedBenchmark }) {
                    chartCallout(model: row.model, metricText: row.bench.title,
                                 secondaryText: ModelBrandStyle.formatValue(row.value, descriptor: row.bench),
                                 deltaText: nil, badge: row.model.id == baselineModel?.id ? "Baseline" : nil,
                                 onInspect: { onInspect(row.model) })
                }

                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 9) { legend }
                    VStack(alignment: .leading, spacing: 3) { legend }
                }
                if unavailable > 0 {
                    Text("\(unavailable) unavailable measurement\(unavailable == 1 ? "" : "s")")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var legend: some View {
        ForEach(Array(quality.enumerated()), id: \.element.id) { index, benchmark in
            Label {
                Text(benchmark.shortTitle).font(.caption)
            } icon: {
                Circle().fill(palette[index % palette.count]).frame(width: 7, height: 7)
            }
        }
    }

    private func distance(_ row: BarDatum, tap: CGPoint, proxy: ChartProxy, size: CGSize) -> CGFloat {
        guard let y = proxy.position(forY: row.y), (0...size.height).contains(y),
              let end = proxy.position(forX: row.value), let zero = proxy.position(forX: 0.0),
              max(end, zero) >= 0, min(end, zero) <= size.width else { return .infinity }
        let closest = min(max(tap.x, min(zero, end)), max(zero, end))
        return hypot(closest - tap.x, y - tap.y)
    }
}

// MARK: - 5. Workload Monthly Cost Stacked Bar Chart

struct WorkloadCostBarChart: View {
    struct CostRow: Identifiable {
        let id: String
        let model: AAModel
        let label: String
        let bucket: String
        let amount: Double
        let total: Double
    }

    let models: [AAModel]
    let workload: RepresentativeWorkload
    let onSelect: (AAModel) -> Void

    private var pricedEntries: [(AAModel, WorkloadCostEstimate)] {
        models.compactMap { m -> (AAModel, WorkloadCostEstimate)? in
            guard let est = WorkloadCostEstimator.estimate(for: m, workload: workload) else { return nil }
            return (m, est)
        }.sorted { $0.1.monthlyUSD < $1.1.monthlyUSD }
    }

    private var costRows: [CostRow] {
        var out: [CostRow] = []
        for (m, est) in pricedEntries {
            let lbl = compactLabel(m)
            out.append(CostRow(id: "\(m.id)-in", model: m, label: lbl, bucket: "Input", amount: est.inputShareUSD, total: est.monthlyUSD))
            out.append(CostRow(id: "\(m.id)-out", model: m, label: lbl, bucket: "Output", amount: est.outputShareUSD, total: est.monthlyUSD))
        }
        return out
    }

    var body: some View {
        let entries = pricedEntries
        let maxMonthly = max(1.0, entries.map(\.1.monthlyUSD).max() ?? 1.0)
        let missing = models.count - entries.count
        VStack(alignment: .leading, spacing: 9) {
            if entries.isEmpty {
                Text("No models in your view have complete input & output AA pricing.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 14) {
                        Label("Input tokens", systemImage: "circle.fill")
                            .foregroundStyle(Color.accentColor)
                        Label("Output tokens", systemImage: "circle.fill")
                            .foregroundStyle(Color.roomClaude)
                        Spacer()
                    }
                    .font(.caption2)
                    Text("Uses AA $/1M token rates × your workload tokens (tiers with identical $/1M rates estimate identically unless token counts differ).")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                .padding(.bottom, 2)

                ForEach(entries, id: \.0.id) { model, est in
                    let inFrac = est.inputShareUSD / maxMonthly
                    let outFrac = est.outputShareUSD / maxMonthly
                    Button { onSelect(model) } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                Text(compactLabel(model))
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                Spacer()
                                Text(ModelBrandStyle.formatMonthlyUSD(est.monthlyUSD))
                                    .font(.caption.monospacedDigit().weight(.bold))
                                    .foregroundStyle(.primary)
                            }
                            GeometryReader { geo in
                                ZStack(alignment: .leading) {
                                    Capsule().fill(Color.primary.opacity(0.08))
                                    HStack(spacing: 1) {
                                        if inFrac > 0 {
                                            Capsule().fill(Color.accentColor)
                                                .frame(width: max(3, geo.size.width * inFrac))
                                        }
                                        if outFrac > 0 {
                                            Capsule().fill(Color.roomClaude)
                                                .frame(width: max(3, geo.size.width * outFrac))
                                        }
                                    }
                                }
                            }
                            .frame(height: 8)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            if missing > 0 {
                Text("\(missing) model\(missing == 1 ? "" : "s") omitted — incomplete AA token pricing (never fabricated).")
                    .font(.caption2)
                    .foregroundStyle(.orange)
            }
        }
    }
}

// MARK: - Helpers

private func compactLabel(_ model: AAModel) -> String {
    let info = model.reasoningVariant
    let base = info.familyTitle
        .replacingOccurrences(of: "Claude ", with: "")
        .replacingOccurrences(of: "Gemini ", with: "Gem ")
        .replacingOccurrences(of: "Synthetic ", with: "")
    if let v = info.variantLabel {
        let shortV = v
            .replacingOccurrences(of: "Medium", with: "Med")
            .replacingOccurrences(of: "Non-reasoning", with: "Base")
            .replacingOccurrences(of: "Thinking", with: "Think")
        return "\(base) · \(shortV)"
    }
    return base
}

@MainActor
@ViewBuilder
private func chartCallout(
    model: AAModel,
    metricText: String,
    secondaryText: String,
    deltaText: String?,
    badge: String?,
    onInspect: @escaping () -> Void
) -> some View {
    HStack(spacing: 10) {
        Circle()
            .fill(ModelBrandStyle.color(for: model))
            .frame(width: 9, height: 9)
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 6) {
                Text(model.name)
                    .font(.caption.weight(.bold))
                    .lineLimit(1)
                    .accessibilityIdentifier("chart-selection-\(model.id)")
                if let badge {
                    Text(badge)
                        .font(.system(size: 9, weight: .bold))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1.5)
                        .background(Capsule().fill(Color.accentColor.opacity(0.18)))
                }
            }
            HStack(spacing: 6) {
                Text(metricText).font(.caption2.monospacedDigit().weight(.semibold))
                Text("·").foregroundStyle(.secondary)
                Text(secondaryText).font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                if let deltaText {
                    Text("·").foregroundStyle(.secondary)
                    Text(deltaText).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                }
            }
        }
        Spacer(minLength: 4)
        Button("Details") { onInspect() }
            .accessibilityIdentifier("chart-point-details")
            .font(.caption2.weight(.semibold))
            .buttonStyle(.bordered)
            .controlSize(.small)
    }
    .padding(.horizontal, 10)
    .padding(.vertical, 8)
    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.06)))
}
#endif
