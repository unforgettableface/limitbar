import Foundation

/// How the Mac menu bar panel opens and closes. Only a click opens it, and a click while it shows always
/// closes it, whatever opened it, so the button never needs a second click.
public enum MenuPanelPolicy {
    public enum Action: Equatable, Sendable { case open, close }

    /// Hover never opens the panel: the item's width changes as readings arrive, which fires a hover
    /// under a resting pointer and opened the panel by itself.
    public static let opensOnHover = false

    public static func click(panelVisible: Bool) -> Action { panelVisible ? .close : .open }
}

/// Pure scheduling policy for the Mac menu-bar panel's periodic countdown timer and optional Rainbow edge rim.
/// Shared between the Mac views and portable unit tests so closed-panel and Reduce Motion guarantees stay exact.
public enum PanelAnimationPolicy {
    public enum EdgeRimMode: Equatable, Sendable {
        case hidden
        case staticRim
        case animatedProMotion
    }

    public static let rimDegreesPerSecond: Double = 22.0

    /// The 30-second countdown refresh only runs while the panel is visible.
    public static func runsPeriodicCountdown(panelVisible: Bool) -> Bool {
        panelVisible
    }

    /// Optional Rainbow edge rim mode: hidden when closed or disabled, static under Reduce Motion,
    /// and display-rate animated only when open, opted in, and Reduce Motion is off.
    public static func edgeRimMode(panelVisible: Bool, edgeGlow: Bool, reduceMotion: Bool) -> EdgeRimMode {
        guard panelVisible && edgeGlow else { return .hidden }
        return reduceMotion ? .staticRim : .animatedProMotion
    }

    public static func rimAngle(at date: Date) -> Double {
        let raw = (date.timeIntervalSinceReferenceDate * rimDegreesPerSecond).truncatingRemainder(dividingBy: 360)
        return raw < 0 ? raw + 360 : raw
    }
}
