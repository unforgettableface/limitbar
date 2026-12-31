import AppKit
import LimitBarKit
import WebKit

// Web providers (this fork): muse.ai and Devin have no CLI or public usage API, so their limits are read from
// the vendor's own site the way its settings page reads them.
//
// Security model (see docs/web-providers.md):
// - Each provider has its own persistent, isolated WKWebsiteDataStore (macOS 14 `forIdentifier:`). The user signs
//   in once in a LimitBar window using that store. Nothing is imported from any browser, keychain or other app.
// - LimitBar never sees a cookie or token. The usage request runs inside a hidden web view on the vendor's own
//   origin; the script returns only whitelisted numbers and short labels. Raw responses are never stored or logged.
// - Requests carrying credentials go only to the vendor's first-party origin and refuse redirects.
// - The hidden web view exists only for the duration of one fetch (≤ 30 s), at most every 30 min per provider.

// MARK: - Settings (non-secret, UserDefaults)

enum ProviderSettings {
    private static let d = UserDefaults.standard

    private static func key(_ v: Vendor, _ setting: String, _ account: ProviderAccountID?) -> String {
        "provider.\(v.account(account).storageKey).\(setting)"
    }

    static func removeExtraSettings(_ v: Vendor, account: ProviderAccountID) {
        guard account.slot != nil else { return }
        for field in ["enabled", "bar", "givesResets", "signedIn", "org", "queryID", "actionID", "store"] {
            d.removeObject(forKey: key(v, field, account))
        }
    }
    /// `defaults write … -bool`, `-string YES` and `-key YES` on the command line all count.
    private static func flag(_ k: String, default def: Bool) -> Bool { d.object(forKey: k) == nil ? def : d.bool(forKey: k) }

    /// Active cutoff for Duet promotional credit UI & polling: uses claude.ai's reported `endsAt`
    /// (`2027-01-09T07:59:59Z`, end of Jan 8 PT) when known, falling back to `DuetPromo.fallbackPromoCutoff`.
    static func duetPromoEnd() -> Date {
        Store.duetPromo?.endsAt ?? DuetPromo.fallbackPromoCutoff
    }
    static func duetPromoActive(now: Date = Date()) -> Bool {
        now < duetPromoEnd()
    }

    /// One-time migration when merging the separate `Claude` and `Claude Duet` rows into a single `Claude` provider.
    /// Carries forward enabled + menu bar state if either was previously enabled so existing users keep Claude on.
    static func migrateUnifiedClaudeIfNeeded() {
        let sentinel = "provider.claude.mergedDuetV21"
        guard !d.bool(forKey: sentinel) else { return }
        let claudeWasOn = flag("provider.claude.enabled", default: true)
        let duetWasOn = flag("provider.duet.enabled", default: true)
        let claudeWasBar = flag("provider.claude.bar", default: true)
        let duetWasBar = flag("provider.duet.bar", default: false)
        d.set(claudeWasOn || duetWasOn, forKey: "provider.claude.enabled")
        if !claudeWasOn && duetWasOn {
            d.set(duetWasBar, forKey: "provider.claude.bar")
        } else {
            d.set(claudeWasBar || duetWasBar, forKey: "provider.claude.bar")
        }
        d.set(true, forKey: sentinel)
    }

    /// Fetched and shown at all. CLI and account-free catalog vendors default on; web providers turn on at sign-in.
    /// Claude Duet is merged into Claude and automatically retires once `duetPromoActive()` turns false.
    static func enabled(_ v: Vendor, account: ProviderAccountID? = nil) -> Bool {
        if v == .duet { return enabled(.claude) && duetPromoActive() }
        return flag(key(v, "enabled", account), default: v.kind != .web)
    }
    static func setEnabled(_ v: Vendor, _ on: Bool, account: ProviderAccountID? = nil) {
        let k = v == .duet ? Vendor.claude : v
        d.set(on, forKey: key(k, "enabled", account))
    }

    /// Shown in the menu bar (when enabled). Claude owns the single menu-bar icon; Duet never adds a second one.
    static func inBar(_ v: Vendor, account: ProviderAccountID? = nil) -> Bool {
        if v == .duet { return false }
        return flag(key(v, "bar", account), default: v.kind != .accountFree)
    }
    static func setInBar(_ v: Vendor, _ on: Bool, account: ProviderAccountID? = nil) {
        let k = v == .duet ? Vendor.claude : v
        d.set(on, forKey: key(k, "bar", account))
    }

    private static func resetKeyVendor(_ v: Vendor) -> Vendor { v == .duet ? .claude : v }

    /// Shows an inline `+` button next to this provider on Limits to log a banked reset manually.
    /// Claude, Codex, and Grok Bot default on; any provider can be toggled under Providers.
    static func givesResets(_ v: Vendor, account: ProviderAccountID? = nil) -> Bool {
        guard v.kind != .accountFree else { return false }
        let k = resetKeyVendor(v)
        return flag(key(k, "givesResets", account), default: k == .claude || k == .codex || k == .grokBot)
    }
    static func setGivesResets(_ v: Vendor, _ on: Bool, account: ProviderAccountID? = nil) {
        guard v.kind != .accountFree else { return }
        let k = resetKeyVendor(v)
        d.set(on, forKey: key(k, "givesResets", account))
    }

    /// The user finished the sign-in window at least once since the last sign-out. The site decides whether the
    /// session is still good; this only tells "never signed in" from "expired".
    static func signedIn(_ v: Vendor, account: ProviderAccountID? = nil) -> Bool { d.bool(forKey: key(v, "signedIn", account)) }
    static func setSignedIn(_ v: Vendor, _ on: Bool, account: ProviderAccountID? = nil) { d.set(on, forKey: key(v, "signedIn", account)) }

    /// Optional explicit Devin organization (internal `org-…`/`org_…` ID), for accounts with several:
    /// `defaults write io.github.dancik.limitbar provider.devin.org org_…`. Not a secret.
    /// Gemini web app's persisted UsagePageQuery id (a public build value, changes every Gemini deploy).
    static func geminiQueryID(_ account: ProviderAccountID) -> String? {
        d.string(forKey: key(.geminiApp, "queryID", account)).flatMap(WebParse.validQueryID)
    }
    static func setGeminiQueryID(_ value: String?, _ account: ProviderAccountID) {
        d.set(value, forKey: key(.geminiApp, "queryID", account))
    }
    /// claude.ai organization UUID the Duet page itself uses (learned from its own requests; not a secret).
    static var duetOrg: String? {
        get { d.string(forKey: "provider.duet.org").flatMap { $0.range(of: #"^[0-9a-f-]{36}$"#, options: .regularExpression) != nil ? $0 : nil } }
        set { d.set(newValue, forKey: "provider.duet.org") }
    }
    static func devinOrg(_ account: ProviderAccountID) -> String? {
        let s = d.string(forKey: key(.devin, "org", account))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return s.isEmpty ? nil : s
    }

    /// muse.ai's current subscription action ID: a public build hash from its JavaScript, not a credential.
    static func museActionID(_ account: ProviderAccountID) -> String? {
        d.string(forKey: key(.muse, "actionID", account))
    }
    static func setMuseActionID(_ value: String?, _ account: ProviderAccountID) {
        d.set(value, forKey: key(.muse, "actionID", account))
    }

    /// The identifier of the provider's private web data store; created on first use, dropped at sign-out.
    static func storeID(_ v: Vendor, create: Bool, account: ProviderAccountID? = nil,
                        defaults: UserDefaults = .standard) -> UUID? {
        let k = key(v, "store", account)
        if let s = defaults.string(forKey: k), let u = UUID(uuidString: s) { return u }
        guard create else { return nil }
        let u = UUID()
        defaults.set(u.uuidString, forKey: k)
        return u
    }
    static func dropStoreID(_ v: Vendor, account: ProviderAccountID? = nil) { d.removeObject(forKey: key(v, "store", account)) }
}

// MARK: - Sites

enum Site {
    static func origin(_ v: Vendor) -> URL? {
        switch v {
        case .grokBot: return URL(string: "https://grok.com")
        case .cursor: return URL(string: "https://cursor.com")
        case .openRouter: return URL(string: "https://openrouter.ai")
        case .muse: return URL(string: "https://muse.ai")
        case .devin: return URL(string: "https://app.devin.ai")
        case .duet: return URL(string: "https://claude.ai")      // Duet's promotional credit (claude.ai session)
        case .geminiApp: return URL(string: "https://gemini.google.com")
        default: return nil
        }
    }
    /// Where the sign-in window starts.
    static func signIn(_ v: Vendor) -> URL? {
        switch v {
        case .grokBot: return URL(string: "https://grok.com/dashboard/billing")
        case .cursor: return URL(string: "https://cursor.com/dashboard?tab=usage")
        case .openRouter: return URL(string: "https://openrouter.ai/settings/credits")
        case .muse: return URL(string: "https://muse.ai/?settings_tab=general")
        case .devin: return URL(string: "https://app.devin.ai/")
        case .duet: return URL(string: "https://claude.ai/")
        case .geminiApp: return URL(string: "https://gemini.google.com/usage")
        default: return nil
        }
    }
    /// A light first-party document the hidden web view opens so the script runs on the vendor's origin.
    static func anchor(_ v: Vendor) -> URL? { origin(v)?.appendingPathComponent("robots.txt") }

    static func isFirstParty(_ url: URL?, _ v: Vendor) -> Bool {
        guard let u = url, u.scheme == "https", let o = origin(v) else { return false }
        return u.host?.lowercased() == o.host?.lowercased() && (u.port == nil || u.port == 443)
    }
}

// MARK: - Outcome of one fetch → Snapshot (pure; tests/web.sh drives this through `LimitBar --parse`)

/// What the in-page script returns. `data` holds only whitelisted numbers and labels.
struct Envelope {
    var outcome: String          // ok | signedOut | rateLimited | http | changed | network | timeout | noOrg
    var status: Int?
    var retryAfter: TimeInterval?
    var detail: String?
    var data: [String: Any]
    var actionID: String?

    init(_ o: [String: Any]) {
        outcome = o["outcome"] as? String ?? "changed"
        status = (o["status"] as? NSNumber)?.intValue
        retryAfter = (o["retryAfter"] as? NSNumber)?.doubleValue
        detail = (o["detail"] as? String).map { String($0.prefix(80)) }
        data = o["data"] as? [String: Any] ?? [:]
        actionID = (o["actionID"] as? String).flatMap { $0.range(of: #"^[0-9a-f]{40,128}$"#, options: .regularExpression) != nil ? $0 : nil }
    }
    static func failure(_ outcome: String, _ detail: String? = nil) -> Envelope {
        Envelope(["outcome": outcome, "detail": detail as Any])
    }
}

enum WebParse {
    /// One fetch outcome as a Snapshot, plus how long to wait before asking again after a failure.
    static func snapshot(_ v: Vendor, _ e: Envelope, now: Date = Date()) -> (Snapshot, retryAfter: TimeInterval?) {
        if v.kind == .accountFree { return (.accountFreeUnavailable(v), nil) }
        let site = v == .grokBot ? "Grok Bot" : v == .cursor ? "Cursor" : v == .openRouter ? "OpenRouter"
            : v == .muse ? "muse.ai" : v == .geminiApp ? "Gemini" : "Devin"
        switch e.outcome {
        case "ok":
            let s = v == .grokBot ? grokBot(e.data, now: now)
                : v == .cursor ? cursor(e.data, now: now)
                : v == .openRouter ? openRouter(e.data, now: now)
                : v == .muse ? muse(e.data, now: now)
                : v == .geminiApp ? geminiApp(e.data, now: now)
                : devin(e.data, now: now)
            return (s, nil)
        case "signedOut": return (.status(v, .signedOut), nil)
        case "rateLimited":
            let wait = e.retryAfter.map { min(max($0, 60), 6 * 3600) } ?? 3600
            return (.status(v, .failed, "\(site) is rate limiting — next try in \(Int(wait / 60)) min"), wait)
        case "http": return (.status(v, .failed, "\(site) returned HTTP \(e.status ?? 0)"), nil)
        case "timeout": return (.status(v, .failed, "\(site) timed out"), nil)
        case "network": return (.status(v, .failed, "Couldn't reach \(site)"), nil)
        case "noOrg":
            return (.status(v, .failed, "No Devin organization found — open Usage & Limits once in the sign-in window"), nil)
        default:
            return (.status(v, .failed, "\(site) changed its usage data — Roomies needs an update"), nil)
        }
    }

    /// claude.ai usage → Duet promotional credit. `.none` = the account has no (running) promotion.
    enum PromoRead { case ok(DuetPromo?), signedOut, staleOrg, failed(String, TimeInterval?) }
    static func duetPromo(_ e: Envelope, now: Date = Date()) -> PromoRead {
        switch e.outcome {
        case "ok":
            guard let p = e.data["promo"] as? [String: Any] else {
                return e.data["promo"] is NSNull ? .ok(nil) : .failed("claude.ai changed its usage data — Roomies needs an update", nil)
            }
            if p["started"] as? Bool == false { return .ok(nil) }
            guard let total = nonNegative(p["limit"]), let left = nonNegative(p["remaining"]), total > 0, left <= total + 0.005 else {
                return .failed("claude.ai reported an invalid promotional credit", nil)
            }
            var promo = DuetPromo(left: min(left, total), total: total, resetsAt: isoDate(p["resetsAt"]),
                                  endsAt: isoDate(p["endsAt"]), measuredAt: now)
            if let u = percent(p["utilization"]) { promo.utilization = u }
            return .ok(promo)
        case "signedOut": return .signedOut
        case "noOrg": return e.detail == "stale" ? .staleOrg : .signedOut
        case "rateLimited":
            let wait = e.retryAfter.map { min(max($0, 60), 6 * 3600) } ?? 3600
            return .failed("claude.ai is rate limiting — next try in \(Int(wait / 60)) min", wait)
        case "http": return .failed("claude.ai returned HTTP \(e.status ?? 0)", nil)
        case "timeout": return .failed("claude.ai timed out", nil)
        case "network": return .failed("Couldn't reach claude.ai", nil)
        default: return .failed("claude.ai changed its usage data — Roomies needs an update", nil)
        }
    }
    private static let isoLock = NSLock()
    private static let isoFractionalFormatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
    private static let isoStandardFormatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    static func isoDate(_ any: Any?) -> Date? {
        guard let s = any as? String else { return nil }
        return isoLock.withLock {
            isoFractionalFormatter.date(from: s) ?? isoStandardFormatter.date(from: s)
        }
    }

    /// Gemini app (consumer subscription): `{tier, pools: [{type, used (fraction 0–1), resetsAt (RFC 3339)}]}` —
    /// the normalized form of the usage page's own UsagePageQuery answer (also what a browser-extension bridge
    /// would send, see docs). 5-hour is the headline, the week is a secondary window. Never mixed with `gemini`.
    static func geminiApp(_ d: [String: Any], now: Date) -> Snapshot {
        let changed = Snapshot.status(.geminiApp, .failed, "Gemini changed its usage data — Roomies needs an update")
        guard let pools = d["pools"] as? [[String: Any]] else { return changed }
        func window(_ type: String, _ label: String, _ short: String) -> (Window?, Bool) {
            guard let p = pools.first(where: { ($0["type"] as? String) == type }) else { return (nil, true) }
            guard let f = (p["used"] as? NSNumber)?.doubleValue, f.isFinite, f >= 0, f <= 1.0001 else { return (nil, false) }
            var w = Window(label: label, short: short, used: min(f, 1) * 100, resetsAt: nil)
            if let r = p["resetsAt"] as? String {
                if let t = isoDate(r) { w.resetsAt = t }
                else if r.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil {
                    let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; f.timeZone = TimeZone(identifier: "UTC")
                    w.resetsAt = f.date(from: r); w.resetDateOnly = true       // a day only: never a made-up time
                }
            }
            return (w, true)
        }
        let (five, ok5) = window("GXU_FIVE_HOURLY", "5-hour", "5h")
        let (week, okW) = window("GXU_WEEKLY", "Week", "w")
        guard ok5, okW else { return .status(.geminiApp, .failed, "Gemini reported an invalid usage value") }
        guard five != nil || week != nil else { return changed }
        var s = Snapshot(vendor: .geminiApp, plan: tierName(d["tier"]), bar: five ?? week,
                         windows: [five, week].compactMap { $0 }, measuredAt: now)
        if week == nil { s.notes.append("Weekly limit not reported by Gemini") }
        if five == nil { s.notes.append("5-hour limit not reported by Gemini") }
        // Extra usage (AI credits) only as Google states it: its own fraction, never a derived one.
        if let p = pools.first(where: { ($0["type"] as? String) == "OVERAGE_CREDITS" }) {
            let f = (p["used"] as? NSNumber)?.doubleValue
            let pct = f.flatMap { $0.isFinite && $0 >= 0 && $0 <= 1.0001 ? min($0, 1) * 100 : nil }
            let left = ((p["credits"] as? NSNumber)?.doubleValue).flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
            let value = pct.map { "\(percentText($0)) % used" }
                ?? left.map { "\(NumberFormatter.localizedString(from: NSNumber(value: $0), number: .decimal)) credits left" }
                ?? "available"
            s.extras = [Extra(label: "AI credits (extra usage)", value: value,
                              used: pct, footnote: "Used after the plan's limits, if turned on")]
        }
        return s
    }
    /// "GOOGLE_AI_PRO" → "Google AI Pro". Whatever Google sends; no plan sizes are assumed.
    static func tierName(_ any: Any?) -> String {
        guard let t = any as? String, !t.isEmpty, t.count <= 60 else { return "" }
        if t.contains(" ") { return t }
        // Internal codes, mapped as lobner/gemini-usage does (TIER1 → Pro; TIER2 / TIER_NEON → Ultra).
        switch t { case "TIER1": return "Google AI Pro"; case "TIER2", "TIER_NEON": return "Google AI Ultra"; default: break }
        return t.split(separator: "_").map { w in
            let l = w.lowercased(); return l == "ai" ? "AI" : l.prefix(1).uppercased() + l.dropFirst()
        }.joined(separator: " ")
    }
    static func validQueryID(_ s: String) -> String? {
        s.count <= 200 && s.range(of: #"^[A-Za-z0-9/_:.+=-]{4,}$"#, options: .regularExpression) != nil ? s : nil
    }

    // muse.ai: the weekly allowance (% used, reset timestamp) and the non-expiring additional-token balance.
    static func muse(_ d: [String: Any], now: Date) -> Snapshot {
        guard let used = percent(d["percentUsed"]) else {
            return .status(.muse, .failed, d["percentUsed"] == nil || d["percentUsed"] is NSNull
                           ? "muse.ai changed its usage data — Roomies needs an update"
                           : "muse.ai reported an invalid usage value")
        }
        var week = Window(label: "Week", short: "w", used: used, resetsAt: nil)
        if let r = timestamp(d["resetsAt"]) {
            week.resetsAt = r
        } else if let footer = d["usageRowFooter"] as? String, let day = dateOnly(footer, now: now) {
            week.resetsAt = day; week.resetDateOnly = true     // "resets on Dec 9": a day, not a time
        }
        var s = Snapshot(vendor: .muse, bar: week, windows: [week], measuredAt: now)
        s.plan = (d["tier"] as? String) ?? (d["usageRowLabel"] as? String) ?? ""
        // Paid plans say "3% used (2.8B tokens left)" — the only absolute amount muse.ai gives for the week.
        if let left = tokensLeft(d["usageRowValueLabel"]) { s.notes.append("This week: \(left)") }
        var extras: [Extra] = []
        let bal = (d["topupBalance"] as? NSNumber)?.doubleValue, tot = (d["topupTotal"] as? NSNumber)?.doubleValue
        let label = (d["topupRowLabel"] as? String) ?? "Additional tokens"
        let valueLabel = d["topupRowValueLabel"] as? String
        if let b = bal, let t = tot, b.isFinite, t.isFinite, t > 0, b >= 0, b <= t {
            extras.append(Extra(label: label, value: tokensLeft(valueLabel) ?? valueLabel ?? "balance available",
                                used: percent((t - b) / t * 100), footnote: d["topupRowFooter"] as? String))
        } else if let v = valueLabel {
            extras.append(Extra(label: label, value: tokensLeft(v) ?? v, used: nil, footnote: d["topupRowFooter"] as? String))
        }
        s.extras = extras.isEmpty ? nil : extras
        return s
    }

    // Grok Bot: weekly usage %, trial credit expiry, additional spend limit, renewal date & banked resets.
    static func grokBot(_ d: [String: Any], now: Date) -> Snapshot {
        Fetch.snapshot(.grokBot, from: GrokBotUsageParser.parse(d, now: now))
    }

    // OpenRouter: multi-model prepaid credit balance & utilization.
    static func openRouter(_ d: [String: Any], now: Date) -> Snapshot {
        Fetch.snapshot(.openRouter, from: OpenRouterUsageParser.parse(d, now: now))
    }

    // Cursor: included monthly plan quota, separate on-demand spend, and explicit billing-cycle renewal date.
    static func cursor(_ d: [String: Any], now: Date) -> Snapshot {
        Fetch.snapshot(.cursor, from: CursorUsageParser.parse(d, now: now))
    }

    // Devin: weekly (headline) and daily quota, either may be absent; a dollar overage balance without a total.
    static func devin(_ d: [String: Any], now: Date) -> Snapshot {
        let hideDaily = (d["hide_daily_quota"] as? NSNumber).map { CFGetTypeID($0) == CFBooleanGetTypeID() && $0.boolValue } ?? false
        func win(_ prefix: String, _ label: String, _ short: String) -> (Window?, invalid: Bool) {
            var raw: Any? = d["\(prefix)_percentage"]
            var reset: Any? = d["\(prefix)_reset_at"]
            if raw == nil, let nested = d[prefix] as? [String: Any] {         // {"weekly": {"used_percent": …}}
                raw = ["used_percent", "usage_percent", "percent_used", "percentage", "percent"].lazy.compactMap { nested[$0] }.first
                reset = ["reset_at", "resets_at", "resetAt", "resetsAt"].lazy.compactMap { nested[$0] }.first
            }
            guard let r = raw, !(r is NSNull) else { return (nil, false) }
            guard let p = percent(r) else { return (nil, true) }
            return (Window(label: label, short: short, used: p, resetsAt: timestamp(reset) ?? Fetch.date(reset)), false)
        }
        let (weekly, badW) = win("weekly", "Week", "w")
        let (dailyRaw, badD) = hideDaily ? (nil, false) : win("daily", "Day", "24h")
        guard weekly != nil || dailyRaw != nil else {
            return .status(.devin, .failed, badW || badD ? "Devin reported an invalid usage value"
                                                       : "Devin changed its usage data — Roomies needs an update")
        }
        let windows = [weekly, dailyRaw].compactMap { $0 }
        var s = Snapshot(vendor: .devin, bar: weekly ?? dailyRaw, windows: windows, measuredAt: now)
        s.plan = plan(d) ?? ""
        if badW || badD { s.notes.append("One quota value was out of range and is not shown") }
        let dollars = nonNegative(d["overage_balance"]) ?? nonNegative(d["overage_balance_cents"]).map { $0 / 100 }
        if let x = dollars {
            s.extras = [Extra(label: "Extra usage balance", value: String(format: "$%.2f", x), used: nil, footnote: nil)]
        }
        return s
    }

    /// Claude Duet has no allowance of its own: it is Claude's plan pool, labelled as such.
    static func duet(from claude: Snapshot?, promo: DuetPromo? = nil, promoStatus: String? = nil, now: Date = Date()) -> Snapshot {
        let end0 = promo?.endsAt ?? DuetPromo.defaultEnd
        if claude == nil, now < end0, let p = promo, let w = p.window(now: now) {
            // Claude's plan not read yet: the promo credit stands on its own.
            var s = Snapshot(vendor: .duet, bar: w, windows: [w], measuredAt: p.measuredAt)
            s.sharedWith = .claude
            s.extras = [Extra(label: "Promotional credit", value: p.valueText, used: nil,
                              footnote: p.footnote(end: end0))]
            if let st = promoStatus { s.error = st }
            return s
        }
        guard let c = claude else { return .status(.duet, .failed, "waiting for Claude") }
        var s = c
        s.vendor = .duet
        s.sharedWith = .claude
        if c.state == .missing { s.error = "Read through Claude Code, which isn't installed" }
        s.plan = c.plan                      // the product line already says "Claude plan (shared)"
        s.notes = ["Same 5-hour and weekly limits as Claude chat and Claude Code — not an extra allowance"]
        // Promotional credit: its own window, used before the plan's limits, gone for good after its end.
        let end = promo?.endsAt ?? DuetPromo.defaultEnd
        guard now < end else { return s }
        if let p = promo, let w = p.window(now: now) {
            s.bar = w
            s.windows = [w] + c.windows
            s.extras = [Extra(label: "Promotional credit", value: p.valueText, used: nil,
                              footnote: p.footnote(end: end))]
            if s.state != .ok, c.windows.isEmpty { s.state = .ok; s.error = "Claude plan limits not read" }
            s.measuredAt = p.measuredAt
            if let st = promoStatus { s.error = st }      // last good promo kept, marked (expired / couldn't read)
        } else {
            s.notes.append("Weekly promotional credit until \(DuetPromo.endText(end)): \(promoStatus ?? "not readable yet")")
        }
        return s
    }

    // MARK: helpers

    static func timestamp(_ any: Any?) -> Date? {
        guard let n = (any as? NSNumber)?.doubleValue, n.isFinite, n > 0 else { return nil }
        return Date(timeIntervalSince1970: n > 1e12 ? n / 1000 : n)
    }
    static func nonNegative(_ any: Any?) -> Double? {
        guard let n = (any as? NSNumber)?.doubleValue, n.isFinite, n >= 0 else { return nil }
        return n
    }
    static func tokensLeft(_ any: Any?) -> String? {
        guard let s = any as? String, let r = s.range(of: #"\(([^()]+ tokens left)\)"#, options: .regularExpression) else { return nil }
        return String(s[r].dropFirst().dropLast())
    }
    static func plan(_ d: [String: Any]) -> String? {
        let keys = ["plan_name", "planName", "plan", "tier", "subscription_tier", "subscriptionTier",
                    "product_name", "productName", "_detected_plan"]
        let nestedKeys = ["name", "plan_name", "planName", "tier", "display_name"]
        for k in keys {
            if let s = d[k] as? String, !s.isEmpty { return s }
            if let o = d[k] as? [String: Any] {
                for nk in nestedKeys { if let s = o[nk] as? String, !s.isEmpty { return s } }
            }
        }
        for container in ["subscription", "billing"] {
            if let o = d[container] as? [String: Any] {
                for nk in nestedKeys { if let s = o[nk] as? String, !s.isEmpty { return s } }
            }
        }
        return nil
    }
    /// "Weekly limit resets on Dec 9" → local midnight of the next Dec 9 (marked date-only by the caller).
    static func dateOnly(_ text: String, now: Date) -> Date? {
        guard let r = text.range(of: #"(Jan|Feb|Mar|Apr|May|Jun|Jul|Aug|Sep|Oct|Nov|Dec)[a-z]*\.? \d{1,2}"#,
                                 options: .regularExpression) else { return nil }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "MMM d yyyy"
        let part = String(text[r]).replacingOccurrences(of: ".", with: "")
        let words = part.split(separator: " ")
        guard words.count == 2 else { return nil }
        let y = Calendar.current.component(.year, from: now)
        for year in [y, y + 1] {
            if let d = f.date(from: "\(words[0].prefix(3)) \(words[1]) \(year)"), d.addingTimeInterval(86400) > now { return d }
        }
        return nil
    }
}

/// Wait after the n-th failure in a row: 5, 10, 20 … min, at most 6 h; a server's Retry-After wins.
enum Backoff {
    static func delay(failures: Int, retryAfter: TimeInterval?) -> TimeInterval {
        if let r = retryAfter { return min(max(r, 60), 6 * 3600) }
        guard failures > 0 else { return 0 }
        return min(5 * 60 * pow(2, Double(min(failures, 10) - 1)), 6 * 3600)
    }
}

// MARK: - Hidden one-shot fetch

@MainActor
final class WebFetcher: NSObject, WKNavigationDelegate {
    private struct PendingRequest {
        let vendor: Vendor
        let account: ProviderAccountID
        let script: String?
        let args: [String: Any]
        let anchor: URL
        let store: WKWebsiteDataStore
        let timeout: TimeInterval
        let completion: (Envelope) -> Void
    }

    private static var active: WebFetcher?
    private static var pendingQueue: [PendingRequest] = []
    private let vendor: Vendor
    private let account: ProviderAccountID
    private var web: WKWebView?
    private var timer: Timer?
    private var completion: ((Envelope) -> Void)?
    private var script: String?
    private var args: [String: Any] = [:]

    private init(_ v: Vendor, account: ProviderAccountID, _ completion: @escaping (Envelope) -> Void) {
        vendor = v; self.account = account; self.completion = completion
    }

    static func dataStore(_ v: Vendor, account: ProviderAccountID? = nil) -> WKWebsiteDataStore? {
        guard !SignInWindow.isSigningOut(v.account(account)) else { return nil }
        return ProviderSettings.storeID(v, create: true, account: account).map { WKWebsiteDataStore(forIdentifier: $0) }
    }

    /// One usage read. Serializes hidden WKWebViews one at a time so startup/wake never spawns
    /// a multi-process com.apple.WebKit.WebContent storm across 4-7 providers simultaneously.
    static func run(_ v: Vendor, account: ProviderAccountID? = nil, script: String? = nil, args: [String: Any] = [:], anchor page: URL? = nil,
                    timeout: TimeInterval = 30, _ completion: @escaping (Envelope) -> Void) {
        let id = v.account(account)
        let alreadyInFlight = (active?.account == id) || pendingQueue.contains(where: { $0.account == id })
        guard !alreadyInFlight, let anchor = page ?? Site.anchor(v), Site.isFirstParty(anchor, v),
              let store = dataStore(v, account: id) else {
            completion(.failure("network", "busy")); return
        }
        let req = PendingRequest(vendor: v, account: id, script: script, args: args, anchor: anchor,
                                 store: store, timeout: timeout, completion: completion)
        if active != nil {
            pendingQueue.append(req)
            return
        }
        start(req)
    }

    private static func start(_ item: PendingRequest) {
        let f = WebFetcher(item.vendor, account: item.account, item.completion)
        active = f
        f.script = item.script; f.args = item.args
        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = item.store
        cfg.mediaTypesRequiringUserActionForPlayback = .all
        cfg.suppressesIncrementalRendering = true
        let w = WKWebView(frame: NSRect(x: 0, y: 0, width: 400, height: 300), configuration: cfg)
        w.navigationDelegate = f
        f.web = w
        f.timer = Timer.scheduledTimer(withTimeInterval: item.timeout, repeats: false) { _ in
            MainActor.assumeIsolated { f.finish(.failure("timeout")) }
        }
        var req = URLRequest(url: item.anchor, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: item.timeout)
        req.setValue("text/plain", forHTTPHeaderField: "Accept")
        w.load(req)
    }

    static func cancel(_ account: ProviderAccountID) {
        let queued = pendingQueue.filter { $0.account == account }
        pendingQueue.removeAll { $0.account == account }
        for req in queued {
            req.completion(.failure("cancelled"))
        }
        if active?.account == account {
            active?.finish(.failure("cancelled"))
        }
    }

    private static func drainNextIfNeeded() {
        guard active == nil, !pendingQueue.isEmpty else { return }
        let next = pendingQueue.removeFirst()
        start(next)
    }

    private func finish(_ e: Envelope) {
        guard let done = completion else { return }
        completion = nil
        timer?.invalidate(); timer = nil
        if let w = web {
            w.stopLoading()
            w.navigationDelegate = nil
            // Navigate to empty document before dropping WKWebView so WebContent releases vendor DOM/JS heap.
            w.loadHTMLString("", baseURL: nil)
        }
        web = nil
        if Self.active === self {
            Self.active = nil
        }
        done(e)
        Self.drainNextIfNeeded()
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
        // The hidden view only ever shows the vendor's own origin; a redirect elsewhere (sign-in page) = signed out.
        if Site.isFirstParty(action.request.url, vendor) { decisionHandler(.allow); return }
        decisionHandler(.cancel)
        if action.targetFrame?.isMainFrame != false { finish(.failure("signedOut")) }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard completion != nil, Site.isFirstParty(webView.url, vendor) else { finish(.failure("signedOut")); return }
        guard let script = self.script ?? (vendor == .grokBot ? WebScripts.grokBot
                                            : vendor == .cursor ? WebScripts.cursor
                                            : vendor == .openRouter ? WebScripts.openRouter
                                            : vendor == .muse ? WebScripts.muse
                                            : vendor == .devin ? WebScripts.devin
                                            : vendor == .geminiApp ? WebScripts.geminiApp : nil) else {
            finish(.failure("changed", "no reader")); return
        }
        let args: [String: Any] = self.script != nil ? self.args
            : ["actionID": ProviderSettings.museActionID(account) ?? "", "org0": ProviderSettings.devinOrg(account) ?? "",
               "qid0": ProviderSettings.geminiQueryID(account) ?? ""]
        webView.callAsyncJavaScript(script, arguments: args, in: nil, in: .defaultClient) { [weak self] result in
            guard let self = self, self.completion != nil else { return }
            switch result {
            case .success(let any):
                let e = Envelope(any as? [String: Any] ?? [:])
                if self.vendor == .muse, let id = e.actionID { ProviderSettings.setMuseActionID(id, self.account) }
                if self.vendor == .geminiApp, let q = (any as? [String: Any])?["queryID"] as? String,
                   let id = WebParse.validQueryID(q) { ProviderSettings.setGeminiQueryID(id, self.account) }
                self.finish(e)
            case .failure: self.finish(.failure("changed", "script error"))
            }
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { finish(.failure("network")) }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        finish(.failure("network"))
    }
    func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse,
                 decisionHandler: @escaping @MainActor (WKNavigationResponsePolicy) -> Void) {
        if let h = response.response as? HTTPURLResponse, h.statusCode == 429 {
            decisionHandler(.cancel)
            finish(Envelope(["outcome": "rateLimited", "status": 429,
                             "retryAfter": Double(h.value(forHTTPHeaderField: "Retry-After") ?? "") as Any]))
            return
        }
        decisionHandler(.allow)   // a 404 robots.txt is fine: only the origin matters
    }
}

// MARK: - Sign-in window (the one place the user types into a vendor page)

@MainActor
final class SignInWindow: NSObject, WKNavigationDelegate, WKUIDelegate, NSWindowDelegate {
    private static var open: [ProviderAccountID: SignInWindow] = [:]
    private static var signingOut: Set<ProviderAccountID> = []
    static func isSigningOut(_ account: ProviderAccountID) -> Bool { signingOut.contains(account) }
    private let vendor: Vendor
    private let account: ProviderAccountID
    private let window: NSWindow
    private let web: WKWebView
    private let onClose: () -> Void
    private var autoCloseOnVerify: Bool
    private var seen = Set<String>()       // Duet discovery: redacted request paths the claude.ai page itself made
    private var pages = Set<String>()
    private var poll: Timer?
    private var verifyTimer: Timer?
    private var verifyDebounce: Timer?
    private var lastVerifyProbe = Date.distantPast
    private var verifyInFlight = false
    private var probeVerified = false
    private var cancelled = false

    static func show(_ v: Vendor, account: ProviderAccountID? = nil, label: String? = nil,
                     autoCloseOnVerify: Bool = false, onClose: @escaping () -> Void) {
        let id = v.account(account)
        guard !isSigningOut(id) else { return }
        if let w = open[id] {
            if autoCloseOnVerify {
                w.autoCloseOnVerify = true
                w.startAutoVerifyTimerIfNeeded()
                w.scheduleVerifyProbe()
            }
            w.window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        guard let url = Site.signIn(v), let store = WebFetcher.dataStore(v, account: id) else { return }
        let s = SignInWindow(v, account: id, label: label, store: store, autoCloseOnVerify: autoCloseOnVerify, onClose: onClose)
        open[id] = s
        s.web.load(URLRequest(url: url))
        s.window.center()
        s.window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    /// Deletes the provider's whole private web store (cookies, local storage, cache).
    static func signOut(_ v: Vendor, account: ProviderAccountID? = nil, done: @escaping (Bool) -> Void) {
        let id = v.account(account)
        guard signingOut.insert(id).inserted else { return }
        open[id]?.cancelled = true
        open[id]?.window.close()
        WebFetcher.cancel(id)
        guard let storeID = ProviderSettings.storeID(v, create: false, account: id) else {
            finishSignOut(v, id: id, removed: true, done: done)
            return
        }
        DispatchQueue.main.async {
            WKWebsiteDataStore.remove(forIdentifier: storeID) { error in
                let removed = error == nil
                DispatchQueue.main.async { finishSignOut(v, id: id, removed: removed, done: done) }
            }
        }
    }

    private static func finishSignOut(_ v: Vendor, id: ProviderAccountID, removed: Bool, done: (Bool) -> Void) {
        signingOut.remove(id)
        if removed {
            ProviderSettings.setSignedIn(v, false, account: id)
            if v == .muse { ProviderSettings.setMuseActionID(nil, id) }
            if v == .geminiApp { ProviderSettings.setGeminiQueryID(nil, id) }
            ProviderSettings.dropStoreID(v, account: id)
        }
        done(removed)
    }

    private init(_ v: Vendor, account: ProviderAccountID, label: String?, store: WKWebsiteDataStore,
                 autoCloseOnVerify: Bool, onClose: @escaping () -> Void) {
        vendor = v; self.account = account; self.autoCloseOnVerify = autoCloseOnVerify; self.onClose = onClose
        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = store
        // Some identity providers refuse embedded views without a browser-style product token.
        cfg.applicationNameForUserAgent = "Version/18.0 Safari/605.1.15"
        web = WKWebView(frame: NSRect(x: 0, y: 0, width: 900, height: 700), configuration: cfg)
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 740),
                          styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
        super.init()
        window.title = "Sign in to \(label ?? v.product) — close this window when you're done"
        window.isReleasedWhenClosed = false
        window.delegate = self
        web.navigationDelegate = self
        web.uiDelegate = self
        window.contentView = web
        if v == .duet || v == .geminiApp || v == .grokBot {   // collect the page's own API paths (redacted) while the user browses
            poll = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.collect(nil) }
            }
        }
        startAutoVerifyTimerIfNeeded()
    }

    private func startAutoVerifyTimerIfNeeded() {
        guard autoCloseOnVerify, verifyTimer == nil else { return }
        verifyTimer = Timer.scheduledTimer(withTimeInterval: 6.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.runAutoVerifyProbe() }
        }
    }

    private func scheduleVerifyProbe() {
        guard autoCloseOnVerify else { return }
        verifyDebounce?.invalidate()
        verifyDebounce = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.runAutoVerifyProbe() }
        }
    }

    /// Probes the vendor's isolated session once the sign-in window settles on the first-party origin.
    /// Automatically closes the Porter-opened window only after an authoritative `.ok` read succeeds.
    private func runAutoVerifyProbe() {
        guard autoCloseOnVerify, Self.open[account] === self, !verifyInFlight else { return }
        let grokUnifiedHost = vendor == .grokBot && web.url?.host?.lowercased() == "cursor.com"
        guard Site.isFirstParty(web.url, vendor) || grokUnifiedHost else { return }
        guard Date().timeIntervalSince(lastVerifyProbe) >= 4.5 else { return }
        verifyInFlight = true
        lastVerifyProbe = Date()
        let finishProbe: (Bool) -> Void = { [weak self] verified in
            guard let self = self else { return }
            self.verifyInFlight = false
            guard verified, self.autoCloseOnVerify, Self.open[self.account] === self else { return }
            self.probeVerified = true
            self.window.close()
        }
        if vendor == .duet {
            let org = ProviderSettings.duetOrg
            WebFetcher.run(.duet, script: WebScripts.duetPromo, args: ["org0": org ?? ""], timeout: 25) { env in
                if case .ok = WebParse.duetPromo(env) { finishProbe(true) } else { finishProbe(false) }
            }
        } else {
            WebFetcher.run(vendor, account: account, timeout: 25) { [vendor] env in
                finishProbe(WebParse.snapshot(vendor, env).0.state == .ok)
            }
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        let grokUnifiedHost = vendor == .grokBot && webView.url?.host?.lowercased() == "cursor.com"
        guard webView === web, autoCloseOnVerify, Site.isFirstParty(webView.url, vendor) || grokUnifiedHost else { return }
        scheduleVerifyProbe()
    }

    private func collect(_ done: (() -> Void)?) {
        web.callAsyncJavaScript(WebScripts.discover, arguments: ["origin": Site.origin(vendor)?.absoluteString ?? ""],
                                in: nil, in: .defaultClient) { [weak self] r in
            if let self = self, case .success(let any) = r, let o = any as? [String: Any] {
                (o["paths"] as? [String] ?? []).forEach { self.seen.insert($0) }
                if let p = o["page"] as? String { self.pages.insert(p) }
            }
            done?()
        }
    }

    /// Writes what the claude.ai pages requested: paths only, ids replaced, query values dropped. No bodies,
    /// headers or cookies. Read by a person (or agent) choosing the Duet credit source; nothing loads it.
    private func saveDiscovery() {
        let out: [String: Any] = ["at": ISO8601DateFormatter().string(from: Date()),
                                  "pages": pages.sorted(), "requests": seen.sorted()]
        if let d = try? JSONSerialization.data(withJSONObject: out, options: [.prettyPrinted, .sortedKeys]) {
            Paths.write(d, to: "\(Paths.cache)/\(account.storageKey.replacingOccurrences(of: "/", with: "-"))-discovery.json")
        }
    }

    // https only; a popup sign-in (window.open) opens in this same view.
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
        let scheme = action.request.url?.scheme?.lowercased()
        decisionHandler(scheme == "https" || scheme == "about" || scheme == "blob" ? .allow : .cancel)
    }
    /// Sign-in popups (Google, Apple) get a real child window sharing this configuration, so `window.opener`
    /// works and the identity provider can hand the result back to the page. https only; closed with the parent.
    private var popups: [WKWebView: NSWindow] = [:]
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        let scheme = action.request.url?.scheme?.lowercased()
        guard scheme == "https" || scheme == "about" || action.request.url == nil else { return nil }
        let w = CGFloat(truncating: windowFeatures.width ?? 520), h = CGFloat(truncating: windowFeatures.height ?? 640)
        let child = WKWebView(frame: NSRect(x: 0, y: 0, width: w, height: h), configuration: configuration)
        child.navigationDelegate = self
        child.uiDelegate = self
        let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: w, height: h),
                           styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        win.isReleasedWhenClosed = false
        win.title = "Sign in"
        win.contentView = child
        win.center()
        win.makeKeyAndOrderFront(nil)
        popups[child] = win
        return child
    }
    func webViewDidClose(_ webView: WKWebView) {
        guard let win = popups.removeValue(forKey: webView) else { return }
        webView.stopLoading()
        webView.navigationDelegate = nil
        webView.uiDelegate = nil
        webView.loadHTMLString("", baseURL: nil)
        win.orderOut(nil)
        win.contentView = nil
    }

    func windowWillClose(_ notification: Notification) {
        poll?.invalidate(); poll = nil
        verifyTimer?.invalidate(); verifyTimer = nil
        verifyDebounce?.invalidate(); verifyDebounce = nil
        for (v, w) in popups {
            v.stopLoading()
            v.navigationDelegate = nil
            v.uiDelegate = nil
            v.loadHTMLString("", baseURL: nil)
            w.orderOut(nil)
            w.contentView = nil
        }
        popups = [:]
        Self.open[account] = nil
        let releaseMainWeb = { [weak self] in
            guard let self else { return }
            self.web.stopLoading()
            self.web.navigationDelegate = nil
            self.web.uiDelegate = nil
            self.web.loadHTMLString("", baseURL: nil)
            self.window.contentView = nil
        }
        if cancelled {
            releaseMainWeb()
            return
        }
        if vendor == .duet || vendor == .geminiApp || vendor == .grokBot {
            let me = self
            collect {
                me.saveDiscovery()
                releaseMainWeb()
            }
        } else {
            releaseMainWeb()
        }
        if !autoCloseOnVerify || probeVerified {
            ProviderSettings.setSignedIn(vendor, true, account: account)
            ProviderSettings.setEnabled(vendor, true, account: account)
        }
        onClose()
    }
}

// MARK: - In-page scripts (run in an isolated content world on the vendor's origin)

enum WebScripts {
    /// Sign-in window, claude.ai only: same-origin fetch/XHR paths this page made, with ids and query values removed.
    static let discover = #"""
    return (() => {
      const red = p => p.split('/').map(x => /^[0-9a-f-]{16,}$|^\d{4,}$|^[A-Za-z]+_[A-Za-z0-9]{8,}$/i.test(x) ? '<id>' : x).join('/');
      const paths = performance.getEntriesByType('resource')
        .filter(e => e.initiatorType === 'fetch' || e.initiatorType === 'xmlhttprequest')
        .map(e => { try { const u = new URL(e.name); return (u.origin === location.origin ? '' : u.origin) + red(u.pathname)
          + (u.search ? '?' + [...u.searchParams.keys()].join('&') : ''); } catch (_) { return null; } })
        .filter(Boolean);
      performance.clearResourceTimings && paths.length > 200 && performance.clearResourceTimings();
      return {paths: [...new Set(paths)], page: location.origin === origin ? red(location.pathname) : null};
    })()
    """#

    /// Gemini app usage: the Usage limits page's own persisted GraphQL query (UsagePageQuery), as in
    /// lobner/gemini-usage (MIT). The query id changes every Gemini deploy: found in the usage page bundle named by
    /// the app page's import map (public, fetched without credentials), cached, re-found when rejected. Returns only
    /// the tier and per-pool type / fraction used / reset; never the page, a cookie or the account name.
    static let geminiApp = #"""
    try {
      if (location.origin !== 'https://gemini.google.com') return {outcome: 'changed', detail: 'origin'};
      const ASSETS = 'https://www.gstatic.com/bg3/boq-bard-web/islands/assets/';
      const PATH = '/_/BardChatUi/graphql/schemas/GEMINI_WEB_GRAPHQL/executeQuery';
      const VARS = {g1Request: {entrypoints: ['GEMINI_USAGE_SETTINGS_UPGRADE_BANNER', 'GEMINI_USAGE_SETTINGS_AI_CREDITS_UPSELL_CARD',
                      'GEMINI_USAGE_SETTINGS_UPGRADE_AND_CREDITS_BANNER']},
                    workspaceRequest: {recommendationsForSurfaceRequests: [{recommendationSurface:
                      {rpOnramp: 'GEMINI_CHAT_USAGE_LIMITS_UPSELL', version: '1'}, maxRecommendationCount: 1}]}};
      const away = r => r.type === 'opaqueredirect' || r.status === 401 || r.status === 403;
      const discover = async () => {
        const r = await fetch('/app', {credentials: 'include', redirect: 'manual'});
        if (away(r)) return {signedOut: true};
        if (!r.ok) return {http: r.status};
        const html = await r.text();
        const rank = n => n.startsWith('UsagePageSurface-') ? 0 : n.startsWith('UsagePageLoading-') ? 1 : n.startsWith('UsagePageError-') ? 3 : 2;
        const bundles = [...new Set([...html.matchAll(/@messages\/assets\/(UsagePage[A-Za-z0-9_]*-[\w-]+\.js)/g)].map(m => m[1]))]
          .sort((a, b) => rank(a) - rank(b));
        for (const b of bundles) {
          const j = await fetch(ASSETS + b, {credentials: 'omit'});
          if (!j.ok) continue;
          const m = /id:(["'`])([^"'`]+)\1,metadata:\{[^}]*\},name:(["'`])UsagePageQuery\3/.exec(await j.text());
          if (m) return {id: m[2]};
        }
        return {};
      };
      const run = async id => {
        const u = PATH + '?' + new URLSearchParams({query_signature: id, variables: JSON.stringify(VARS)});
        const r = await fetch(u, {credentials: 'include', redirect: 'manual', headers: {accept: 'application/json'}});
        if (away(r)) return {outcome: 'signedOut', status: r.status || null};
        if (r.status === 429) return {outcome: 'rateLimited', status: 429, retryAfter: Number(r.headers.get('retry-after')) || null};
        if (!r.ok) return {outcome: 'http', status: r.status, retry: r.status === 400 || r.status === 404};
        const t = await r.text(), i = t.indexOf('[');
        let p; try { p = JSON.parse(i >= 0 ? t.slice(i) : t); } catch (_) { return {outcome: 'changed', detail: 'json'}; }
        if (!Array.isArray(p)) p = [p];
        // getUsageInfo sits at viewer.rpcs (lobner, Nov 2026) or under the query's conditional branches
        // (viewer.if_can_see_usage_limits[.if_extra_usage_enabled].rpcs, seen Dec 3 2026). Only `if_*` keys are followed.
        const N = n => typeof n === 'number' && isFinite(n) ? n : null;
        const S = s => typeof s === 'string' && s.length <= 64 ? s : null;
        const C = c => typeof c === 'number' && isFinite(c) ? c : typeof c === 'string' && /^\d{1,15}(\.\d+)?$/.test(c) ? Number(c) : null;
        for (const x of p) {
          const v = x && x.data && x.data.viewer;
          if (x && x.data && v === null) return {outcome: 'signedOut'};
          const infos = [];
          const find = (o, d) => {
            if (!o || typeof o !== 'object' || Array.isArray(o) || d > 4) return;
            const i = o.rpcs && o.rpcs.getUsageInfo;
            if (i && Array.isArray(i.pools)) infos.push(i);
            for (const k of Object.keys(o)) if (k.startsWith('if_')) find(o[k], d + 1);
          };
          find(v, 0);
          if (!infos.length) continue;
          const pools = {}, order = [];
          let tier = null;
          for (const i of infos) {
            tier = tier || S(i.subscriptionTier);
            for (const q of i.pools) {
              if (!q || !S(q.poolType)) continue;
              const e = pools[q.poolType] || (order.push(q.poolType), pools[q.poolType] = {type: q.poolType, used: null, resetsAt: null, credits: null});
              if (e.used === null) e.used = N(q.percentageUsed);
              if (e.resetsAt === null) e.resetsAt = S(q.gxu && q.gxu.windowRefreshesAt);
              if (e.credits === null) e.credits = C(q.remainingCredits);
            }
          }
          return {outcome: 'ok', data: {tier, pools: order.map(t => pools[t])}};
        }
        const err = (p.find(x => x && Array.isArray(x.errors)) || {}).errors;
        if (typeof wantShape !== 'undefined' && wantShape === true) {   // `LimitBar --shape geminiapp` only
          const KEEP = /(type|tier|plan|unit|kind|status|state|refresh|reset|period|window|pool|credit|name|__typename)/i;
          const walk = (v, k, d) => {
            if (d > 9) return '<deep>';
            if (v === null || typeof v === 'number' || typeof v === 'boolean') return v;
            if (typeof v === 'string') return KEEP.test(k) && !/email|account|display|user/i.test(k) && v.length <= 48
              && !v.includes('@') && !/\s/.test(v.trim()) ? v : `<str:${v.length}>`;
            if (Array.isArray(v)) return {_len: v.length, items: v.slice(0, 4).map(x => walk(x, k, d + 1))};
            const o = {}; for (const [kk, vv] of Object.entries(v)) o[kk] = walk(vv, kk, d + 1); return o;
          };
          return {outcome: 'shape', data: {status: r.status, shape: walk(p, '', 0)}};
        }
        return {outcome: 'changed', detail: err ? 'gql: ' + String(err[0] && err[0].message || '').slice(0, 80) : 'no usage info', retry: true};
      };
      let id = /^[A-Za-z0-9\/_:.+=-]{4,200}$/.test(qid0 || '') ? qid0 : null, fresh = false;
      if (!id) { const f = await discover(); if (f.signedOut) return {outcome: 'signedOut'}; if (f.http) return {outcome: 'http', status: f.http};
                 id = f.id; fresh = true; }
      if (!id) return {outcome: 'changed', detail: 'usage query not found'};
      let res = await run(id);
      if (res.retry && !fresh) {
        const f = await discover();
        if (f.id && f.id !== id) { id = f.id; res = await run(id); }
      }
      delete res.retry;
      if (res.outcome === 'ok') res.queryID = id;
      return res;
    } catch (e) { return {outcome: 'network', detail: String(e && e.name || 'error').slice(0, 40)}; }
    """#

    /// Claude Duet promotional credit: claude.ai's own usage answer (the one its usage pages read), reduced to the
    /// promotion's dollars, %, weekly reset and end. The organization comes from the page's own requests once.
    static let duetPromo = #"""
    try {
      if (location.origin !== 'https://claude.ai') return {outcome: 'changed', detail: 'origin'};
      const UUID = /^[0-9a-f-]{36}$/;
      const away = r => r.type === 'opaqueredirect' || r.status === 401 || r.status === 403;
      const N = v => typeof v === 'number' && isFinite(v) ? v : null;
      const S = v => typeof v === 'string' && v.length <= 40 ? v : null;
      const isPromo = o => o && typeof o === 'object' && N(o.limit_dollars) !== null && N(o.remaining_dollars) !== null && S(o.ends_at);
      const parsePromo = b => {
        let p = isPromo(b && b.maple_sundial) ? b.maple_sundial : Object.values(b || {}).find(isPromo) || null;
        return p ? {limit: N(p.limit_dollars), remaining: N(p.remaining_dollars), utilization: N(p.utilization),
                    resetsAt: S(p.resets_at), endsAt: S(p.ends_at), started: p.started !== false} : null;
      };
      let orgs = UUID.test(org0 || '') ? [org0] : [];
      if (!orgs.length) {
        const or = await fetch('/api/organizations', {credentials: 'include', redirect: 'manual', headers: {accept: 'application/json'}});
        if (away(or)) return {outcome: 'signedOut', status: or.status || null};
        if (or.status === 429) return {outcome: 'rateLimited', status: 429, retryAfter: Number(or.headers.get('retry-after')) || null};
        if (or.ok) {
          const list = await or.json();
          if (Array.isArray(list)) {
            orgs = list.filter(x => x && UUID.test(x.uuid || '')).map(x => x.uuid).slice(0, 8);
          }
        }
      }
      if (!orgs.length && location.pathname !== '/robots.txt') {
        for (let i = 0; i < 60 && !orgs.length; i++) {
          if (location.pathname.startsWith('/login')) return {outcome: 'signedOut'};
          for (const e of performance.getEntriesByType('resource')) {
            const m = /\/api\/organizations\/([0-9a-f-]{36})\//.exec(e.name); if (m) { orgs = [m[1]]; break; }
          }
          if (!orgs.length) await new Promise(r => setTimeout(r, 250));
        }
      }
      if (!orgs.length) return {outcome: 'noOrg'};
      let fallback = null, lastStatus = 0;
      for (const org of orgs) {
        const r = await fetch(`/api/organizations/${org}/usage`, {credentials: 'include', redirect: 'manual', headers: {accept: 'application/json'}});
        if (r.type === 'opaqueredirect' || r.status === 401) return {outcome: 'signedOut', status: r.status || 401};
        if ((r.status === 403 || r.status === 404) && org0) return {outcome: 'noOrg', detail: 'stale', status: r.status};
        if (r.status === 429) return {outcome: 'rateLimited', status: 429, retryAfter: Number(r.headers.get('retry-after')) || null};
        lastStatus = r.status;
        if (!r.ok) continue;
        const promo = parsePromo(await r.json());
        if (promo) return {outcome: 'ok', data: {org, promo}};
        if (!fallback) fallback = {outcome: 'ok', data: {org, promo: null}};
      }
      if (fallback) return fallback;
      if (lastStatus === 403) return {outcome: 'signedOut', status: 403};
      return {outcome: 'http', status: lastStatus};
    } catch (e) { return {outcome: 'changed', detail: String(e && e.name || 'error').slice(0, 40)}; }
    """#

    /// `LimitBar --shape duet <path>`: the structure of one same-origin claude.ai API answer, for choosing what to
    /// parse. Numbers and booleans as they are; strings only under label-like keys, otherwise just their length.
    static let shape = #"""
    try {
      if (location.origin !== 'https://claude.ai') return {outcome: 'changed', detail: 'origin'};
      if (typeof path !== 'string' || !/^\/api\/[\w\-\/.<>]*(\?[\w=&-]*)?$/.test(path)) return {outcome: 'changed', detail: 'path'};
      let url = path;
      if (url.includes('<org>')) {     // the organization the signed-in page itself uses (from its own requests)
        let org = null;
        for (let i = 0; i < 60 && !org; i++) {
          for (const e of performance.getEntriesByType('resource')) {
            const m = /\/api\/organizations\/([0-9a-f-]{36})\//.exec(e.name); if (m) { org = m[1]; break; }
          }
          if (!org) await new Promise(r => setTimeout(r, 250));
        }
        if (!org) return {outcome: location.pathname.startsWith('/login') ? 'signedOut' : 'noOrg'};
        url = url.replace('<org>', org);
      }
      const r = await fetch(url, {credentials: 'include', redirect: 'error', headers: {accept: 'application/json'}});
      if (r.status === 401 || r.status === 403) return {outcome: 'signedOut', status: r.status};
      if (r.status === 429) return {outcome: 'rateLimited', status: 429};
      if (!r.ok) return {outcome: 'http', status: r.status};
      const KEEP = /(currency|unit|period|interval|status|type|kind|reset|expir|end|start|label|title|tier|plan|promo|credit|product|feature|source|bucket|window)/i;
      const idish = k => /^[0-9a-f-]{16,}$/i.test(k);
      const walk = (v, k, d) => {
        if (d > 7) return '<deep>';
        if (v === null || typeof v === 'number' || typeof v === 'boolean') return v;
        if (typeof v === 'string') return KEEP.test(k) && v.length <= 60 && !v.includes('@') ? v : `<str:${v.length}>`;
        if (Array.isArray(v)) return {_len: v.length, items: v.slice(0, 4).map(x => walk(x, k, d + 1))};
        const o = {}; for (const [kk, vv] of Object.entries(v)) o[idish(kk) ? '<id>' : kk] = walk(vv, kk, d + 1); return o;
      };
      return {outcome: 'ok', data: {shape: walk(await r.json(), '', 0)}};
    } catch (e) { return {outcome: 'changed', detail: String(e && e.name || 'error').slice(0, 40)}; }
    """#

    /// muse.ai: the settings page's own Next.js server action `fetchSubscriptionAction`. Its ID changes on every
    /// deploy, so it is cached and rediscovered from the app's JavaScript chunks when muse.ai rejects it
    /// (approach from CodexBar's museai plugin, MIT).
    static let muse = #"""
    try {
      if (location.origin !== 'https://muse.ai') return {outcome: 'changed', detail: 'origin'};
      const S = (v, n = 120) => typeof v === 'string' ? v.slice(0, n) : null;
      const N = v => typeof v === 'number' && isFinite(v) ? v : null;
      const signedOut = r => r.type === 'opaqueredirect' || r.status === 401 || r.status === 403;
      const limited = r => ({outcome: 'rateLimited', status: 429, retryAfter: Number(r.headers.get('retry-after')) || null});
      const chunkPaths = t => [...new Set((t.match(/static\/(?:immutable\/)?chunks\/[\w~.-]+\.js/g) || []).map(p => '/_next/' + p))];
      const texts = ps => Promise.all(ps.map(p => fetch(p, {credentials: 'omit', redirect: 'error'})
        .then(r => r.ok ? r.text() : '').catch(() => '')));
      const post = id => fetch('/', {method: 'POST', credentials: 'same-origin', redirect: 'manual',
        headers: {'Accept': 'text/x-component', 'Next-Action': id, 'Content-Type': 'text/plain;charset=UTF-8'},
        body: JSON.stringify([{includeAgreement: true}])});
      const findID = t => /"([0-9a-f]{40,128})",[^"]{0,200}"fetchSubscriptionAction"/.exec(t)?.[1];

      const page = await fetch('/', {credentials: 'same-origin', redirect: 'manual', headers: {'Accept': 'text/html'}});
      if (signedOut(page)) return {outcome: 'signedOut'};
      if (page.status === 429) return limited(page);
      if (!page.ok) return {outcome: 'http', status: page.status};
      const html = await page.text();
      // Signed out, muse.ai answers 200 with its public landing page and login form (seen 2026-12-02).
      if (/class="[^"]*landing-hero-login|initial-trace-policy="hatch\.login"/.test(html)) return {outcome: 'signedOut', detail: 'landing page'};

      const discover = async () => {
        const paths = chunkPaths(html).slice(0, 128);
        let text = '';
        for (let i = 0; i < paths.length; i += 8) {
          const bodies = await texts(paths.slice(i, i + 8));
          for (const b of bodies) { const id = findID(b); if (id) return id; }
          text += '\n' + bodies.join('\n');
          if (text.length > 12 * 1024 * 1024) return null;
          const mod = /\.A\((\d+)\)\.then\(\(\{[^}]*Settings/.exec(text)?.[1];
          const loader = mod && new RegExp('[,{\\[]' + mod + ',\\w+=>\\{\\w+\\.v\\(\\w+=>Promise\\.all\\(\\[([^\\]]*)').exec(text);
          if (loader) {
            for (const b of await texts(chunkPaths(loader[1]).slice(0, 32))) { const id = findID(b); if (id) return id; }
          }
        }
        return null;
      };

      let id = /^[0-9a-f]{40,128}$/.test(actionID) ? actionID : null;
      let r = id ? await post(id) : null;
      if (!r || [400, 404, 409].includes(r.status)) {
        id = await discover();
        if (!id) return {outcome: 'changed', detail: 'subscription action not found'};
        r = await post(id);
      }
      if (signedOut(r)) return {outcome: 'signedOut'};
      if (r.status === 429) return limited(r);
      if (r.status !== 200) return {outcome: 'http', status: r.status};
      let sub = null; const rows = [];
      for (const line of (await r.text()).split('\n')) {
        try { const row = JSON.parse(/^[0-9a-f]+:(\{.*\})\s*$/.exec(line)?.[1] ?? 'null'); rows.push(row); if (row && row.success === true) sub = row.subscription; } catch (e) {}
      }
      if (!sub || typeof sub !== 'object') {
        if (rows.some(x => x && x.success === false)) return {outcome: 'signedOut', detail: 'success false', actionID: id};
        return {outcome: 'changed', detail: 'no subscription row', actionID: id};
      }
      const u = sub.usage || {};
      return {outcome: 'ok', actionID: id, data: {
        tier: S(sub.tier && sub.tier.name), usageRowLabel: S(sub.usageRowLabel), usageRowValueLabel: S(sub.usageRowValueLabel),
        usageRowFooter: S(sub.usageRowFooter), percentUsed: N(u.percentUsed), resetsAt: N(u.resetsAt),
        topupRowLabel: S(sub.topupRowLabel), topupRowValueLabel: S(sub.topupRowValueLabel), topupRowFooter: S(sub.topupRowFooter),
        topupBalance: N(sub.topupBalance), topupTotal: N(sub.topupTotal)}};
    } catch (e) { return {outcome: 'network'}; }
    """#

    /// Devin: `GET /api/<org>/billing/quota/usage` with the page's own session (approach from CodexBar's Devin
    /// provider, MIT). The token is read and used inside the page and never returned.
    static let devin = #"""
    try {
      if (location.origin !== 'https://app.devin.ai') return {outcome: 'changed', detail: 'origin'};
      const keys = Object.keys(localStorage);
      const parse = k => { try { return JSON.parse(localStorage.getItem(k)); } catch (e) { return null; } };
      let token = null;
      for (const k of keys) if (k.endsWith('auth1_session')) {
        const t = parse(k)?.token; if (typeof t === 'string' && t.startsWith('auth1_') && t.length > 20) token = t;
      }
      const findAccess = o => { if (!o || typeof o !== 'object') return null;
        for (const k of ['access_token', 'accessToken']) if (typeof o[k] === 'string' && o[k].length > 20) return o[k];
        for (const v of Object.values(o)) { const f = findAccess(v); if (f) return f; } return null; };
      if (!token) for (const k of keys) if (k.includes('auth0spajs@@::')) { token = findAccess(parse(k)); if (token) break; }
      if (!token) return {outcome: 'signedOut'};

      let org = /^org[-_][A-Za-z0-9_-]{6,}$/.test(org0) ? org0 : null;
      if (!org) {
        const ids = new Set();
        const scan = (o, depth) => { if (!o || typeof o !== 'object' || depth > 6) return;
          for (const k of ['internalOrgId', 'internal_org_id', 'org_id', 'orgId'])
            if (typeof o[k] === 'string' && /^org[-_][A-Za-z0-9_-]{6,}$/.test(o[k])) ids.add(o[k]);
          for (const v of Object.values(o)) scan(v, depth + 1); };
        for (const k of keys) scan(parse(k), 0);
        if (ids.size === 1) org = [...ids][0];
        else return {outcome: 'noOrg', detail: ids.size ? 'several organizations' : 'none'};
      }
      const keep = (o, depth) => { const out = {};
        for (const [k, v] of Object.entries(o || {})) {
          if (typeof v === 'number' || typeof v === 'boolean' || v === null) out[k] = v;
          else if (typeof v === 'string' && v.length <= 80 && /plan|tier|name|label|product|sku|package|reset|_at$|At$/i.test(k)
                   && !/^(auth1_|eyJ)/.test(v) && !v.includes('@')) out[k] = v;
          else if (v && typeof v === 'object' && !Array.isArray(v) && depth < 3) out[k] = keep(v, depth + 1);
        }
        return out; };
      const pickPlan = o => {
        if (!o || typeof o !== 'object') return null;
        const okStr = s => typeof s === 'string' && s.trim().length > 0 && s.length <= 40 && !/^(auth1_|eyJ)/.test(s) && !s.includes('@');
        for (const k of ['plan_name', 'planName', 'plan', 'tier', 'subscription_tier', 'subscriptionTier', 'product_name']) {
          if (okStr(o[k])) return o[k].trim();
          if (o[k] && typeof o[k] === 'object') {
            for (const nk of ['name', 'plan_name', 'planName', 'tier', 'display_name']) if (okStr(o[k][nk])) return o[k][nk].trim();
          }
        }
        for (const c of ['subscription', 'billing']) {
          if (o[c] && typeof o[c] === 'object') {
            for (const nk of ['name', 'plan_name', 'planName', 'tier', 'display_name']) if (okStr(o[c][nk])) return o[c][nk].trim();
          }
        }
        return null;
      };
      for (const path of ['/api/' + org + '/billing/quota/usage', '/api/organizations/' + org + '/billing/quota/usage']) {
        const r = await fetch(path, {credentials: 'omit', redirect: 'error', cache: 'no-store',
          headers: {'Accept': 'application/json', 'Authorization': 'Bearer ' + token, 'x-cog-org-id': org}});
        if (r.status === 401 || r.status === 403) {
          let d = null; try { d = (await r.json())?.detail; } catch (e) {}
          return d === 'No organizations found for auth1 user' ? {outcome: 'noOrg'} : {outcome: 'signedOut', status: r.status};
        }
        if (r.status === 429) return {outcome: 'rateLimited', status: 429, retryAfter: Number(r.headers.get('retry-after')) || null};
        if (r.status === 404) continue;
        if (!r.ok) return {outcome: 'http', status: r.status};
        let body; try { body = await r.json(); } catch (e) { return {outcome: 'changed', detail: 'not json'}; }
        if (!body || typeof body !== 'object' || Array.isArray(body)) return {outcome: 'changed', detail: 'shape'};
        const kept = keep(body, 0);
        if (!pickPlan(kept)) {
          for (const sp of ['/api/' + org + '/billing/subscription', '/api/' + org + '/billing', '/api/organizations/' + org + '/billing/subscription']) {
            try {
              const ac = new AbortController(); const tid = setTimeout(() => ac.abort(), 4000);
              const sr = await fetch(sp, {credentials: 'omit', redirect: 'error', cache: 'no-store', signal: ac.signal,
                headers: {'Accept': 'application/json', 'Authorization': 'Bearer ' + token, 'x-cog-org-id': org}});
              clearTimeout(tid);
              if (sr.ok) {
                const sb = await sr.json();
                const found = pickPlan(sb);
                if (found) { kept._detected_plan = found; break; }
              }
            } catch (e) {}
          }
        }
        return {outcome: 'ok', data: kept};
      }
      return {outcome: 'changed', detail: 'quota endpoint not found'};
    } catch (e) { return {outcome: 'network'}; }
    """#

    /// Cursor: first-party same-origin usage summary inside Cursor's isolated WKWebsiteDataStore.
    /// Returns only whitelisted numeric plan/on-demand usage and billing cycle dates — never emails, tokens, or cookies.
    static let cursor = #"""
    try {
      if (location.origin !== 'https://cursor.com') return {outcome: 'changed', detail: 'origin'};
      const r = await fetch('/api/usage-summary', {
        credentials: 'include',
        redirect: 'manual',
        cache: 'no-store',
        headers: {'Accept': 'application/json'}
      });
      if (r.type === 'opaqueredirect' || r.status === 401 || r.status === 403) return {outcome: 'signedOut', status: r.status || null};
      if (r.status === 429) return {outcome: 'rateLimited', status: 429, retryAfter: Number(r.headers.get('retry-after')) || null};
      if (!r.ok) return {outcome: 'http', status: r.status};
      const b = await r.json();
      if (!b || typeof b !== 'object') return {outcome: 'changed', detail: 'json'};
      const N = v => typeof v === 'number' && isFinite(v) ? v : null;
      const S = v => typeof v === 'string' && v.length <= 64 ? v : null;
      const B = v => typeof v === 'boolean' ? v : null;
      const ind = b.individualUsage || {};
      const plan = ind.plan || {};
      const od = ind.onDemand || {};
      return {
        outcome: 'ok',
        data: {
          membershipType: S(b.membershipType),
          billingCycleStart: S(b.billingCycleStart),
          billingCycleEnd: S(b.billingCycleEnd),
          isUnlimited: B(b.isUnlimited),
          individualUsage: {
            plan: {
              used: N(plan.used),
              limit: N(plan.limit),
              remaining: N(plan.remaining),
              totalPercentUsed: N(plan.totalPercentUsed),
              autoPercentUsed: N(plan.autoPercentUsed),
              apiPercentUsed: N(plan.apiPercentUsed)
            },
            onDemand: {
              enabled: B(od.enabled),
              used: N(od.used),
              limit: N(od.limit)
            }
          },
          teamUsage: b.teamUsage ? {pooled: true} : null
        }
      };
    } catch (e) { return {outcome: 'network'}; }
    """#

    /// Grok Bot: first-party usage/billing read inside Grok Bot's isolated WKWebsiteDataStore on `https://grok.com`.
    /// Calls the verified `grok.com/dashboard/api` endpoints (`get-sand-usage-status`, `get-current-period-usage`,
    /// and `/dashboard/api/usage-summary`), whitelisting only numeric quota %, reset/renewal timestamps, trial credits,
    /// spend limits, banked resets, and plan/unified-billing flags — never cookies, tokens, emails, or user IDs.
    static let grokBot = #"""
    try {
      if (location.origin !== 'https://grok.com') return {outcome: 'changed', detail: 'origin'};
      const away = r => r.type === 'opaqueredirect' || r.status === 401 || r.status === 403;
      const limited = r => ({outcome: 'rateLimited', status: 429, retryAfter: Number(r.headers.get('retry-after')) || null});
      const postJSON = async p => fetch(p, {
        method: 'POST',
        credentials: 'include',
        redirect: 'manual',
        cache: 'no-store',
        headers: {'Accept': 'application/json', 'Content-Type': 'application/json'},
        body: '{}'
      });
      const getJSON = async p => fetch(p, {
        method: 'GET',
        credentials: 'include',
        redirect: 'manual',
        cache: 'no-store',
        headers: {'Accept': 'application/json'}
      });

      let sand = null, period = null, summary = null;
      let sawAuthFail = false, lastStatus = 0;

      const rSand = await postJSON('/dashboard/api/dashboard/get-sand-usage-status');
      if (rSand.status === 429) return limited(rSand);
      if (away(rSand)) { sawAuthFail = true; lastStatus = rSand.status || 401; }
      else if (rSand.ok) { try { sand = await rSand.json(); } catch (_) {} }
      else { lastStatus = rSand.status; }

      const rPeriod = await postJSON('/dashboard/api/dashboard/get-current-period-usage');
      if (rPeriod.status === 429) return limited(rPeriod);
      if (away(rPeriod)) { sawAuthFail = true; if (!lastStatus) lastStatus = rPeriod.status || 401; }
      else if (rPeriod.ok) { try { period = await rPeriod.json(); } catch (_) {} }
      else if (!lastStatus) { lastStatus = rPeriod.status; }

      const rSummary = await getJSON('/dashboard/api/usage-summary');
      if (rSummary.status === 429) return limited(rSummary);
      if (away(rSummary)) { sawAuthFail = true; if (!lastStatus) lastStatus = rSummary.status || 401; }
      else if (rSummary.ok) { try { summary = await rSummary.json(); } catch (_) {} }
      else if (!lastStatus) { lastStatus = rSummary.status; }

      if (!sand && !period && !summary) {
        if (sawAuthFail) return {outcome: 'signedOut', status: lastStatus || null};
        try {
          const me = await getJSON('/dashboard/api/auth/me');
          if (away(me) || me.status === 204) return {outcome: 'signedOut', status: me.status || null};
        } catch (_) {}
        return lastStatus >= 400 ? {outcome: 'http', status: lastStatus} : {outcome: 'changed', detail: 'no usage payload'};
      }

      if (typeof wantShape !== 'undefined' && wantShape === true) {
        const KEEP = /(type|tier|plan|brand|unit|kind|status|state|reset|expir|end|start|period|window|pool|credit|unified|limit|percent|used|remaining|trial)/i;
        const walk = (v, k, d) => {
          if (d > 6) return '<deep>';
          if (v === null || typeof v === 'number' || typeof v === 'boolean') return v;
          if (typeof v === 'string') return KEEP.test(k) && !/email|account|display|user|id|token/i.test(k) && v.length <= 48 && !v.includes('@') ? v : `<str:${v.length}>`;
          if (Array.isArray(v)) return {_len: v.length, items: v.slice(0, 3).map(x => walk(x, k, d + 1))};
          const o = {}; for (const [kk, vv] of Object.entries(v)) o[kk] = walk(vv, kk, d + 1); return o;
        };
        return {outcome: 'ok', data: {sand: sand ? walk(sand, '', 0) : null, period: period ? walk(period, '', 0) : null, summary: summary ? walk(summary, '', 0) : null}};
      }

      const N = v => typeof v === 'number' && isFinite(v) ? v : (typeof v === 'string' && /^-?\d+(\.\d+)?$/.test(v.trim()) ? Number(v) : null);
      const S = v => typeof v === 'string' && v.length <= 64 && !v.includes('@') ? v : null;
      const B = v => typeof v === 'boolean' ? v : null;
      const T = v => {
        if (typeof v === 'string' && v.length <= 48) return v;
        if (typeof v === 'number' && isFinite(v)) return v;
        if (v && typeof v === 'object' && N(v.seconds) !== null) return {seconds: N(v.seconds), nanos: N(v.nanos) ?? 0};
        return null;
      };

      const body = sand || {};
      const trial = body.sandTrialCredits || null;
      const spend = (period && period.spendLimitUsage) || body.spendLimitUsage || body.onDemandUsage || null;
      const ind = summary && summary.individualUsage ? summary.individualUsage : null;
      const indPlan = ind && ind.plan ? ind.plan : null;

      return {
        outcome: 'ok',
        data: {
          grokPlanLabel: S(body.grokPlanLabel || body.includedUsageSuperGrokPlan),
          planName: S(body.planName || body.plan || (summary && summary.membershipType)),
          membershipType: S(summary && summary.membershipType),
          billingBrand: S(body.billingBrand),
          usagePercent: N(body.usagePercent ?? body.percentUsed),
          nextResetTimestampUtc: T(body.nextResetTimestampUtc || body.resetsAt),
          nextResetMs: N(body.nextResetMs),
          billingCycleEndMs: N((period && period.billingCycleEnd) ?? body.billingCycleEndMs),
          billingCycleEnd: T(body.billingCycleEnd || (summary && summary.billingCycleEnd)),
          hasNonZeroIncludedLimit: B(body.hasNonZeroIncludedLimit),
          usesPooledEnterpriseAllowance: B(body.usesPooledEnterpriseAllowance),
          isUnified: B(body.isUnified),
          prepaidAvailableCents: N(body.prepaidAvailableCents),
          individualUsage: indPlan ? {
            plan: {
              used: N(indPlan.used),
              limit: N(indPlan.limit),
              remaining: N(indPlan.remaining),
              totalPercentUsed: N(indPlan.totalPercentUsed)
            }
          } : null,
          sandTrialCredits: trial ? {
            totalCents: N(trial.totalCents),
            remainingCents: N(trial.remainingCents),
            expiresMs: N(trial.expiresMs),
            expiresAt: T(trial.expiresAt)
          } : null,
          spendLimitUsage: spend ? {
            usedCents: N(spend.usedCents ?? spend.individualUsed),
            limitCents: N(spend.limitCents ?? spend.individualLimit),
            resetTimestampMs: N(spend.resetTimestampMs),
            billingCycleEndMs: N(spend.billingCycleEndMs ?? (period && period.billingCycleEnd))
          } : null,
          bankedResets: Array.isArray(body.bankedResets) ? body.bankedResets.slice(0, 16).map(x => {
            if (typeof x === 'number' && isFinite(x)) return x;
            if (typeof x === 'string' && x.length <= 40) return x;
            if (x && typeof x === 'object') return {expiresAt: T(x.expiresAt), expiresMs: N(x.expiresMs)};
            return null;
          }).filter(x => x !== null) : null
        }
      };
    } catch (e) { return {outcome: 'network'}; }
    """#

    /// OpenRouter: first-party credits read inside OpenRouter's isolated WKWebsiteDataStore on `https://openrouter.ai`.
    static let openRouter = #"""
    try {
      if (location.origin !== 'https://openrouter.ai') return {outcome: 'changed', detail: 'origin'};
      const r = await fetch('/api/v1/credits', {
        credentials: 'include',
        redirect: 'manual',
        cache: 'no-store',
        headers: {'Accept': 'application/json'}
      });
      if (r.type === 'opaqueredirect' || r.status === 401 || r.status === 403) return {outcome: 'signedOut', status: r.status || null};
      if (r.status === 429) return {outcome: 'rateLimited', status: 429, retryAfter: Number(r.headers.get('retry-after')) || null};
      if (!r.ok) return {outcome: 'http', status: r.status};
      const b = await r.json();
      const d = (b && b.data) || b || {};
      const N = v => typeof v === 'number' && isFinite(v) ? v : null;
      return {
        outcome: 'ok',
        data: {
          total_credits: N(d.total_credits),
          total_usage: N(d.total_usage)
        }
      };
    } catch (e) { return {outcome: 'network'}; }
    """#
}

/// Claude Duet's weekly promotional credit ($500/week for select accounts until Dec 31 2026 11:59 PM PT).
/// A dollar balance with its own verified total, so a percentage is allowed. Retires itself at `endsAt`.
struct DuetPromo: Codable, Equatable {
    var left: Double              // dollars left this week
    var total: Double             // dollars granted this week
    var resetsAt: Date?           // next weekly refill
    var endsAt: Date?             // end of the promotion; nil = the published end
    var measuredAt: Date?
    var utilization: Double? = nil   // claude.ai's own % (same as spent / total; preferred when present)

    /// Dec 31 2026 11:59 PM PT (PST, UTC−8) = 2027-01-01 07:59 UTC: retired from 08:00 UTC (used by WebParse.duet).
    static let defaultEnd = Date(timeIntervalSince1970: 1798790400)
    /// Jan 8 2027 11:59:59 PM PT (PST, UTC−8) = 2027-01-09 08:00 UTC: fallback cutoff matching claude.ai's extended promo end.
    static let fallbackPromoCutoff = Date(timeIntervalSince1970: 1_799_481_600)

    func window(now: Date) -> Window? {
        guard total.isFinite, left.isFinite, total > 0, left >= 0, left <= total else { return nil }
        return Window(label: "Duet", short: "w", used: utilization ?? (total - left) / total * 100, resetsAt: resetsAt)
    }
    var valueText: String { String(format: "$%.2f left of $%.0f", left, total) }
    /// "Refills Fri Dec 12, 6:00 PM · weekly until Jan 8 · used before plan limits"
    func footnote(end: Date) -> String {
        var parts: [String] = []
        if let r = resetsAt, r > Date() {
            let f = DateFormatter(); f.dateFormat = "EEE MMM d, h:mm a"
            parts.append("Refills \(f.string(from: r))")
        }
        parts.append("weekly until \(DuetPromo.endText(end))")
        parts.append("used before plan limits")
        let s = parts.joined(separator: " · ")
        return s.prefix(1).uppercased() + s.dropFirst()
    }
    static func endText(_ d: Date) -> String {
        let f = DateFormatter(); f.dateFormat = "MMM d"
        f.timeZone = TimeZone(identifier: "America/Los_Angeles")
        return f.string(from: d.addingTimeInterval(-1))
    }
}
