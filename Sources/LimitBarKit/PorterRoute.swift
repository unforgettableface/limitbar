import Foundation

/// Roomies web providers that accept a narrow local reconnect handoff from Porter.
public enum PorterWebVendor: String, CaseIterable, Codable, Sendable {
    case muse
    case devin
    case cursor
    case openrouter
    case grokbot
    case geminiapp
    case duet
}

/// Deliberately narrow local handoff. A link can open a native sign-in window; it cannot
/// convey credentials, mark a provider signed in, change an account, or grant access.
public enum PorterRoute: Equatable, Sendable {
    case reconnect(PorterWebVendor)

    public static let reconnectMuse: PorterRoute = .reconnect(.muse)

    public static func parse(_ url: URL) -> PorterRoute? {
        guard let c = URLComponents(url: url, resolvingAgainstBaseURL: false),
              c.scheme == "roomies-porter", c.host == "reconnect",
              c.user == nil, c.password == nil,
              c.port == nil, c.query == nil, c.fragment == nil else { return nil }
        for vendor in PorterWebVendor.allCases where c.percentEncodedPath == "/\(vendor.rawValue)" {
            return .reconnect(vendor)
        }
        return nil
    }
}
