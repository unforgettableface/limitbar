import SwiftUI

/// The panel's border: slowly turning Siri-like light, a fine rim with two soft halos that breathe and drift.
/// It only moves while the panel is open, and only with "Moving glow" on (off by default under Reduce Motion).
struct PanelGlow: View {
    /// Room around the panel for the halo; the window is this much larger on every side.
    static let margin: CGFloat = 20
    static let cornerRadius: CGFloat = 24

    @ObservedObject var ui: PanelState

    var body: some View {
        PanelClock(ui: ui) { GlowRing(time: $0) }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Drives everything that moves in the panel, at 30 frames a second while it is open.
struct PanelClock<Content: View>: View {
    @ObservedObject var ui: PanelState
    @ViewBuilder var content: (Double) -> Content

    var body: some View {
        if ui.visible && ui.glowMoves {
            TimelineView(.animation(minimumInterval: 1 / 30)) { content($0.date.timeIntervalSinceReferenceDate) }
        } else {
            content(0)
        }
    }
}

/// The bevelled rim of the pane: a crisp highlight, a second line where the bevel ends, and spectral light that
/// gathers on part of the edge, bleeds a little way in and travels round. A soft streak crosses the pane now and then.
struct GlowRing: View {
    var time: Double

    private static let colors: [Color] = [
        Color(red: 1.00, green: 0.30, blue: 0.60), Color(red: 0.74, green: 0.35, blue: 1.00),
        Color(red: 0.30, green: 0.45, blue: 1.00), Color(red: 0.15, green: 0.82, blue: 1.00),
        Color(red: 0.45, green: 0.95, blue: 0.70), Color(red: 1.00, green: 0.72, blue: 0.25),
    ]

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: PanelGlow.cornerRadius, style: .continuous)
        let spectrum = light(turn: time * 24)
        ZStack {
            ZStack {
                shape.strokeBorder(spectrum, lineWidth: 14).blur(radius: 8).opacity(0.9)
                shape.strokeBorder(spectrum, lineWidth: 3).blur(radius: 1.2)
            }
            .mask(gather(turn: time * 36))
            .clipShape(shape)
            streak.clipShape(shape)
            shape.stroke(spectrum, lineWidth: 2.5).blur(radius: 7).opacity(0.5).mask(gather(turn: time * 36).padding(-PanelGlow.margin))
            shape.inset(by: 6).strokeBorder(shine, lineWidth: 0.75).opacity(0.4)
            shape.strokeBorder(shine, lineWidth: 1.25)
        }
        .padding(PanelGlow.margin)
    }

    /// White light from the upper left, caught again at the lower right, as on a thick glass edge.
    private var shine: AngularGradient {
        AngularGradient(stops: [.init(color: .white.opacity(0.35), location: 0), .init(color: .white.opacity(0.95), location: 0.12),
                                .init(color: .white.opacity(0.25), location: 0.30), .init(color: .white.opacity(0.35), location: 0.48),
                                .init(color: .white, location: 0.63), .init(color: .white.opacity(0.55), location: 0.78),
                                .init(color: .white.opacity(0.35), location: 1)],
                        center: .center, angle: .degrees(8 * sin(time * 0.5)))
    }

    private var streak: some View {
        GeometryReader { g in
            let cycle = (time / 7).truncatingRemainder(dividingBy: 1), across = min(1, cycle / 0.4)
            LinearGradient(colors: [.clear, .white.opacity(0.05), .white.opacity(0.22), .white.opacity(0.05), .clear], startPoint: .leading, endPoint: .trailing)
                .frame(width: 130, height: g.size.height * 1.6)
                .rotationEffect(.degrees(24))
                .position(x: -220 + (g.size.width + 440) * across, y: g.size.height / 2)
        }
    }

    /// Where the light gathers: two uneven lobes, the rest of the edge nearly colourless.
    private func gather(turn: Double) -> AngularGradient {
        AngularGradient(stops: [.init(color: .black.opacity(0.12), location: 0), .init(color: .black, location: 0.16),
                                .init(color: .black.opacity(0.9), location: 0.28), .init(color: .black.opacity(0.1), location: 0.44),
                                .init(color: .black.opacity(0.65), location: 0.66), .init(color: .black.opacity(0.12), location: 0.82),
                                .init(color: .black.opacity(0.12), location: 1)],
                        center: .center, angle: .degrees(turn.truncatingRemainder(dividingBy: 360)))
    }

    /// The colours around the ring, each drifting at its own pace so the pattern never repeats exactly.
    private func light(turn: Double) -> AngularGradient {
        let n = Self.colors.count
        var stops = Self.colors.enumerated().map { i, c in
            Gradient.Stop(color: c, location: Double(i) / Double(n) + (i == 0 ? 0 : 0.055 * sin(time * (0.7 + 0.17 * Double(i)) + Double(i) * 1.9)))
        }
        stops.append(.init(color: Self.colors[0], location: 1))
        return AngularGradient(gradient: Gradient(stops: stops), center: .center, angle: .degrees(turn.truncatingRemainder(dividingBy: 360)))
    }
}

/// The pane between the cards: clear, with a faint reflection falling across it from the upper left. The window behind
/// stays in focus here; only the cards are frosted. "Solid" fills it in.
struct PanelBackdrop: View {
    @ObservedObject var ui: PanelState
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        let dark = scheme == .dark, solid = ui.solid || reduceTransparency
        ZStack {
            if solid { Frost(radius: 0) }
            (dark ? Color(white: 0.10) : Color(red: 0.93, green: 0.95, blue: 1)).opacity(solid ? 0.85 : dark ? 0.22 : 0.14)
            LinearGradient(stops: [.init(color: .white.opacity(dark ? 0.16 : 0.42), location: 0), .init(color: .white.opacity(0.05), location: 0.36),
                                   .init(color: .clear, location: 0.6), .init(color: .white.opacity(dark ? 0.07 : 0.2), location: 1)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
        }
        .accessibilityHidden(true)
    }
}

/// Frost over whatever is behind the window.
struct Frost: NSViewRepresentable {
    var radius: CGFloat

    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = .popover
        v.blendingMode = .behindWindow
        v.state = .active
        if radius > 0 {
            let side = radius * 2 + 1
            let mask = NSImage(size: NSSize(width: side, height: side), flipped: false) { r in
                NSColor.black.setFill()
                NSBezierPath(roundedRect: r, xRadius: radius, yRadius: radius).fill()
                return true
            }
            mask.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
            mask.resizingMode = .stretch
            v.maskImage = mask
        }
        return v
    }
    func updateNSView(_ v: NSVisualEffectView, context: Context) {}
}

private struct SolidPanelKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    var solidPanel: Bool {
        get { self[SolidPanelKey.self] }
        set { self[SolidPanelKey.self] = newValue }
    }
}

/// A frosted card floating on the pane: milky fill, a bright edge lit from the upper left, and, for a provider, its
/// colour glowing softly through the frost behind its mark.
struct GlassCard: ViewModifier {
    var radius: CGFloat = 13
    var bloom: Color? = nil
    @Environment(\.colorScheme) private var scheme
    @Environment(\.solidPanel) private var solid

    func body(content: Content) -> some View {
        let dark = scheme == .dark, shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content.background {
            ZStack {
                Frost(radius: radius).opacity(dark ? 0.85 : 0.8)
                shape.fill(dark ? Color(red: 0.09, green: 0.10, blue: 0.15).opacity(solid ? 0.75 : 0.36) : Color.white.opacity(solid ? 0.85 : 0.34))
                if let bloom {
                    GeometryReader { g in
                        ZStack {
                            RadialGradient(colors: [bloom.opacity(dark ? 0.42 : 0.36), bloom.opacity(0)], center: UnitPoint(x: 0.04, y: 0), startRadius: 0, endRadius: 130)
                            RadialGradient(colors: [bloom.opacity(dark ? 0.20 : 0.18), bloom.opacity(0)], center: UnitPoint(x: 1, y: 1), startRadius: 0, endRadius: 150)
                        }
                        .hueRotation(.degrees(0)).frame(width: g.size.width, height: g.size.height)
                    }
                }
                shape.strokeBorder(LinearGradient(stops: [.init(color: .white.opacity(dark ? 0.5 : 1), location: 0), .init(color: .white.opacity(dark ? 0.08 : 0.35), location: 0.45),
                                                          .init(color: .white.opacity(dark ? 0.25 : 0.8), location: 1)],
                                                  startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1)
            }
            .clipShape(shape)
        }
    }
}

extension View {
    func glassCard(radius: CGFloat = 13, bloom: Color? = nil) -> some View { modifier(GlassCard(radius: radius, bloom: bloom)) }
}
