#if DEBUG || ROOMIES_INTERNAL_TEST
import Charts
import LimitBarKit
import SwiftUI
import UIKit

/// Shared plot controls. A two-finger drag moves the plot without taking over one-finger page scrolling.
struct ModelChartPlot<Plot: View>: View {
    private enum Axes: String, CaseIterable {
        case both = "Both", x = "X", y = "Y"
    }

    let plotID: String
    let xDomain: ClosedRange<Double>
    let yDomain: ClosedRange<Double>
    let xTitle: String
    let yTitle: String
    var xTicks: [Double]? = nil
    var yTicks: [Double]? = nil
    var xLabel: ((Double) -> String)? = nil
    var yLabel: ((Double) -> String)? = nil
    var onTap: (ChartProxy, CGPoint, CGSize) -> Void
    @Binding var saved: ChartViewport
    @ViewBuilder var plot: () -> Plot
    @State private var axes = Axes.both
    @State private var draft: ChartViewport?

    private var viewport: ChartViewport { draft ?? saved }

    var body: some View {
        let xRange = viewport.x.visible(in: xDomain)
        let yRange = viewport.y.visible(in: yDomain)
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Picker("Adjust axes", selection: $axes) {
                    ForEach(Axes.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 160)
                Spacer(minLength: 0)
                icon("minus.magnifyingglass", "Zoom out", id: "chart-zoom-out") { zoom(1 / 1.6) }
                icon("plus.magnifyingglass", "Zoom in", id: "chart-zoom-in") { zoom(1.6) }
                icon("arrow.counterclockwise", "Reset chart range", id: "chart-reset") {
                    draft = nil
                    saved = .init()
                }
                .disabled(viewport == .init())
            }

            HStack(alignment: .firstTextBaseline) {
                Text(yTitle)
                    .font(.caption.weight(.semibold))
                    .accessibilityIdentifier("chart-y-axis")
                    .accessibilityValue(rangeDescription(x: xRange, y: yRange))
                Spacer(minLength: 4)
                if viewport != .init() {
                    Menu {
                        Button("Pan X left") { pan(x: 0.25, y: 0) }.disabled(viewport.x.span == 1)
                        Button("Pan X right") { pan(x: -0.25, y: 0) }.disabled(viewport.x.span == 1)
                        Button("Pan Y down") { pan(x: 0, y: 0.25) }.disabled(viewport.y.span == 1)
                        Button("Pan Y up") { pan(x: 0, y: -0.25) }.disabled(viewport.y.span == 1)
                    } label: {
                        Label("X \(zoomLabel(viewport.x)) · Y \(zoomLabel(viewport.y))", systemImage: "arrow.up.left.and.down.right.and.arrow.up.right.and.down.left")
                            .font(.caption.monospacedDigit())
                    }
                    .accessibilityIdentifier("chart-zoom-levels")
                    .accessibilityHint("Move either visible axis range")
                }
            }
            .foregroundStyle(.secondary)
            plot()
                .chartXScale(domain: xRange)
                .chartYScale(domain: yRange)
                .chartXAxis {
                    AxisMarks(position: .bottom, values: xTicks.map { explicit($0, in: xRange) } ?? automatic(xRange, count: 4)) { value in
                        AxisGridLine().foregroundStyle(.secondary.opacity(0.15))
                        AxisValueLabel {
                            if let number = value.as(Double.self) {
                                Text(xLabel?(number) ?? tickLabel(number))
                                    .font(.caption.monospacedDigit())
                            }
                        }
                    }
                }
                .chartYAxis {
                    AxisMarks(position: yTicks == nil ? .trailing : .leading,
                              values: yTicks.map { explicit($0, in: yRange) } ?? automatic(yRange, count: 5)) { value in
                        AxisGridLine().foregroundStyle(.secondary.opacity(0.17))
                        AxisValueLabel {
                            if let number = value.as(Double.self) {
                                Text(yLabel?(number) ?? tickLabel(number))
                                    .font(.caption.monospacedDigit())
                                    .lineLimit(1)
                            }
                        }
                    }
                }
                .chartLegend(.hidden)
                .chartPlotStyle { $0.clipped() }
                .chartOverlay { proxy in
                    GeometryReader { geo in
                        if let anchor = proxy.plotFrame {
                            let frame = geo[anchor]
                            if frame.width > 0, frame.height > 0 {
                                ChartTouchSurface(
                                    tap: { onTap(proxy, $0, frame.size) },
                                    move: { scale, anchor, delta in
                                        draft = adjusted(scale, anchor: anchor, delta: delta)
                                    },
                                    finish: {
                                        if let draft { saved = draft }
                                        draft = nil
                                    }
                                )
                                .frame(width: frame.width, height: frame.height)
                                .position(x: frame.midX, y: frame.midY)
                                .accessibilityHidden(true)
                            }
                        }
                    }
                }
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier(plotID)
            Text(xTitle)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .trailing)
            Text("Pinch to zoom · Two fingers to pan · Tap for details")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func icon(_ symbol: String, _ label: String, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.body.weight(.medium))
                .frame(minWidth: 38, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityIdentifier(id)
    }

    private func zoom(_ scale: Double) {
        saved = adjusted(scale, anchor: CGPoint(x: 0.5, y: 0.5), delta: .zero)
    }

    private func adjusted(_ scale: Double, anchor: CGPoint, delta: CGPoint) -> ChartViewport {
        var range = viewport
        if axes != .y { range.x = range.x.transformed(scale: scale, anchor: anchor.x, translation: delta.x) }
        if axes != .x { range.y = range.y.transformed(scale: scale, anchor: 1 - anchor.y, translation: -delta.y) }
        return range
    }

    private func pan(x: Double, y: Double) {
        saved = ChartViewport(
            x: viewport.x.transformed(scale: 1, anchor: 0.5, translation: x),
            y: viewport.y.transformed(scale: 1, anchor: 0.5, translation: y)
        )
    }

    private func zoomLabel(_ axis: ChartAxisRange) -> String {
        tickLabel(1 / axis.span) + "×"
    }

    private func rangeDescription(x: ClosedRange<Double>, y: ClosedRange<Double>) -> String {
        "X \(tickLabel(x.lowerBound)) to \(tickLabel(x.upperBound)), Y \(tickLabel(y.lowerBound)) to \(tickLabel(y.upperBound))"
    }

    private func tickLabel(_ value: Double) -> String {
        value.formatted(.number.precision(.significantDigits(1...4)))
    }

    private func explicit(_ ticks: [Double], in range: ClosedRange<Double>) -> [Double] {
        ticks.filter { range.contains($0) }
    }

    /// Use readable decimal steps, with fewer labels on the narrow horizontal axis.
    private func automatic(_ range: ClosedRange<Double>, count: Int) -> [Double] {
        let rough = (range.upperBound - range.lowerBound) / Double(count - 1)
        guard rough.isFinite, rough > 0 else { return [range.lowerBound] }
        let unit = pow(10, floor(log10(rough)))
        guard unit > 0 else { return [range.lowerBound] }
        let step = ([1.0, 2, 2.5, 5, 10].first { $0 * unit >= rough } ?? 10) * unit
        let first = ceil(range.lowerBound / step)
        return (0..<count).map { (first + Double($0)) * step }.filter { range.contains($0) }
    }
}

struct ModelChartPoint {
    let id: String
    let x: Double
    let y: Double

    static func nearest(_ points: [Self], to tap: CGPoint, plot: ChartProxy, size: CGSize,
                        selected: String?) -> String? {
        let hits: [(id: String, distance: CGFloat)] = points.compactMap { point in
            guard let x = plot.position(forX: point.x), let y = plot.position(forY: point.y),
                  x >= 0, x <= size.width, y >= 0, y <= size.height else { return nil }
            let distance = hypot(x - tap.x, y - tap.y)
            return distance <= 28 ? (point.id, distance) : nil
        }.sorted { ($0.distance, $0.id) < ($1.distance, $1.id) }
        guard let closest = hits.first else { return nil }
        let overlapping = hits.filter { $0.distance <= closest.distance + 8 }
        if let index = overlapping.firstIndex(where: { $0.id == selected }) {
            return overlapping[(index + 1) % overlapping.count].id
        }
        return closest.id
    }

}

private struct ChartTouchSurface: UIViewRepresentable {
    var tap: (CGPoint) -> Void
    var move: (Double, CGPoint, CGPoint) -> Void
    var finish: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        let coordinator = context.coordinator
        let tap = UITapGestureRecognizer(target: coordinator, action: #selector(Coordinator.tapped(_:)))
        let pinch = UIPinchGestureRecognizer(target: coordinator, action: #selector(Coordinator.pinched(_:)))
        let pan = UIPanGestureRecognizer(target: coordinator, action: #selector(Coordinator.panned(_:)))
        pan.minimumNumberOfTouches = 2
        pan.maximumNumberOfTouches = 2
        pinch.delegate = coordinator
        pan.delegate = coordinator
        tap.require(toFail: pan)
        tap.require(toFail: pinch)
        for gesture in [tap, pinch, pan] { view.addGestureRecognizer(gesture) }
        return view
    }

    func updateUIView(_ view: UIView, context: Context) { context.coordinator.surface = self }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var surface: ChartTouchSurface
        private var active = Set<ObjectIdentifier>()

        init(_ surface: ChartTouchSurface) { self.surface = surface }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            gestureRecognizer.view === other.view
        }

        @objc func tapped(_ gesture: UITapGestureRecognizer) { surface.tap(gesture.location(in: gesture.view)) }

        @objc func pinched(_ gesture: UIPinchGestureRecognizer) {
            if gesture.state == .changed, let view = gesture.view {
                let point = gesture.location(in: view)
                surface.move(gesture.scale, fraction(point, in: view), .zero)
                gesture.scale = 1
            }
            track(gesture)
        }

        @objc func panned(_ gesture: UIPanGestureRecognizer) {
            if gesture.state == .changed, let view = gesture.view {
                surface.move(1, .zero, fraction(gesture.translation(in: view), in: view))
                gesture.setTranslation(.zero, in: view)
            }
            track(gesture)
        }

        private func fraction(_ point: CGPoint, in view: UIView) -> CGPoint {
            CGPoint(x: point.x / max(1, view.bounds.width), y: point.y / max(1, view.bounds.height))
        }

        private func track(_ gesture: UIGestureRecognizer) {
            let id = ObjectIdentifier(gesture)
            switch gesture.state {
            case .began: active.insert(id)
            case .ended, .cancelled, .failed:
                if active.remove(id) != nil, active.isEmpty { surface.finish() }
            default: break
            }
        }
    }
}
#endif
