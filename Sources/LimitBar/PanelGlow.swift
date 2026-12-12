import AppKit
import SwiftUI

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

private struct SolidPanelKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    var solidPanel: Bool {
        get { self[SolidPanelKey.self] }
        set { self[SolidPanelKey.self] = newValue }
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
        let solid = ui.solid || reduceTransparency
        Group {
            if solid {
                dark ? PanelSurface.solidDark : PanelSurface.solidLight
            } else {
                // Subtle adaptive legibility veil on top of the native macOS glass pass.
                (dark ? Color(red: 0.06, green: 0.07, blue: 0.10) : Color(red: 0.96, green: 0.97, blue: 0.99))
                    .opacity(dark ? 0.26 : 0.28)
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
        let solid = ui.solid || reduceTransparency
        let shape = RoundedRectangle(cornerRadius: PanelSurface.cornerRadius, style: .continuous)
        ZStack {
            if solid {
                shape.strokeBorder(dark ? Color.white.opacity(0.11) : Color.black.opacity(0.10), lineWidth: 0.5)
            } else {
                // Outer hairline anchors Light glass on pure white backgrounds and Dark glass on dark ones.
                shape.strokeBorder(dark ? Color.black.opacity(0.28) : Color.black.opacity(0.10), lineWidth: 0.5)
                // Asymmetric diagonal optical rim (brightest at top-leading & bottom-trailing).
                shape.inset(by: 0.5).strokeBorder(
                    LinearGradient(
                        stops: [
                            .init(color: .white.opacity(dark ? 0.30 : 0.65), location: 0),
                            .init(color: .white.opacity(dark ? 0.09 : 0.22), location: 0.45),
                            .init(color: .white.opacity(dark ? 0.18 : 0.42), location: 1),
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

/// Opt-in fine, low-opacity pearlescent rim glow around the panel perimeter.
/// OFF by default and separate from Glass/Solid. Never runs timers when closed or under Reduce Motion,
/// and uses zero Gaussian blur filters so open-panel CPU stays negligible.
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
        if ui.edgeGlow && ui.visible {
            if reduceMotion {
                EdgeGlowRim(angle: 0, dark: scheme == .dark)
            } else {
                TimelineView(.animation(minimumInterval: 1.0 / 6.0)) { ctx in
                    let angle = (ctx.date.timeIntervalSinceReferenceDate * 6.0).truncatingRemainder(dividingBy: 360)
                    EdgeGlowRim(angle: angle, dark: scheme == .dark)
                }
            }
        }
    }
}

/// Pure stroke-only fine rim (1.0 pt edge + 2.5 pt whisper-soft inner wash, clipped to the panel curve).
/// Encodes the uneven two-lobe falloff directly in gradient alpha stops so no offscreen mask pass is needed.
struct EdgeGlowRim: View {
    var angle: Double
    var dark: Bool

    private func spectrum(scale: Double) -> AngularGradient {
        AngularGradient(
            stops: [
                .init(color: Color(red: 0.94, green: 0.72, blue: 0.48).opacity(0.18 * scale), location: 0.00),
                .init(color: Color(red: 0.88, green: 0.56, blue: 0.68).opacity(1.00 * scale), location: 0.16),
                .init(color: Color(red: 0.58, green: 0.68, blue: 0.96).opacity(0.28 * scale), location: 0.36),
                .init(color: Color(red: 0.50, green: 0.82, blue: 0.86).opacity(0.15 * scale), location: 0.50),
                .init(color: Color(red: 0.64, green: 0.86, blue: 0.72).opacity(0.75 * scale), location: 0.68),
                .init(color: Color(red: 0.94, green: 0.72, blue: 0.48).opacity(0.20 * scale), location: 0.86),
                .init(color: Color(red: 0.94, green: 0.72, blue: 0.48).opacity(0.18 * scale), location: 1.00),
            ],
            center: .center,
            angle: .degrees(angle)
        )
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: PanelSurface.cornerRadius, style: .continuous)
        ZStack {
            shape.strokeBorder(spectrum(scale: dark ? 0.14 : 0.11), lineWidth: 2.5)
            shape.strokeBorder(spectrum(scale: dark ? 0.40 : 0.34), lineWidth: 1.0)
        }
        .clipShape(shape)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Quiet legibility well for grouped sections on top of the unified panel surface.
/// Uses concentric 10 pt corners and avoids per-card NSVisualEffectViews or radial color blobs.
struct PanelCard: ViewModifier {
    var radius: CGFloat = PanelSurface.cardRadius
    @Environment(\.colorScheme) private var scheme
    @Environment(\.solidPanel) private var solid
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
        let dark = scheme == .dark
        let opaque = solid || reduceTransparency
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)

        content.background {
            if opaque {
                shape
                    .fill(dark ? Color(red: 0.16, green: 0.17, blue: 0.20) : Color.white)
                    .overlay(
                        shape.strokeBorder(
                            dark ? Color.white.opacity(0.08) : Color.black.opacity(0.07),
                            lineWidth: 0.5
                        )
                    )
                    .shadow(color: dark ? .clear : Color.black.opacity(0.03), radius: 1.5, y: 0.5)
            } else {
                shape
                    .fill(dark ? Color.white.opacity(0.07) : Color.white.opacity(0.56))
                    .overlay {
                        if dark {
                            shape.strokeBorder(
                                LinearGradient(
                                    colors: [Color.white.opacity(0.15), Color.white.opacity(0.05)],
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
                                        colors: [Color.white.opacity(0.65), Color.white.opacity(0.12)],
                                        startPoint: .top,
                                        endPoint: .bottom
                                    ),
                                    lineWidth: 0.5
                                )
                            }
                        }
                    }
                    .shadow(color: dark ? .clear : Color.black.opacity(0.035), radius: 2, y: 1)
            }
        }
    }
}

extension View {
    func panelCard(radius: CGFloat = PanelSurface.cardRadius) -> some View {
        modifier(PanelCard(radius: radius))
    }
}
