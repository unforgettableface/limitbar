import LimitBarKit
import SwiftUI

/// Zoomable, same-unit multi-source radar profile.
/// Enforces strict comparability:
/// - Only plots axes from ONE source sharing the exact same bounded 0...100 scale.
/// - Never plots absent/unavailable values as zero.
/// - Supports scale focus zoom (Full 0–100 vs Zoomed window around measured values) and pinch-to-zoom without clipping.
struct MultiSourceRadarCard: View {
    let snapshot: MultiSourceBenchmarkSnapshot
    let models: [UnifiedModelRecord]
    let sourceID: BenchmarkSourceID
    let focusedMetricIDs: [String]

    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var selectedAxisID: String?
    @State private var zoomFactor: Double = 1.0
    @GestureState private var pinchScale: CGFloat = 1.0

    private let colors: [Color] = [.blue, .orange, .purple, .teal, .pink, .indigo]

    private var projection: MultiSourceDashboardProjection.RadarProjection {
        MultiSourceDashboardProjection.radarProjection(
            snapshot: snapshot,
            models: models,
            sourceID: sourceID,
            focusedMetricIDs: focusedMetricIDs
        )
    }

    private var canPlot: Bool {
        projection.canPlot && !typeSize.isAccessibilitySize
    }

    private var selectedAxis: BenchmarkMetricDefinition? {
        projection.axes.first { $0.id == selectedAxisID } ?? projection.axes.first
    }

    private var effectiveZoom: Double {
        min(2.5, max(1.0, zoomFactor * Double(pinchScale)))
    }

    /// Computes dynamic radial floor when zoomed in so clustered frontier models (e.g. 70–98) separate legibly.
    private var visibleRadialMin: Double {
        guard effectiveZoom > 1.01 else { return projection.scaleMin }
        let allVals = models.flatMap { m in projection.axes.compactMap { m.value(for: $0.id) } }
        guard let minVal = allVals.min() else { return projection.scaleMin }
        let maxFloor = max(projection.scaleMin, floor((minVal - 5) / 5) * 5)
        let fraction = (effectiveZoom - 1.0) / 1.5
        return projection.scaleMin + (maxFloor - projection.scaleMin) * min(1.0, fraction)
    }

    var body: some View {
        let sourceName = snapshot.sourceReleases[sourceID]?.license.sourceName ?? sourceID.rawValue
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Capability profile")
                        .font(.headline)
                    Text("\(sourceName) · \(Int(visibleRadialMin))–\(Int(projection.scaleMax)) \(projection.unit.symbol)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 4)
                if canPlot {
                    HStack(spacing: 4) {
                        Button {
                            withAnimation(.snappy(duration: 0.2)) { zoomFactor = max(1.0, zoomFactor - 0.5) }
                        } label: {
                            Image(systemName: "minus.magnifyingglass")
                                .frame(width: 32, height: 32)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                        .disabled(zoomFactor <= 1.0)
                        .accessibilityLabel("Zoom out radar")

                        Button {
                            withAnimation(.snappy(duration: 0.2)) { zoomFactor = min(2.5, zoomFactor + 0.5) }
                        } label: {
                            Image(systemName: "plus.magnifyingglass")
                                .frame(width: 32, height: 32)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                        .disabled(zoomFactor >= 2.5)
                        .accessibilityLabel("Zoom in radar")

                        if zoomFactor > 1.0 {
                            Button {
                                withAnimation(.snappy(duration: 0.2)) { zoomFactor = 1.0 }
                            } label: {
                                Image(systemName: "arrow.counterclockwise")
                                    .frame(width: 32, height: 32)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                            .accessibilityLabel("Reset radar zoom")
                        }
                    }
                }
            }

            if canPlot {
                GeometryReader { proxy in
                    let size = proxy.size
                    Canvas { context, _ in
                        draw(context: context, size: size)
                    }
                    .contentShape(Rectangle())
                    .gesture(
                        SpatialTapGesture().onEnded { event in
                            let center = CGPoint(x: size.width / 2, y: size.height / 2)
                            let angle = atan2(event.location.y - center.y, event.location.x - center.x) + .pi / 2
                            let normalized = (angle + 2 * .pi).truncatingRemainder(dividingBy: 2 * .pi)
                            let axis = Int((normalized / (2 * .pi) * Double(projection.axes.count)).rounded()) % projection.axes.count
                            selectedAxisID = projection.axes[axis].id
                        }
                    )
                    .simultaneousGesture(
                        MagnificationGesture()
                            .updating($pinchScale) { value, state, _ in state = value }
                            .onEnded { value in
                                zoomFactor = min(2.5, max(1.0, zoomFactor * Double(value)))
                            }
                    )
                }
                .frame(height: 268)
                .accessibilityHidden(true)
                .accessibilityIdentifier("benchmark-radar-plot")
            } else if let reason = projection.unavailableReason {
                Text(reason)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            // Legend
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(models.enumerated()), id: \.element.id) { index, model in
                    HStack(spacing: 8) {
                        Circle().fill(colors[index % colors.count]).frame(width: 9, height: 9)
                            .accessibilityHidden(true)
                        Text(model.identity.familyTitle)
                            .font(.subheadline.weight(.medium))
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        Text(model.identity.shortEffortLabel)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            if let selectedAxis {
                Divider()
                HStack {
                    Text("Spoke values").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    Spacer()
                    Picker("Inspect a spoke", selection: Binding(
                        get: { selectedAxis.id }, set: { selectedAxisID = $0 }
                    )) {
                        ForEach(projection.axes) { Text($0.shortName).tag($0.id) }
                    }
                    .pickerStyle(.menu)
                    .accessibilityIdentifier("benchmark-radar-axis")
                }
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(models) { model in
                        let obs = model.observation(for: selectedAxis.id)
                        HStack(alignment: .firstTextBaseline) {
                            Text(model.identity.displayTitle)
                            Spacer(minLength: 8)
                            Text(selectedAxis.unit.format(obs?.value))
                                .monospacedDigit()
                                .fontWeight(.semibold)
                            if let unc = obs?.uncertainty?.compactSummary(unit: selectedAxis.unit) {
                                Text(unc)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .font(.caption)
                    }
                }
                .accessibilityIdentifier("benchmark-radar-values")
            }

            Text("Only same-unit indices measured for every selected model appear here. Absent scores are never plotted as zero.")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .padding(14)
        .phoneGlassCard(cornerRadius: 22)
    }

    private func draw(context: GraphicsContext, size: CGSize) {
        let axes = projection.axes
        guard axes.count >= 3 else { return }
        let center = CGPoint(x: size.width / 2, y: size.height / 2)
        // Generous label margin prevents clipping in portrait and landscape
        let radius = min(size.width * 0.27, size.height * 0.32)
        let rMin = visibleRadialMin
        let rSpan = max(1.0, projection.scaleMax - rMin)

        func point(_ index: Int, _ fraction: CGFloat) -> CGPoint {
            let angle = Double(index) * 2 * .pi / Double(axes.count) - .pi / 2
            return CGPoint(
                x: center.x + CGFloat(cos(angle)) * radius * fraction,
                y: center.y + CGFloat(sin(angle)) * radius * fraction
            )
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
            context.stroke(
                polygon(Array(repeating: CGFloat(ring), count: axes.count)),
                with: .color(.secondary.opacity(0.24)),
                lineWidth: 1
            )
        }

        for i in axes.indices {
            let line = Path { path in
                path.move(to: center)
                path.addLine(to: point(i, 1))
            }
            let active = selectedAxis?.id == axes[i].id
            context.stroke(
                line,
                with: .color(active ? .primary.opacity(0.65) : .secondary.opacity(0.24)),
                lineWidth: active ? 1.5 : 1
            )
            let labelPoint = point(i, 1.24)
            context.draw(
                Text(axes[i].shortName)
                    .font(.caption2.weight(active ? .bold : .regular))
                    .foregroundColor(.primary),
                at: labelPoint
            )
            if models.count <= 3 {
                let values = models.compactMap { $0.value(for: axes[i].id) }
                if values.count == models.count {
                    let text = values.map { projection.unit.format($0) }.joined(separator: " · ")
                    context.draw(
                        Text(text).font(.system(size: 8.5, weight: .medium)).foregroundColor(.secondary),
                        at: CGPoint(x: labelPoint.x, y: labelPoint.y + 12)
                    )
                }
            }
        }

        for (index, model) in models.enumerated() {
            let scores = axes.compactMap { model.value(for: $0.id) }
            guard scores.count == axes.count else { continue }
            let fractions = scores.map { val -> CGFloat in
                CGFloat(max(0, min(1, (val - rMin) / rSpan)))
            }
            let shape = polygon(fractions)
            let color = colors[index % colors.count]
            context.fill(shape, with: .color(color.opacity(0.14)))
            context.stroke(shape, with: .color(color), style: StrokeStyle(lineWidth: 2, lineJoin: .round))
            for i in axes.indices {
                let p = point(i, fractions[i])
                context.fill(Path(ellipseIn: CGRect(x: p.x - 2.5, y: p.y - 2.5, width: 5, height: 5)), with: .color(color))
            }
        }

        context.draw(
            Text("\(Int(projection.scaleMax))").font(.system(size: 9)).foregroundColor(.secondary),
            at: CGPoint(x: center.x + 14, y: center.y - radius)
        )
        if rMin > 0 {
            context.draw(
                Text("\(Int(rMin))").font(.system(size: 8.5)).foregroundColor(.secondary),
                at: CGPoint(x: center.x + 10, y: center.y + 2)
            )
        }
    }
}
