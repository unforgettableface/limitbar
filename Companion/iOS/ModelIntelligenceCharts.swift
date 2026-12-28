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
        let hash = abs(model.model_creator.id.hashValue)
        let palette: [Color] = [.teal, .indigo, .pink, .mint, .cyan, .brown]
        return palette[hash % palette.count]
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
    @Binding var selectedModelID: String?
    var onInspect: (AAModel) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(mode.title)
                        .font(.headline)
                    Text(mode.subtitle)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                if let base = baselineModel {
                    Label(compactLabel(base), systemImage: "scope")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(Color.primary.opacity(0.06)))
                }
            }

            // Chart mode selector
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 5) {
                    ForEach(ModelChartMode.allCases) { item in
                        let active = mode == item
                        Button {
                            withAnimation(.spring(response: 0.28, dampingFraction: 0.78)) { mode = item }
                        } label: {
                            Label(item.title, systemImage: item.symbol)
                                .font(.system(size: 11, weight: active ? .semibold : .medium))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 5.5)
                                .foregroundStyle(active ? Color.primary : Color.secondary)
                                .background(
                                    Capsule().fill(active ? Color.accentColor.opacity(0.18) : Color.primary.opacity(0.05))
                                )
                                .overlay(
                                    Capsule().strokeBorder(active ? Color.accentColor.opacity(0.55) : Color.white.opacity(0.14), lineWidth: 0.7)
                                )
                        }
                        .buttonStyle(.plain)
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
                    selectedModelID: $selectedModelID,
                    onInspect: onInspect
                )
            case .speedVsIntelligence:
                SpeedIntelligenceChartView(
                    models: models,
                    baselineModel: baselineModel,
                    benchmark: primaryBenchmark,
                    selectedModelID: $selectedModelID,
                    onInspect: onInspect
                )
            case .reasoningReturns:
                ReasoningReturnsChartView(
                    models: models,
                    workload: workload,
                    benchmark: primaryBenchmark,
                    selectedModelID: $selectedModelID,
                    onInspect: onInspect
                )
            case .benchmarkBars:
                BenchmarkBarsChartView(
                    models: models,
                    baselineModel: baselineModel,
                    benchmarks: Array(prioritizedBenchmarks.prefix(4)),
                    selectedModelID: $selectedModelID,
                    onInspect: onInspect
                )
            }
        }
        .padding(14)
        .phoneGlassCard(cornerRadius: 20)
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
                  let score = m.value(for: benchmark.id) else {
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
        let baseX = baselineModel.flatMap { WorkloadCostEstimator.estimate(for: $0, workload: workload)?.monthlyUSD }
        let baseY = baselineModel?.value(for: benchmark.id)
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
                Chart {
                    if let baseX {
                        RuleMark(x: .value("Baseline Cost", baseX))
                            .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                            .foregroundStyle(Color.secondary.opacity(0.45))
                    }
                    if let baseY {
                        RuleMark(y: .value("Baseline Score", baseY))
                            .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                            .foregroundStyle(Color.secondary.opacity(0.45))
                    }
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
                        .annotation(position: pt.isBaseline ? .bottomLeading : .topLeading, spacing: 4) {
                            if active || pt.isBaseline {
                                Text(compactLabel(pt.model))
                                    .font(.system(size: 9, weight: .bold))
                                    .foregroundStyle(active ? Color.primary : Color.secondary)
                                    .padding(.horizontal, 4).padding(.vertical, 1)
                                    .background(Capsule().fill(Color(uiColor: .systemBackground).opacity(0.75)))
                                    .lineLimit(1)
                            }
                        }
                    }
                }
                .chartXScale(domain: 0...xMax)
                .chartYScale(domain: yMin...yMax)
                .chartXAxisLabel("\(workload.name) ($/mo API est.)", alignment: .trailing)
                .chartYAxisLabel(benchmark.shortTitle)
                .chartOverlay { proxy in
                    GeometryReader { geo in
                        Rectangle().fill(.clear).contentShape(Rectangle())
                            .onTapGesture { loc in
                                selectNearest(at: loc, in: proxy, geo: geo, points: data.points)
                            }
                    }
                }
                .frame(height: 215)
                .accessibilityIdentifier("chart-value-frontier")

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

                HStack(spacing: 8) {
                    Text("◆ Baseline  ·  ┄ Value frontier  ·  Tap dot to inspect")
                    Spacer()
                    if data.omitted > 0 {
                        Text("\(data.omitted) omitted (no price/score)")
                            .foregroundStyle(.orange)
                    }
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
            }
        }
    }

    private func selectNearest(at loc: CGPoint, in proxy: ChartProxy, geo: GeometryProxy, points: [Datum]) {
        guard let plotFrame = proxy.plotFrame else { return }
        let frame = geo[plotFrame]
        var best: (id: String, dist: CGFloat)?
        for pt in points {
            guard let px = proxy.position(forX: pt.costMonthly),
                  let py = proxy.position(forY: pt.score) else { continue }
            let dx = (frame.origin.x + px) - loc.x
            let dy = (frame.origin.y + py) - loc.y
            let d = hypot(dx, dy)
            if d < 36, (best == nil || d < best!.dist) {
                best = (pt.id, d)
            }
        }
        selectedModelID = best?.id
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
    @Binding var selectedModelID: String?
    var onInspect: (AAModel) -> Void

    private var computed: (points: [Datum], paretoLine: [Datum], omitted: Int) {
        let frontier = WorkloadCostEstimator.speedParetoFrontier(models: models, qualityMetricID: benchmark.id)
        var pts: [Datum] = []
        var omitted = 0
        for m in models {
            guard let spd = m.value(.speed), let score = m.value(for: benchmark.id) else {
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
        let baseX = baselineModel?.value(.speed)
        let baseY = baselineModel?.value(for: benchmark.id)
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
                Chart {
                    if let baseX {
                        RuleMark(x: .value("Baseline Speed", baseX))
                            .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                            .foregroundStyle(Color.secondary.opacity(0.45))
                    }
                    if let baseY {
                        RuleMark(y: .value("Baseline Score", baseY))
                            .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                            .foregroundStyle(Color.secondary.opacity(0.45))
                    }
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
                        .annotation(position: pt.isBaseline ? .topLeading : (pt.speed > 135 ? .topLeading : .topTrailing), spacing: 4) {
                            if active || pt.isBaseline || (pt.speed > 150) {
                                Text(compactLabel(pt.model))
                                    .font(.system(size: 9, weight: (active || pt.isBaseline) ? .bold : .medium))
                                    .foregroundStyle(active ? Color.primary : Color.secondary)
                                    .padding(.horizontal, 4).padding(.vertical, 1)
                                    .background(Capsule().fill(Color(uiColor: .systemBackground).opacity(0.75)))
                                    .lineLimit(1)
                            }
                        }
                    }
                }
                .chartXScale(domain: 0...xMax)
                .chartYScale(domain: yMin...yMax)
                .chartXAxisLabel("Output speed (tok/s)", alignment: .trailing)
                .chartYAxisLabel(benchmark.shortTitle)
                .chartOverlay { proxy in
                    GeometryReader { geo in
                        Rectangle().fill(.clear).contentShape(Rectangle())
                            .onTapGesture { loc in
                                guard let plotFrame = proxy.plotFrame else { return }
                                let frame = geo[plotFrame]
                                var best: (id: String, dist: CGFloat)?
                                for pt in data.points {
                                    guard let px = proxy.position(forX: pt.speed),
                                          let py = proxy.position(forY: pt.score) else { continue }
                                    let d = hypot((frame.origin.x + px) - loc.x, (frame.origin.y + py) - loc.y)
                                    if d < 36, (best == nil || d < best!.dist) { best = (pt.id, d) }
                                }
                                selectedModelID = best?.id
                            }
                    }
                }
                .frame(height: 215)
                .accessibilityIdentifier("chart-speed-intelligence")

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

                HStack {
                    Text("Top-right is smarter & faster")
                    Spacer()
                    if data.omitted > 0 {
                        Text("\(data.omitted) omitted (no speed/score)").foregroundStyle(.orange)
                    }
                }
                .font(.caption2)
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
                let x = useRank ? Double(idx) : (step.monthlyCostUSD ?? Double(idx))
                return (curve.familyTitle, step.model, step.variantLabel, x, score)
            }
        }

        VStack(alignment: .leading, spacing: 10) {
            if allCurves.isEmpty {
                ContentUnavailableView(
                    "No multi-tier families in view",
                    systemImage: "point.topleft.down.curvedto.point.bottomright.up",
                    description: Text("Add 2+ reasoning variants of the same model (e.g., Low, Medium, High) to see diminishing returns.")
                )
                .frame(height: 190)
            } else {
                let ys = plottable.map(\.y)
                let yMin = (ys.min() ?? 40) - 2.5
                let yMax = (ys.max() ?? 70) + 2.5
                let maxX = max(1, plottable.map(\.x).max() ?? 2)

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
                        .annotation(position: item.curve.contains("Claude") ? .top : .bottom, spacing: 4) {
                            if !useRank {
                                Text(item.label)
                                    .font(.system(size: 8.5, weight: .semibold))
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                .chartXScale(domain: (useRank ? -0.25 : 0)...(useRank ? maxX + 0.25 : maxX * 1.1))
                .chartYScale(domain: yMin...yMax)
                .chartXAxis {
                    if useRank {
                        AxisMarks(values: [0, 1, 2, 3].filter { Double($0) <= maxX }) { val in
                            if let idx = val.as(Int.self) {
                                let names = ["Low", "Med", "High", "Max"]
                                AxisValueLabel(idx < names.count ? names[idx] : "T\(idx + 1)")
                            }
                            AxisGridLine()
                        }
                    } else {
                        AxisMarks()
                    }
                }
                .chartXAxisLabel(useRank ? "Reasoning effort tier" : "\(workload.name) ($/mo)", alignment: .trailing)
                .chartYAxisLabel(benchmark.shortTitle)
                .frame(height: 195)
                .accessibilityIdentifier("chart-reasoning-returns")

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
        let modelLabel: String
        let bench: BenchmarkDescriptor
        let value: Double
    }

    let models: [AAModel]
    let baselineModel: AAModel?
    let benchmarks: [BenchmarkDescriptor]
    @Binding var selectedModelID: String?
    var onInspect: (AAModel) -> Void

    private var shownModels: [AAModel] {
        Array(models.prefix(7))
    }

    private var barRows: [BarDatum] {
        var out: [BarDatum] = []
        for m in shownModels {
            let lbl = compactLabel(m)
            for b in benchmarks where b.category == .quality {
                if let v = m.value(for: b.id) {
                    out.append(BarDatum(model: m, modelLabel: lbl, bench: b, value: v))
                }
            }
        }
        return out
    }

    private var missingCount: Int {
        shownModels.reduce(0) { acc, m in
            acc + benchmarks.filter { $0.category == .quality && m.value(for: $0.id) == nil }.count
        }
    }

    var body: some View {
        let rows = barRows
        VStack(alignment: .leading, spacing: 8) {
            if rows.isEmpty {
                ContentUnavailableView("No quality scores available", systemImage: "chart.bar.xaxis",
                                       description: Text("Reorder or enable quality benchmarks in Customize."))
                    .frame(height: 180)
            } else {
                Chart(rows) { row in
                    BarMark(
                        x: .value("Score", row.value),
                        y: .value("Model", row.modelLabel)
                    )
                    .foregroundStyle(by: .value("Benchmark", row.bench.shortTitle))
                    .position(by: .value("Benchmark", row.bench.shortTitle))
                    .cornerRadius(4)
                }
                .chartLegend(position: .bottom, spacing: 8)
                .frame(height: max(180, CGFloat(shownModels.count) * 44))
                .accessibilityIdentifier("chart-benchmark-bars")

                // Explicit unavailable chips so missing scores are never mistaken for 0
                if missingCount > 0 {
                    Text("\(missingCount) unavailable measurement\(missingCount == 1 ? "" : "s") omitted (never shown as 0).")
                        .font(.caption2)
                        .foregroundStyle(.orange)
                }
            }
        }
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
            .font(.caption2.weight(.semibold))
            .buttonStyle(.bordered)
            .controlSize(.small)
    }
    .padding(.horizontal, 10)
    .padding(.vertical, 8)
    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.06)))
}
#endif
