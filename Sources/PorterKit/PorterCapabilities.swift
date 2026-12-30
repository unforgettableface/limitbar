import Foundation
import LimitBarKit

public struct DeviceAuthSpec: Codable, Sendable, Equatable {
    public var initiateURL: String
    public var tokenPollURL: String
    public var verifyURL: String
    public var allowedVerificationOrigins: [String]
    public var keychainService: String
    public var defaultReadOnlyScopes: [String]

    public init(
        initiateURL: String,
        tokenPollURL: String,
        verifyURL: String,
        allowedVerificationOrigins: [String],
        keychainService: String,
        defaultReadOnlyScopes: [String] = ["read:user", "user:email"]
    ) {
        self.initiateURL = initiateURL
        self.tokenPollURL = tokenPollURL
        self.verifyURL = verifyURL
        self.allowedVerificationOrigins = allowedVerificationOrigins
        self.keychainService = keychainService
        self.defaultReadOnlyScopes = defaultReadOnlyScopes
    }
}

public enum PreferredAuthMechanism: Codable, Sendable, Equatable {
    case roomiesReconnect(PorterWebVendor)
    case deviceAuthorization(DeviceAuthSpec)
    case webSurface(loginURL: String)
    case nativeAccessibility
}

public enum ReadbackSpec: Codable, Sendable, Equatable {
    case roomiesCache(vendor: String)
    case authenticatedHTTPJSON(url: String, keychainService: String, expectedField: String)
    case surfaceMarkers(authenticatedAny: [String], signedOutAny: [String])
}

/// Minimal declarative capability entry — NOT a per-provider login script.
/// Declares only origin boundaries, protocol endpoints, OTP sender attribution hints, and readback checks.
public struct ProviderCapability: Codable, Sendable, Equatable {
    public var id: String
    public var displayName: String
    public var allowedOrigins: [String]
    public var authenticatedOrigins: [String]?
    public var preferredMechanism: PreferredAuthMechanism
    public var otpSenderDomains: [String]
    public var otpBrandKeywords: [String]
    public var readbackSpec: ReadbackSpec
    public var allowLocalHTTP: Bool
    public var preferSystemBrowserAutofill: Bool
    public var preferCleanBrowserWindow: Bool

    public init(
        id: String,
        displayName: String,
        allowedOrigins: [String],
        authenticatedOrigins: [String]? = nil,
        preferredMechanism: PreferredAuthMechanism,
        otpSenderDomains: [String] = [],
        otpBrandKeywords: [String] = [],
        readbackSpec: ReadbackSpec,
        allowLocalHTTP: Bool = false,
        preferSystemBrowserAutofill: Bool = false,
        preferCleanBrowserWindow: Bool = false
    ) {
        self.id = id
        self.displayName = displayName
        self.allowedOrigins = allowedOrigins
        self.authenticatedOrigins = authenticatedOrigins
        self.preferredMechanism = preferredMechanism
        self.otpSenderDomains = otpSenderDomains
        self.otpBrandKeywords = otpBrandKeywords
        self.readbackSpec = readbackSpec
        self.allowLocalHTTP = allowLocalHTTP
        self.preferSystemBrowserAutofill = preferSystemBrowserAutofill
        self.preferCleanBrowserWindow = preferCleanBrowserWindow
    }

    public func isOriginAllowed(_ origin: String) -> Bool {
        let norm = Self.normalizeOrigin(origin)
        guard !norm.isEmpty else { return false }
        if allowedOrigins.contains(where: { Self.normalizeOrigin($0) == norm }) {
            return true
        }
        if allowedOrigins.contains("*") {
            return norm.hasPrefix("https://") || (allowLocalHTTP && Self.isLocalHTTP(norm))
        }
        return false
    }

    public static func normalizeOrigin(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        // Reject ASCII control chars, backslashes, and quotes to prevent injection.
        if trimmed.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7F || $0 == "\\" || $0 == "\"" }) {
            return ""
        }
        guard let comp = URLComponents(string: trimmed),
              comp.user == nil, comp.password == nil,
              let scheme = comp.scheme?.lowercased(),
              (scheme == "https" || scheme == "http"),
              let host = comp.host?.lowercased(), !host.isEmpty else { return "" }
        if let port = comp.port,
           !((scheme == "https" && port == 443) || (scheme == "http" && port == 80)) {
            return "\(scheme)://\(host):\(port)"
        }
        return "\(scheme)://\(host)"
    }

    public static func isLocalHTTP(_ origin: String) -> Bool {
        guard let url = URL(string: origin), url.scheme?.lowercased() == "http", let host = url.host?.lowercased() else {
            return false
        }
        return host == "127.0.0.1" || host == "localhost" || host.hasPrefix("192.168.") || host.hasPrefix("10.")
    }
}

public enum ProviderCapabilityRegistry {
    public static let builtIn: [ProviderCapability] = [
        ProviderCapability(
            id: "roomies.muse",
            displayName: "Roomies / Muse",
            allowedOrigins: ["https://muse.ai"],
            preferredMechanism: .roomiesReconnect(.muse),
            otpSenderDomains: ["muse.ai"],
            otpBrandKeywords: ["muse"],
            readbackSpec: .roomiesCache(vendor: "muse")
        ),
        ProviderCapability(
            id: "roomies.devin",
            displayName: "Roomies / Devin",
            allowedOrigins: ["https://app.devin.ai"],
            preferredMechanism: .roomiesReconnect(.devin),
            otpSenderDomains: ["devin.ai", "cognition.ai"],
            otpBrandKeywords: ["devin"],
            readbackSpec: .roomiesCache(vendor: "devin")
        ),
        ProviderCapability(
            id: "roomies.cursor",
            displayName: "Roomies / Cursor",
            allowedOrigins: ["https://cursor.com", "https://authenticator.cursor.sh"],
            preferredMechanism: .roomiesReconnect(.cursor),
            otpSenderDomains: ["cursor.com", "cursor.sh"],
            otpBrandKeywords: ["cursor"],
            readbackSpec: .roomiesCache(vendor: "cursor")
        ),
        ProviderCapability(
            id: "roomies.openrouter",
            displayName: "Roomies / OpenRouter",
            allowedOrigins: ["https://openrouter.ai"],
            preferredMechanism: .roomiesReconnect(.openrouter),
            otpSenderDomains: ["openrouter.ai"],
            otpBrandKeywords: ["openrouter"],
            readbackSpec: .roomiesCache(vendor: "openrouter")
        ),
        ProviderCapability(
            id: "roomies.grokbot",
            displayName: "Roomies / Grok Bot",
            allowedOrigins: ["https://grok.com", "https://accounts.x.ai"],
            preferredMechanism: .roomiesReconnect(.grokbot),
            otpSenderDomains: ["x.ai", "grok.com"],
            otpBrandKeywords: ["grok", "xai"],
            readbackSpec: .roomiesCache(vendor: "grokbot")
        ),
        ProviderCapability(
            id: "roomies.geminiapp",
            displayName: "Roomies / Gemini App",
            allowedOrigins: ["https://gemini.google.com", "https://accounts.google.com"],
            preferredMechanism: .roomiesReconnect(.geminiapp),
            otpSenderDomains: ["google.com"],
            otpBrandKeywords: ["google"],
            readbackSpec: .roomiesCache(vendor: "geminiapp")
        ),
        ProviderCapability(
            id: "roomies.duet",
            displayName: "Roomies / Claude Duet",
            allowedOrigins: ["https://claude.ai"],
            preferredMechanism: .roomiesReconnect(.duet),
            otpSenderDomains: ["anthropic.com", "claude.ai"],
            otpBrandKeywords: ["claude", "anthropic"],
            readbackSpec: .roomiesCache(vendor: "duet")
        ),
        ProviderCapability(
            id: "publicpaper",
            displayName: "Public Paper",
            allowedOrigins: ["https://publicpaper.org", "https://github.com"],
            preferredMechanism: .deviceAuthorization(DeviceAuthSpec(
                initiateURL: "https://publicpaper.org/api/auth/device",
                tokenPollURL: "https://publicpaper.org/api/auth/device/token",
                verifyURL: "https://publicpaper.org/api/me/tokens",
                allowedVerificationOrigins: ["https://github.com"],
                keychainService: "local.porter.vault.publicpaper.org",
                defaultReadOnlyScopes: ["read:user", "user:email"]
            )),
            otpSenderDomains: ["github.com"],
            otpBrandKeywords: ["github", "public paper"],
            readbackSpec: .authenticatedHTTPJSON(
                url: "https://publicpaper.org/api/me/tokens",
                keychainService: "local.porter.vault.publicpaper.org",
                expectedField: "tokens"
            )
        ),
        ProviderCapability(
            id: "vercel",
            displayName: "Vercel",
            allowedOrigins: ["https://vercel.com"],
            preferredMechanism: .webSurface(loginURL: "https://vercel.com/login"),
            otpSenderDomains: ["vercel.com"],
            otpBrandKeywords: ["vercel"],
            readbackSpec: .surfaceMarkers(
                authenticatedAny: ["dashboard", "overview", "projects", "account settings", "add new", "deployments", "domains", "integrations", "activity"],
                signedOutAny: ["log in to vercel", "continue with email", "enter verification code", "security code"]
            ),
            preferCleanBrowserWindow: true
        ),
        ProviderCapability(
            id: "ring",
            displayName: "Ring",
            allowedOrigins: ["https://ring.com", "https://account.ring.com", "https://oauth.ring.com"],
            authenticatedOrigins: ["https://ring.com", "https://account.ring.com"],
            preferredMechanism: .webSurface(loginURL: "https://ring.com/users/sign_in"),
            otpSenderDomains: ["ring.com", "amazon.com"],
            otpBrandKeywords: ["ring"],
            readbackSpec: .surfaceMarkers(
                authenticatedAny: ["control center", "dashboard", "account dashboard", "devices", "account settings", "sign out", "selected ring location"],
                signedOutAny: ["please log in", "sign in", "verification code", "two-step verification"]
            ),
            preferSystemBrowserAutofill: true
        ),
        ProviderCapability(
            id: "github",
            displayName: "GitHub",
            allowedOrigins: ["https://github.com"],
            preferredMechanism: .webSurface(loginURL: "https://github.com/login"),
            otpSenderDomains: ["github.com"],
            otpBrandKeywords: ["github"],
            readbackSpec: .surfaceMarkers(
                authenticatedAny: ["dashboard", "top repositories", "sign out", "your profile"],
                signedOutAny: ["sign in to github", "device activation", "two-factor authentication"]
            )
        ),
        ProviderCapability(
            id: "google.takeout",
            displayName: "Google Takeout",
            allowedOrigins: [
                "https://takeout.google.com",
                "https://accounts.google.com",
                "https://myaccount.google.com",
                "https://g.co",
            ],
            preferredMechanism: .webSurface(loginURL: "https://takeout.google.com/settings/takeout/downloads"),
            otpSenderDomains: ["google.com", "accounts.google.com"],
            otpBrandKeywords: ["google"],
            readbackSpec: .surfaceMarkers(
                authenticatedAny: [
                    "manage exports",
                    "your exports",
                    "export summary",
                    "downloadable zips",
                    "download part 1 of",
                    "available until",
                ],
                signedOutAny: [
                    "verify it's you",
                    "verify it’s you",
                    "to continue, first verify",
                    "choose an account",
                    "enter your password",
                    "2-step verification",
                    "choose how you want to sign in",
                    "account recovery",
                    "sign in",
                ]
            ),
            preferSystemBrowserAutofill: true
        ),
    ]

    public static func resolve(destination: String, appBundleID: String? = nil) -> ProviderCapability {
        let trimmed = destination.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.lowercased()
        let normalizedOrigin = ProviderCapability.normalizeOrigin(trimmed)

        if appBundleID == "io.github.dancik.limitbar" || lower.hasPrefix("roomies.") || lower.hasPrefix("roomies:") {
            let suffix = lower
                .replacingOccurrences(of: "roomies.", with: "")
                .replacingOccurrences(of: "roomies:", with: "")
            if let cap = builtIn.first(where: { $0.id == "roomies.\(suffix)" }) {
                return cap
            }
            if !normalizedOrigin.isEmpty,
               let cap = builtIn.first(where: { $0.id.hasPrefix("roomies.") && $0.isOriginAllowed(normalizedOrigin) }) {
                return cap
            }
        }

        if let byID = builtIn.first(where: { $0.id == lower }) {
            return byID
        }
        if !normalizedOrigin.isEmpty {
            // Prefer exact primary-origin match before secondary allowed origins (e.g. accounts.google.com).
            if let byPrimary = builtIn.first(where: {
                !$0.id.hasPrefix("roomies.")
                    && ($0.allowedOrigins.first.map(ProviderCapability.normalizeOrigin) == normalizedOrigin)
            }) {
                return byPrimary
            }
            if let byOrigin = builtIn.first(where: { !$0.id.hasPrefix("roomies.") && $0.isOriginAllowed(normalizedOrigin) }) {
                return byOrigin
            }
        }

        // Generic challenge-driven fallback for valid HTTPS (or explicit local HTTP) origins only.
        if !normalizedOrigin.isEmpty {
            let isTrustedScheme = normalizedOrigin.hasPrefix("https://") || ProviderCapability.isLocalHTTP(normalizedOrigin)
            if isTrustedScheme, let comp = URLComponents(string: trimmed), let cleanURL = comp.url?.absoluteString {
                let host = comp.host?.lowercased() ?? "unknown"
                let brand = host.split(separator: ".").dropLast().last.map(String.init) ?? host
                return ProviderCapability(
                    id: "generic.\(host)",
                    displayName: host,
                    allowedOrigins: [normalizedOrigin],
                    preferredMechanism: .webSurface(loginURL: cleanURL),
                    otpSenderDomains: [host],
                    otpBrandKeywords: [brand],
                    readbackSpec: .surfaceMarkers(
                        authenticatedAny: ["dashboard", "settings", "sign out", "log out", "account"],
                        signedOutAny: ["sign in", "log in", "enter code", "verification code"]
                    ),
                    allowLocalHTTP: ProviderCapability.isLocalHTTP(normalizedOrigin)
                )
            }
            // Non-HTTPS non-local origin (e.g. http://evil.example) -> fail closed with empty allowedOrigins.
            return ProviderCapability(
                id: "untrusted",
                displayName: "Untrusted Destination",
                allowedOrigins: [],
                preferredMechanism: .webSurface(loginURL: ""),
                readbackSpec: .surfaceMarkers(authenticatedAny: [], signedOutAny: [])
            )
        }

        // Reject malformed or non-HTTP(S) URL schemes (e.g. file://, javascript:, or quote/newline injections).
        if trimmed.contains("://") || trimmed.hasPrefix("javascript:") || trimmed.hasPrefix("data:") || trimmed.contains("\"") || trimmed.contains("\\") || trimmed.unicodeScalars.contains(where: { $0.value < 0x20 }) {
            return ProviderCapability(
                id: "untrusted",
                displayName: "Untrusted Destination",
                allowedOrigins: [],
                preferredMechanism: .webSurface(loginURL: ""),
                readbackSpec: .surfaceMarkers(authenticatedAny: [], signedOutAny: [])
            )
        }

        return ProviderCapability(
            id: "generic.native",
            displayName: appBundleID ?? "Native Application",
            allowedOrigins: ["*"],
            preferredMechanism: .nativeAccessibility,
            otpSenderDomains: [],
            otpBrandKeywords: [],
            readbackSpec: .surfaceMarkers(
                authenticatedAny: ["settings", "sign out", "log out", "account"],
                signedOutAny: ["sign in", "log in", "enter code"]
            )
        )
    }
}
