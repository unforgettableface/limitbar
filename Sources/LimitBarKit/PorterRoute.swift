import Foundation

/// Deliberately narrow local handoff. A link can open a native sign-in window; it cannot
/// convey credentials, mark a provider signed in, change an account, or grant access.
public enum PorterRoute: Equatable, Sendable {
    case reconnectMuse

    public static func parse(_ url: URL) -> PorterRoute? {
        guard let c = URLComponents(url: url, resolvingAgainstBaseURL: false),
              c.scheme == "roomies-porter", c.host == "reconnect",
              c.percentEncodedPath == "/muse", c.user == nil, c.password == nil,
              c.port == nil, c.query == nil, c.fragment == nil else { return nil }
        return .reconnectMuse
    }
}
