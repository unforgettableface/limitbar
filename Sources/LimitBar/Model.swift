import Foundation

enum Vendor: String, CaseIterable, Codable {
    case claude, gemini, codex, grok
    // Prioritized CLI providers: GitHub Copilot (`gh`), Kiro (`kiro-cli`), and Amp (`amp`).
    case copilot, kiro, amp
    // Web providers (this fork): read from the vendor's own site in an isolated web session, see Web.swift.
    case grokBot = "grokbot"
    case cursor
    case openRouter = "openrouter"
    case muse, devin
    // The consumer Gemini app's own quota (gemini.google.com → Settings → Usage limits). Independent of `gemini`,
    // which is the Antigravity CLI quota: the two are never combined.
    case geminiApp = "geminiapp"
    // Not a quota of its own: mirrors Claude's plan limits, which Claude Duet shares (docs/web-providers.md).
    case duet
    // Catalog-only: no verified, account-free usage source is available. Never probe the app or its account.
    case hark

    enum Kind { case cli, web, shared, accountFree }
    var kind: Kind {
        switch self {
        case .claude, .gemini, .codex, .grok, .copilot, .kiro, .amp: return .cli
        case .grokBot, .cursor, .openRouter, .muse, .devin, .geminiApp: return .web
        case .duet: return .shared
        case .hark: return .accountFree
        }
    }
    static var cliCases: [Vendor] { allCases.filter { $0.kind == .cli } }

    var name: String {
        ["claude": "Claude", "gemini": "Antigravity", "codex": "Codex", "grok": "Grok",
         "grokbot": "Grok Bot", "copilot": "Copilot", "kiro": "Kiro", "amp": "Amp",
         "cursor": "Cursor", "openrouter": "OpenRouter",
         "muse": "Muse", "devin": "Devin", "duet": "Claude Duet", "geminiapp": "Gemini", "hark": "Hark"][rawValue]!
    }
    /// The CLI limitbar asks, and what the panel suggests when it is missing or signed out. Web providers have none.
    var cli: String {
        ["claude": "claude", "gemini": "agy", "codex": "codex", "grok": "grok",
         "copilot": "gh", "kiro": "kiro-cli", "amp": "amp"][rawValue] ?? ""
    }
    var product: String {
        ["claude": "Claude Code", "gemini": "Google Antigravity CLI", "codex": "Codex CLI", "grok": "Grok Build",
         "grokbot": "Grok Bot", "copilot": "GitHub Copilot", "kiro": "Kiro CLI", "amp": "Amp CLI",
         "cursor": "Cursor", "openrouter": "OpenRouter multi-model",
         "muse": "muse.ai", "devin": "Devin", "duet": "Claude plan (shared)",
         "geminiapp": "Gemini app subscription", "hark": "Hark assistant"][rawValue]!
    }
    var loginHint: String {
        ["claude": "run `claude`, then /login", "gemini": "run `agy` once and sign in",
         "codex": "run `codex login`", "grok": "run `grok login`",
         "grokbot": "Sign in under Providers",
         "copilot": "run `gh auth login`", "kiro": "run `kiro-cli login`", "amp": "run `amp login`",
         "cursor": "Sign in under Providers", "openrouter": "Sign in under Providers",
         "muse": "Sign in under Providers", "devin": "Sign in under Providers",
         "duet": "sign in to Claude Code", "geminiapp": "Sign in under Providers", "hark": "No verified account-free usage source"][rawValue]!
    }
    /// An SVG in Resources/marks, or an SF Symbol (prefixed "sf:").
    var mark: String {
        ["claude": "claude", "gemini": "gemini", "codex": "openai", "grok": "xai",
         "grokbot": "grokbot", "copilot": "copilot", "kiro": "kiro", "amp": "amp",
         "cursor": "cursor", "openrouter": "openrouter",
         "muse": "muse", "devin": "devin", "duet": "claude",
         "geminiapp": "gemini-app", "hark": "sf:waveform.bubble"][rawValue]!
    }
    /// Muse and Gemini App keep their artwork's own colours; every other mark is tinted as a template.
    var markIsTemplate: Bool { self != .muse && self != .geminiApp }
}

/// Why a vendor shows no numbers. `ok` = the CLI answered.
enum VendorState: String, Codable {
    case ok
    case missing        // CLI not found: hidden from the menu bar, listed in the panel
    case untrusted      // found, but owned by another account or group/world-writable: never run
    case signedOut      // the CLI says nobody is signed in
    case failed         // it ran and did not give limits (timeout, error, changed format)
    case expired        // web providers: the saved session was rejected — sign in again
    case disabled       // turned off under Providers: never fetched, not shown
    case unavailable    // catalog-only: no verified source, not a sign-in or collection failure
}

/// One limit window as the vendor reports it. `used` is percent USED, 0–100.
struct Window: Codable, Equatable {
    var label: String            // "5-hour", "Week", "Weekly credits", …
    var short: String            // "5h" or "w" — the menu bar adds a superscript w for weekly windows
    var used: Double?
    var resetsAt: Date?
    /// The vendor gave only a calendar day for the reset (no time). `resetsAt` is then that day's start in the
    /// vendor's stated zone and is shown as a date, never as a time. nil = a real timestamp.
    var resetDateOnly: Bool? = nil

    /// The reset time has passed since we read it: the old percent is obsolete, not "0 %".
    var resetPassed: Bool {
        guard let r = resetsAt else { return false }
        // A date-only reset has passed only once that whole day is over.
        return (resetDateOnly == true ? r.addingTimeInterval(86400) : r) < Date()
    }
}

/// A balance that is not a quota window: shown as text, with a bar only when the vendor gives the total too.
struct Extra: Codable, Equatable {
    var label: String        // "Additional tokens", "Extra usage balance"
    var value: String        // "9.8B tokens left", "$12.40"
    var used: Double?        // percent used, only with a verified denominator
    var footnote: String?    // "Never expires"
}

struct Snapshot: Codable, Equatable {
    var vendor: Vendor
    var state: VendorState = .ok
    var plan: String = ""         // from the CLI's own answer: "Max", "ChatGPT Plus", "X Premium+"
    var bar: Window?              // the window the menu bar shows for this vendor
    var windows: [Window] = []    // everything shown in the panel, bar window first
    var notes: [String] = []      // e.g. "2 free full resets · next expires Fri 3 Jan"
    var measuredAt: Date?         // when the vendor's numbers were taken (not when we looked)
    var error: String?            // last failure, shown dimmed; previous numbers are kept
    var extras: [Extra]? = nil    // balances outside the quota windows (web providers)
    var resetCredits: [Date]? = nil // expiry of each banked free reset; nil = not reported
    var sharedWith: Vendor? = nil // this entry is another vendor's pool (Claude Duet → Claude, Grok ↔ Grok Bot), not its own
    var billingPoolID: String? = nil // shared billing pool identifier (e.g. "xai-unified")
    var subscriptionRenewalAt: Date? = nil // billing-cycle renewal date when explicitly reported
    var promoExpiresAt: Date? = nil        // promotional / bonus credit expiration when explicitly reported

    /// Any window of this vendor at ≥ 90 % other than the one in the bar → "!" next to the digit.
    var otherHot: Bool {
        windows.contains { $0 != bar && !$0.resetPassed && ($0.used ?? 0) >= 90 }
    }

    /// No credentials, data source, timestamp, or assumed percentage for an unsupported account-free provider.
    static func accountFreeUnavailable(_ v: Vendor) -> Snapshot {
        .status(v, .unavailable, "No verified account-free usage source. Plan, quota, balance and reset are unknown.")
    }

    static func status(_ v: Vendor, _ state: VendorState, _ error: String? = nil) -> Snapshot {
        Snapshot(vendor: v, state: state, error: error)
    }
}

/// A percentage from a CLI is only used when it is a finite number in 0…100.
func percent(_ any: Any?) -> Double? {
    let v: Double?
    switch any {
    case let d as Double: v = d
    case let i as Int: v = Double(i)
    case let n as NSNumber: v = n.doubleValue
    default: v = nil
    }
    guard let x = v, x.isFinite, x >= 0, x <= 100 else { return nil }
    return x
}

/// Bar digit: rounded, but 99.6 % must never read as 100 %.
func percentText(_ v: Double?) -> String {
    guard let v = v else { return "—" }
    let r = v.rounded()
    return String(Int(r >= 100 && v < 100 ? 99 : r))
}
