import AppKit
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
    /// `defaults write … -bool`, `-string YES` and `-key YES` on the command line all count.
    private static func flag(_ k: String, default def: Bool) -> Bool { d.object(forKey: k) == nil ? def : d.bool(forKey: k) }

    /// Fetched and shown at all. CLI vendors and Claude Duet default on; web providers turn on at sign-in.
    static func enabled(_ v: Vendor) -> Bool {
        flag("provider.\(v.rawValue).enabled", default: v.kind != .web)
    }
    static func setEnabled(_ v: Vendor, _ on: Bool) { d.set(on, forKey: "provider.\(v.rawValue).enabled") }

    /// Shown in the menu bar (when enabled). Claude Duet defaults off there: its digit would repeat Claude's.
    static func inBar(_ v: Vendor) -> Bool {
        flag("provider.\(v.rawValue).bar", default: v != .duet)
    }
    static func setInBar(_ v: Vendor, _ on: Bool) { d.set(on, forKey: "provider.\(v.rawValue).bar") }

    /// The user finished the sign-in window at least once since the last sign-out. The site decides whether the
    /// session is still good; this only tells "never signed in" from "expired".
    static func signedIn(_ v: Vendor) -> Bool { d.bool(forKey: "provider.\(v.rawValue).signedIn") }
    static func setSignedIn(_ v: Vendor, _ on: Bool) { d.set(on, forKey: "provider.\(v.rawValue).signedIn") }

    /// Optional explicit Devin organization (internal `org-…`/`org_…` ID), for accounts with several:
    /// `defaults write io.github.dancik.limitbar provider.devin.org org_…`. Not a secret.
    /// claude.ai organization UUID the Duet page itself uses (learned from its own requests; not a secret).
    static var duetOrg: String? {
        get { d.string(forKey: "provider.duet.org").flatMap { $0.range(of: #"^[0-9a-f-]{36}$"#, options: .regularExpression) != nil ? $0 : nil } }
        set { d.set(newValue, forKey: "provider.duet.org") }
    }
    static var devinOrg: String? {
        let s = d.string(forKey: "provider.devin.org")?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return s.isEmpty ? nil : s
    }

    /// muse.ai's current subscription action ID: a public build hash from its JavaScript, not a credential.
    static var museActionID: String? {
        get { d.string(forKey: "provider.muse.actionID") }
        set { d.set(newValue, forKey: "provider.muse.actionID") }
    }

    /// The identifier of the provider's private web data store; created on first use, dropped at sign-out.
    static func storeID(_ v: Vendor, create: Bool) -> UUID? {
        let k = "provider.\(v.rawValue).store"
        if let s = d.string(forKey: k), let u = UUID(uuidString: s) { return u }
        guard create else { return nil }
        let u = UUID()
        d.set(u.uuidString, forKey: k)
        return u
    }
    static func dropStoreID(_ v: Vendor) { d.removeObject(forKey: "provider.\(v.rawValue).store") }
}

// MARK: - Sites

enum Site {
    static func origin(_ v: Vendor) -> URL? {
        switch v {
        case .muse: return URL(string: "https://muse.ai")
        case .devin: return URL(string: "https://app.devin.ai")
        case .duet: return URL(string: "https://claude.ai")      // Duet's promotional credit (claude.ai session)
        default: return nil
        }
    }
    /// Where the sign-in window starts.
    static func signIn(_ v: Vendor) -> URL? {
        switch v {
        case .muse: return URL(string: "https://muse.ai/?settings_tab=general")
        case .devin: return URL(string: "https://app.devin.ai/")
        case .duet: return URL(string: "https://claude.ai/")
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
        let site = v == .muse ? "muse.ai" : "Devin"
        switch e.outcome {
        case "ok":
            let s = v == .muse ? muse(e.data, now: now) : devin(e.data, now: now)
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
            return (.status(v, .failed, "\(site) changed its usage data — LimitBar needs an update"), nil)
        }
    }

    /// claude.ai usage → Duet promotional credit. `.none` = the account has no (running) promotion.
    enum PromoRead { case ok(DuetPromo?), signedOut, staleOrg, failed(String, TimeInterval?) }
    static func duetPromo(_ e: Envelope, now: Date = Date()) -> PromoRead {
        switch e.outcome {
        case "ok":
            guard let p = e.data["promo"] as? [String: Any] else {
                return e.data["promo"] is NSNull ? .ok(nil) : .failed("claude.ai changed its usage data — LimitBar needs an update", nil)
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
        default: return .failed("claude.ai changed its usage data — LimitBar needs an update", nil)
        }
    }
    static func isoDate(_ any: Any?) -> Date? {
        guard let s = any as? String else { return nil }
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = f.date(from: s) { return d }
        f.formatOptions = [.withInternetDateTime]
        return f.date(from: s)
    }

    // muse.ai: the weekly allowance (% used, reset timestamp) and the non-expiring additional-token balance.
    static func muse(_ d: [String: Any], now: Date) -> Snapshot {
        guard let used = percent(d["percentUsed"]) else {
            return .status(.muse, .failed, d["percentUsed"] == nil || d["percentUsed"] is NSNull
                           ? "muse.ai changed its usage data — LimitBar needs an update"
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
                                                       : "Devin changed its usage data — LimitBar needs an update")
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
                              footnote: "Weekly until \(DuetPromo.endText(end0)) · used before plan limits")]
            s.notes = ["Promotional credit is used first, then the Claude plan's shared limits (not read yet)"]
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
                              footnote: "Weekly until \(DuetPromo.endText(end)) · used before plan limits")]
            if s.state != .ok, c.windows.isEmpty { s.state = .ok; s.error = "Claude plan limits not read" }
            s.measuredAt = p.measuredAt
            s.notes = ["Promotional credit is used first, then the Claude plan's shared limits"]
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
        for k in ["plan_name", "planName", "plan", "tier", "subscription_tier", "subscriptionTier"] {
            if let s = d[k] as? String, !s.isEmpty { return s }
            if let o = d[k] as? [String: Any], let s = o["name"] as? String, !s.isEmpty { return s }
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
    private static var running: [Vendor: WebFetcher] = [:]
    private let vendor: Vendor
    private var web: WKWebView?
    private var timer: Timer?
    private var completion: ((Envelope) -> Void)?
    private var script: String?
    private var args: [String: Any] = [:]

    private init(_ v: Vendor, _ completion: @escaping (Envelope) -> Void) {
        vendor = v; self.completion = completion
    }

    static func dataStore(_ v: Vendor) -> WKWebsiteDataStore? {
        ProviderSettings.storeID(v, create: true).map { WKWebsiteDataStore(forIdentifier: $0) }
    }

    /// One usage read. Calls back on the main thread exactly once, within `timeout`.
    static func run(_ v: Vendor, script: String? = nil, args: [String: Any] = [:], anchor page: URL? = nil,
                    timeout: TimeInterval = 30, _ completion: @escaping (Envelope) -> Void) {
        guard running[v] == nil, let anchor = page ?? Site.anchor(v), Site.isFirstParty(anchor, v),
              let store = dataStore(v) else {
            completion(.failure("network", "busy")); return
        }
        let f = WebFetcher(v, completion)
        running[v] = f
        f.script = script; f.args = args
        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = store
        cfg.mediaTypesRequiringUserActionForPlayback = .all
        cfg.suppressesIncrementalRendering = true
        let w = WKWebView(frame: NSRect(x: 0, y: 0, width: 400, height: 300), configuration: cfg)
        w.navigationDelegate = f
        f.web = w
        f.timer = Timer.scheduledTimer(withTimeInterval: timeout, repeats: false) { _ in
            MainActor.assumeIsolated { f.finish(.failure("timeout")) }
        }
        var req = URLRequest(url: anchor, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        req.setValue("text/plain", forHTTPHeaderField: "Accept")
        w.load(req)
    }

    private func finish(_ e: Envelope) {
        guard let done = completion else { return }
        completion = nil
        timer?.invalidate(); timer = nil
        web?.stopLoading(); web?.navigationDelegate = nil; web = nil      // the web view lives only for this fetch
        Self.running[vendor] = nil
        done(e)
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
        guard let script = self.script ?? (vendor == .muse ? WebScripts.muse : vendor == .devin ? WebScripts.devin : nil) else {
            finish(.failure("changed", "no reader")); return
        }
        let args: [String: Any] = self.script != nil ? self.args
            : ["actionID": ProviderSettings.museActionID ?? "", "org0": ProviderSettings.devinOrg ?? ""]
        webView.callAsyncJavaScript(script, arguments: args, in: nil, in: .defaultClient) { [weak self] result in
            guard let self = self else { return }
            switch result {
            case .success(let any):
                let e = Envelope(any as? [String: Any] ?? [:])
                if self.vendor == .muse, let id = e.actionID { ProviderSettings.museActionID = id }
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
    private static var open: [Vendor: SignInWindow] = [:]
    private let vendor: Vendor
    private let window: NSWindow
    private let web: WKWebView
    private let onClose: () -> Void
    private var seen = Set<String>()       // Duet discovery: redacted request paths the claude.ai page itself made
    private var pages = Set<String>()
    private var poll: Timer?

    static func show(_ v: Vendor, onClose: @escaping () -> Void) {
        if let w = open[v] { w.window.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true); return }
        guard let url = Site.signIn(v), let store = WebFetcher.dataStore(v) else { return }
        let s = SignInWindow(v, store: store, onClose: onClose)
        open[v] = s
        s.web.load(URLRequest(url: url))
        s.window.center()
        s.window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    /// Deletes the provider's whole private web store (cookies, local storage, cache).
    static func signOut(_ v: Vendor, done: @escaping () -> Void) {
        open[v]?.window.close()
        ProviderSettings.setSignedIn(v, false)
        if v == .muse { ProviderSettings.museActionID = nil }
        guard let id = ProviderSettings.storeID(v, create: false) else { done(); return }
        ProviderSettings.dropStoreID(v)
        WKWebsiteDataStore.remove(forIdentifier: id) { _ in DispatchQueue.main.async { done() } }
    }

    private init(_ v: Vendor, store: WKWebsiteDataStore, onClose: @escaping () -> Void) {
        vendor = v; self.onClose = onClose
        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = store
        // Some identity providers refuse embedded views without a browser-style product token.
        cfg.applicationNameForUserAgent = "Version/18.0 Safari/605.1.15"
        web = WKWebView(frame: NSRect(x: 0, y: 0, width: 900, height: 700), configuration: cfg)
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 740),
                          styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
        super.init()
        window.title = "Sign in to \(v.product) — close this window when you're done"
        window.isReleasedWhenClosed = false
        window.delegate = self
        web.navigationDelegate = self
        web.uiDelegate = self
        window.contentView = web
        if v == .duet {        // collect the page's own same-origin API paths (redacted) while the user browses
            poll = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.collect(nil) }
            }
        }
    }

    private func collect(_ done: (() -> Void)?) {
        web.evaluateJavaScript(WebScripts.discover, in: nil, in: .defaultClient) { [weak self] r in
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
            Paths.write(d, to: "\(Paths.cache)/duet-discovery.json")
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
        webView.stopLoading(); win.orderOut(nil); win.contentView = nil
    }

    func windowWillClose(_ notification: Notification) {
        poll?.invalidate(); poll = nil
        for (v, w) in popups { v.stopLoading(); w.orderOut(nil); w.contentView = nil }
        popups = [:]
        if vendor == .duet { let me = self; collect { me.saveDiscovery() } }
        web.stopLoading()
        Self.open[vendor] = nil
        ProviderSettings.setSignedIn(vendor, true)
        ProviderSettings.setEnabled(vendor, true)
        onClose()
    }
}

// MARK: - In-page scripts (run in an isolated content world on the vendor's origin)

enum WebScripts {
    /// Sign-in window, claude.ai only: same-origin fetch/XHR paths this page made, with ids and query values removed.
    static let discover = #"""
    (() => {
      const red = p => p.split('/').map(x => /^[0-9a-f-]{16,}$|^\d{4,}$|^[A-Za-z]+_[A-Za-z0-9]{8,}$/i.test(x) ? '<id>' : x).join('/');
      const paths = performance.getEntriesByType('resource')
        .filter(e => e.initiatorType === 'fetch' || e.initiatorType === 'xmlhttprequest')
        .map(e => { try { const u = new URL(e.name); return (u.origin === location.origin ? '' : u.origin) + red(u.pathname)
          + (u.search ? '?' + [...u.searchParams.keys()].join('&') : ''); } catch (_) { return null; } })
        .filter(Boolean);
      performance.clearResourceTimings && paths.length > 200 && performance.clearResourceTimings();
      return {paths: [...new Set(paths)], page: location.origin === 'https://claude.ai' ? red(location.pathname) : null};
    })()
    """#

    /// Claude Duet promotional credit: claude.ai's own usage answer (the one its usage pages read), reduced to the
    /// promotion's dollars, %, weekly reset and end. The organization comes from the page's own requests once.
    static let duetPromo = #"""
    try {
      if (location.origin !== 'https://claude.ai') return {outcome: 'changed', detail: 'origin'};
      const UUID = /^[0-9a-f-]{36}$/;
      let org = UUID.test(org0 || '') ? org0 : null;
      for (let i = 0; i < 60 && !org; i++) {
        if (location.pathname.startsWith('/login')) return {outcome: 'signedOut'};
        for (const e of performance.getEntriesByType('resource')) {
          const m = /\/api\/organizations\/([0-9a-f-]{36})\//.exec(e.name); if (m) { org = m[1]; break; }
        }
        if (!org) await new Promise(r => setTimeout(r, 250));
      }
      if (!org) return {outcome: 'noOrg'};
      const r = await fetch(`/api/organizations/${org}/usage`, {credentials: 'include', redirect: 'error', headers: {accept: 'application/json'}});
      if (r.status === 401) return {outcome: 'signedOut', status: 401};
      if ((r.status === 403 || r.status === 404) && org0) return {outcome: 'noOrg', detail: 'stale', status: r.status};
      if (r.status === 403) return {outcome: 'signedOut', status: 403};
      if (r.status === 429) return {outcome: 'rateLimited', status: 429, retryAfter: Number(r.headers.get('retry-after')) || null};
      if (!r.ok) return {outcome: 'http', status: r.status};
      const b = await r.json();
      const N = v => typeof v === 'number' && isFinite(v) ? v : null;
      const S = v => typeof v === 'string' && v.length <= 40 ? v : null;
      const isPromo = o => o && typeof o === 'object' && N(o.limit_dollars) !== null && N(o.remaining_dollars) !== null && S(o.ends_at);
      // Seen 2026-12-02 under the codename key "maple_sundial"; any other key with the same shape also counts.
      let p = isPromo(b.maple_sundial) ? b.maple_sundial : Object.values(b || {}).find(isPromo) || null;
      const promo = p ? {limit: N(p.limit_dollars), remaining: N(p.remaining_dollars), utilization: N(p.utilization),
                         resetsAt: S(p.resets_at), endsAt: S(p.ends_at), started: p.started !== false} : null;
      return {outcome: 'ok', data: {org, promo}};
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
          else if (typeof v === 'string' && v.length <= 80 && /plan|tier|name|label|reset|_at$|At$/i.test(k)
                   && !/^(auth1_|eyJ)/.test(v)) out[k] = v;
          else if (v && typeof v === 'object' && !Array.isArray(v) && depth < 3) out[k] = keep(v, depth + 1);
        }
        return out; };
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
        return {outcome: 'ok', data: keep(body, 0)};
      }
      return {outcome: 'changed', detail: 'quota endpoint not found'};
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

    /// Dec 31 2026 11:59 PM PT (PST, UTC−8) = 2027-01-01 07:59 UTC: retired from 08:00 UTC.
    static let defaultEnd = Date(timeIntervalSince1970: 1798790400)

    func window(now: Date) -> Window? {
        guard total.isFinite, left.isFinite, total > 0, left >= 0, left <= total else { return nil }
        return Window(label: "Promo credit", short: "w", used: utilization ?? (total - left) / total * 100, resetsAt: resetsAt)
    }
    var valueText: String { String(format: "$%.2f left of $%.0f", left, total) }
    static func endText(_ d: Date) -> String {
        let f = DateFormatter(); f.dateFormat = "MMM d"
        f.timeZone = TimeZone(identifier: "America/Los_Angeles")
        return f.string(from: d.addingTimeInterval(-1))
    }
}
