#if DEBUG || ROOMIES_INTERNAL_TEST
import LimitBarKit
import SwiftUI

/// A common-scale profile chart, not a composite score or a model ranking.
struct PublishedRadarCard: View {
    let models: [AAModel]
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var selectedAxisID: String?

    private var axes: [BenchmarkDescriptor] { PublishedBenchmarks.radarAxes(for: models) }
    private var canPlot: Bool { (1...6).contains(models.count) && axes.count >= 3 && !typeSize.isAccessibilitySize }
    private let colors: [Color] = [.blue, .orange, .purple, .teal, .pink, .indigo]

    private var selectedAxis: BenchmarkDescriptor? {
        axes.first { $0.id == selectedAxisID } ?? axes.first
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Capability profile").font(.headline)
            Text("Shared published AA indices · 0–100 points per spoke")
                .font(.caption).foregroundStyle(.secondary)
            if canPlot {
                GeometryReader { proxy in
                    let size = proxy.size
                    Canvas { context, _ in
                        draw(context: context, size: size)
                    }
                    .contentShape(Rectangle())
                    .gesture(SpatialTapGesture().onEnded { event in
                        let center = CGPoint(x: size.width / 2, y: size.height / 2)
                        let angle = atan2(event.location.y - center.y, event.location.x - center.x) + .pi / 2
                        let normalized = (angle + 2 * .pi).truncatingRemainder(dividingBy: 2 * .pi)
                        let axis = Int((normalized / (2 * .pi) * Double(axes.count)).rounded()) % axes.count
                        selectedAxisID = axes[axis].id
                    })
                }
                .frame(height: 245)
                .accessibilityHidden(true)
                .accessibilityIdentifier("benchmark-radar-plot")
            } else if models.count > 6 {
                Text("Select up to six models for the radar. All selected models remain available in the detailed values below.")
                    .font(.footnote).foregroundStyle(.secondary)
            } else if axes.count < 3 {
                Text("There aren’t three shared, measured indices on the same scale. Switch to Side-by-side for available values; absent results are never plotted as zero.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            ForEach(Array(models.enumerated()), id: \.element.id) { index, model in
                HStack(spacing: 8) {
                    Circle().fill(colors[index % colors.count]).frame(width: 9, height: 9)
                        .accessibilityHidden(true)
                    Text(model.reasoningVariant.familyTitle).font(.subheadline.weight(.medium))
                    Spacer()
                    Text(model.reasoningVariant.variantLabel ?? "Default").font(.caption).foregroundStyle(.secondary)
                }
            }
            if let selectedAxis {
                Picker("Inspect a spoke", selection: Binding(
                    get: { selectedAxis.id }, set: { selectedAxisID = $0 }
                )) {
                    ForEach(axes) { Text($0.title).tag($0.id) }
                }
                .pickerStyle(.menu)
                .accessibilityIdentifier("benchmark-radar-axis")
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(models) { model in
                        HStack(alignment: .firstTextBaseline) {
                            Text(model.reasoningVariant.familyTitle + " · " + (model.reasoningVariant.variantLabel ?? "Default"))
                            Spacer(minLength: 8)
                            Text(ModelBrandStyle.formatValue(model.value(for: selectedAxis.id), descriptor: selectedAxis))
                                .monospacedDigit().fontWeight(.semibold)
                        }.font(.caption)
                    }
                }
                .accessibilityIdentifier("benchmark-radar-values")
            }
            Text("Only indices measured for every selected model are shown. The shape indicates strengths, not an overall winner.")
                .font(.caption2).foregroundStyle(.secondary)
        }
        .padding(14)
        .phoneGlassCard(cornerRadius: 22)
    }

    private func draw(context: GraphicsContext, size: CGSize) {
        guard axes.count >= 3 else { return }
        let center = CGPoint(x: size.width / 2, y: size.height / 2)
        let radius = min(size.width * 0.30, size.height * 0.35)
        func point(_ index: Int, _ fraction: CGFloat) -> CGPoint {
            let angle = Double(index) * 2 * .pi / Double(axes.count) - .pi / 2
            return CGPoint(x: center.x + CGFloat(cos(angle)) * radius * fraction,
                           y: center.y + CGFloat(sin(angle)) * radius * fraction)
        }
        func polygon(_ fractions: [CGFloat]) -> Path {
            Path { path in
                for index in axes.indices {
                    let p = point(index, fractions[index])
                    if index == 0 { path.move(to: p) } else { path.addLine(to: p) }
                }
                path.closeSubpath()
            }
        }
        for ring in [0.25, 0.5, 0.75, 1.0] {
            context.stroke(polygon(Array(repeating: CGFloat(ring), count: axes.count)), with: .color(.secondary.opacity(0.25)), lineWidth: 1)
        }
        for i in axes.indices {
            let line = Path { path in path.move(to: center); path.addLine(to: point(i, 1)) }
            let active = selectedAxis?.id == axes[i].id
            context.stroke(line, with: .color(active ? .primary.opacity(0.65) : .secondary.opacity(0.25)), lineWidth: active ? 1.5 : 1)
            let labelPoint = point(i, 1.25)
            context.draw(Text(axes[i].shortTitle).font(.caption2.weight(active ? .bold : .regular)).foregroundColor(.primary),
                         at: labelPoint)
            if models.count <= 3 {
                let values = models.compactMap { $0.value(for: axes[i].id) }
                if values.count == models.count {
                    context.draw(Text(values.map { ModelBrandStyle.formatValue($0) }.joined(separator: " · "))
                        .font(.system(size: 9, weight: .medium)).foregroundColor(.secondary),
                        at: CGPoint(x: labelPoint.x, y: labelPoint.y + 13))
                }
            }
        }
        for (index, model) in models.enumerated() {
            let scores = axes.compactMap { model.value(for: $0.id) }
            guard scores.count == axes.count else { continue }
            let fractions = scores.map { CGFloat($0 / 100) }
            let shape = polygon(fractions)
            let color = colors[index % colors.count]
            context.fill(shape, with: .color(color.opacity(0.13)))
            context.stroke(shape, with: .color(color), style: StrokeStyle(lineWidth: 2, lineJoin: .round))
            for i in axes.indices {
                let p = point(i, fractions[i])
                context.fill(Path(ellipseIn: CGRect(x: p.x - 2.5, y: p.y - 2.5, width: 5, height: 5)), with: .color(color))
            }
        }
        context.draw(Text("100").font(.system(size: 9)).foregroundColor(.secondary), at: CGPoint(x: center.x + 13, y: center.y - radius))
    }
}
#endif
