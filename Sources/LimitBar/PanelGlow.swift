import AppKit
import LimitBarKit
import QuartzCore
import SwiftUI

#if DEBUG
final class PanelPacingProbe {
    static let shared = PanelPacingProbe()
    var recording = false
    var openTimestamps: [Double] = []
    var closedFrames = 0

    func recordFrame(visible: Bool) {
        guard recording else { return }
        if visible {
            openTimestamps.append(CACurrentMediaTime())
        } else {
            closedFrames += 1
        }
    }

    func reset() {
        openTimestamps.removeAll(keepingCapacity: true)
        closedFrames = 0
    }
}
#endif

/// Concentric geometry and surface styling for the Mac menu-bar panel.
/// Outer radius (20) minus outer padding (10) equals inner card radius (10);
/// segmented track (10) minus track inset (3) equals active pill radius (7).
enum PanelSurface {
    static let width: CGFloat = 336
    static let cornerRadius: CGFloat = 20
    static let outerPadding: CGFloat = 10
    static let cardRadius: CGFloat = 10
    static let cardSpacing: CGFloat = 6

    /// Solid fallback surface colours (also used automatically under Reduce Transparency).
    static let solidDark = Color(red: 0.11, green: 0.12, blue: 0.14)
    static let solidLight = Color(red: 0.953, green: 0.957, blue: 0.969)
}

private struct PanelLookKey: EnvironmentKey { static let defaultValue: PanelState.Look = .glass }
extension EnvironmentValues {
    var panelLook: PanelState.Look {
        get { self[PanelLookKey.self] }
        set { self[PanelLookKey.self] = newValue }
    }
}

/// Uniform legibility veil over the native NSGlassEffectView (or opaque fill in Solid / Reduce Transparency).
/// Keeps typography sharp and legible over plain and busy backgrounds without diagonal glare streaks.
struct PanelBackdrop: View {
    @ObservedObject var ui: PanelState
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        let dark = scheme == .dark
        let effectiveLook: PanelState.Look = reduceTransparency ? .solid : ui.look
        Group {
            switch effectiveLook {
            case .solid:
                dark ? PanelSurface.solidDark : PanelSurface.solidLight
            case .glass:
                (dark ? Color(red: 0.05, green: 0.06, blue: 0.09) : Color(red: 0.97, green: 0.98, blue: 1.0))
                    .opacity(0.08)
            case .clear:
                (dark ? Color.black : Color.white)
                    .opacity(dark ? 0.03 : 0.04)
            }
        }
        .accessibilityHidden(true)
    }
}

/// Crisp, understated perimeter rim inspired by optical glass edge highlights:
/// a razor-thin diagonal specular stroke paired with a hairline outer definition so the
/// panel edge reads cleanly over both bright white and dark backgrounds.
struct PanelRim: View {
    @ObservedObject var ui: PanelState
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        let dark = scheme == .dark
        let effectiveLook: PanelState.Look = reduceTransparency ? .solid : ui.look
        let shape = RoundedRectangle(cornerRadius: PanelSurface.cornerRadius, style: .continuous)
        ZStack {
            if effectiveLook == .solid {
                shape.strokeBorder(dark ? Color.white.opacity(0.11) : Color.black.opacity(0.10), lineWidth: 0.5)
            } else {
                // Outer hairline anchors Light glass on pure white backgrounds and Dark glass on dark ones.
                shape.strokeBorder(dark ? Color.black.opacity(0.28) : Color.black.opacity(0.10), lineWidth: 0.5)
                // Asymmetric diagonal optical rim (brightest at top-leading & bottom-trailing).
                shape.inset(by: 0.5).strokeBorder(
                    LinearGradient(
                        stops: [
                            .init(color: .white.opacity(dark ? 0.34 : 0.70), location: 0),
                            .init(color: .white.opacity(dark ? 0.10 : 0.24), location: 0.45),
                            .init(color: .white.opacity(dark ? 0.20 : 0.46), location: 1),
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 0.75
                )
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Opt-in jewel-fine prismatic rainbow rim around the panel perimeter.
/// OFF by default and separate from Clear/Glass/Solid. Never runs timers when closed or under Reduce Motion,
/// and uses zero Gaussian blur filters so open-panel CPU stays low.
struct OptionalEdgeGlow: View {
    @ObservedObject var ui: PanelState
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var envReduceMotion

    private var reduceMotion: Bool {
        #if DEBUG
        if CommandLine.arguments.contains("--fixture-ignore-reduce-motion") { return false }
        if CommandLine.arguments.contains("--fixture-reduce-motion") { return true }
        #endif
        return envReduceMotion || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    var body: some View {
        switch PanelAnimationPolicy.edgeRimMode(panelVisible: ui.visible, edgeGlow: ui.edgeGlow, reduceMotion: reduceMotion) {
        case .hidden:
            EmptyView()
        case .staticRim:
            EdgeGlowRim(angle: 18, dark: scheme == .dark)
        case .animatedProMotion:
            TimelineView(.animation) { ctx in
                #if DEBUG
                let _ = PanelPacingProbe.shared.recordFrame(visible: ui.visible)
                #endif
                EdgeGlowRim(angle: PanelAnimationPolicy.rimAngle(at: ctx.date), dark: scheme == .dark)
            }
        }
    }
}

/// Multi-stroke feathered prismatic rim clipped strictly inside the panel's 20 pt curve (zero Gaussian blur passes).
struct EdgeGlowRim: View {
    var angle: Double
    var dark: Bool

    private static let prism: [Color] = [
        Color(red: 1.00, green: 0.38, blue: 0.54), // coral rose
        Color(red: 0.72, green: 0.42, blue: 1.00), // violet
        Color(red: 0.22, green: 0.74, blue: 0.98), // sky cyan
        Color(red: 0.20, green: 0.86, blue: 0.62), // emerald mint
        Color(red: 0.98, green: 0.76, blue: 0.18), // amber gold
        Color(red: 1.00, green: 0.52, blue: 0.32), // tangerine
        Color(red: 1.00, green: 0.38, blue: 0.54), // loop seamlessly
    ]

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: PanelSurface.cornerRadius, style: .continuous)
        let spectrum = AngularGradient(colors: Self.prism, center: .center, angle: .degrees(angle))
        ZStack {
            shape.strokeBorder(spectrum, lineWidth: 6.0).opacity(dark ? 0.10 : 0.08)
            shape.strokeBorder(spectrum, lineWidth: 3.0).opacity(dark ? 0.28 : 0.24)
            shape.strokeBorder(spectrum, lineWidth: 1.5).opacity(dark ? 0.85 : 0.78)
        }
        .drawingGroup()
        .clipShape(shape)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Quiet legibility well for grouped sections on top of the unified panel surface.
/// Uses concentric 10 pt corners and adapts seamlessly across Clear, Glass, and Solid looks.
struct PanelCard: ViewModifier {
    var radius: CGFloat = PanelSurface.cardRadius
    @Environment(\.colorScheme) private var scheme
    @Environment(\.panelLook) private var look
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
        let dark = scheme == .dark
        let effectiveLook: PanelState.Look = reduceTransparency ? .solid : look
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)

        content.background {
            switch effectiveLook {
            case .solid:
                shape
                    .fill(dark ? Color(red: 0.16, green: 0.17, blue: 0.20) : Color.white)
                    .overlay(
                        shape.strokeBorder(
                            dark ? Color.white.opacity(0.08) : Color.black.opacity(0.07),
                            lineWidth: 0.5
                        )
                    )
                    .shadow(color: dark ? .clear : Color.black.opacity(0.03), radius: 1.5, y: 0.5)
            case .glass:
                shape
                    .fill(dark ? Color.white.opacity(0.045) : Color.white.opacity(0.32))
                    .overlay {
                        if dark {
                            shape.strokeBorder(
                                LinearGradient(
                                    colors: [Color.white.opacity(0.18), Color.white.opacity(0.05)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ),
                                lineWidth: 0.5
                            )
                        } else {
                            ZStack {
                                shape.strokeBorder(Color.black.opacity(0.05), lineWidth: 0.5)
                                shape.inset(by: 0.5).strokeBorder(
                                    LinearGradient(
                                        colors: [Color.white.opacity(0.70), Color.white.opacity(0.14)],
                                        startPoint: .top,
                                        endPoint: .bottom
                                    ),
                                    lineWidth: 0.5
                                )
                            }
                        }
                    }
                    .shadow(color: dark ? .clear : Color.black.opacity(0.03), radius: 2, y: 1)
            case .clear:
                shape
                    .fill(dark ? Color.black.opacity(0.16) : Color.white.opacity(0.16))
                    .overlay {
                        if dark {
                            shape.strokeBorder(
                                LinearGradient(
                                    colors: [Color.white.opacity(0.22), Color.white.opacity(0.08)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ),
                                lineWidth: 0.5
                            )
                        } else {
                            ZStack {
                                shape.strokeBorder(Color.black.opacity(0.06), lineWidth: 0.5)
                                shape.inset(by: 0.5).strokeBorder(
                                    LinearGradient(
                                        colors: [Color.white.opacity(0.55), Color.white.opacity(0.20)],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    ),
                                    lineWidth: 0.5
                                )
                            }
                        }
                    }
            }
        }
    }
}

extension View {
    func panelCard(radius: CGFloat = PanelSurface.cardRadius) -> some View {
        modifier(PanelCard(radius: radius))
    }
}
