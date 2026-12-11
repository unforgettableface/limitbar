/// How the Mac menu bar panel opens and closes. Only a click opens it, and a click while it shows always
/// closes it, whatever opened it, so the button never needs a second click.
public enum MenuPanelPolicy {
    public enum Action: Equatable, Sendable { case open, close }

    /// Hover never opens the panel: the item's width changes as readings arrive, which fires a hover
    /// under a resting pointer and opened the panel by itself.
    public static let opensOnHover = false

    public static func click(panelVisible: Bool) -> Action { panelVisible ? .close : .open }
}
