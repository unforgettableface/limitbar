import Foundation

// MARK: - Normalized parsed provider reading (shared between Mac collector and unit tests)

public struct ParsedProviderWindow: Equatable, Sendable {
    public var label: String
    public var shortLabel: String
    public var period: WindowPeriod
    public var usedPercent: Double?
    public var resetsAt: Date?
    public var resetIsDateOnly: Bool

    public init(label: String, shortLabel: String, period: WindowPeriod, usedPercent: Double?,
                resetsAt: Date?, resetIsDateOnly: Bool = false) {
        self.label = label
        self.shortLabel = shortLabel
        self.period = period
        self.usedPercent = usedPercent.flatMap(QuotaWindow.validPercent)
        self.resetsAt = resetsAt
        self.resetIsDateOnly = resetIsDateOnly
    }
}

public struct ParsedProviderReading: Equatable, Sendable {
    public var status: ProviderStatus
    public var plan: String
    public var headlineIndex: Int?
    public var windows: [ParsedProviderWindow]
    public var balances: [QuotaBalance]
    public var notes: [String]
    public var measuredAt: Date?
    public var issue: String?
    public var subscriptionRenewalAt: Date?
    public var promoExpiresAt: Date?
    public var bankedResets: [Date]?
    public var sharedWith: ProviderID?
    public var billingPoolID: String?

    public init(status: ProviderStatus, plan: String = "", headlineIndex: Int? = nil,
                windows: [ParsedProviderWindow] = [], balances: [QuotaBalance] = [],
                notes: [String] = [], measuredAt: Date? = nil, issue: String? = nil,
                subscriptionRenewalAt: Date? = nil, promoExpiresAt: Date? = nil,
                bankedResets: [Date]? = nil, sharedWith: ProviderID? = nil,
                billingPoolID: String? = nil) {
        self.status = status
        self.plan = plan
        self.headlineIndex = headlineIndex
        self.windows = windows
        self.balances = balances
        self.notes = notes
        self.measuredAt = measuredAt
        self.issue = issue
        self.subscriptionRenewalAt = subscriptionRenewalAt
        self.promoExpiresAt = promoExpiresAt
        self.bankedResets = bankedResets
        self.sharedWith = sharedWith
        self.billingPoolID = billingPoolID
    }

    public static func status(_ s: ProviderStatus, issue: String? = nil) -> ParsedProviderReading {
        ParsedProviderReading(status: s, issue: issue)
    }
}

// MARK: - Date / numeric helpers shared by parsers

enum ParserHelpers {
    static func isoDate(_ any: Any?) -> Date? {
        if let n = finiteDouble(any), n > 1_000_000_000 {
            return Date(timeIntervalSince1970: n > 1e12 ? n / 1000 : n)
        }
        // Protobuf Timestamp JSON form: {"seconds": "1798700000", "nanos": 0}
        if let dict = any as? [String: Any], let secs = finiteDouble(dict["seconds"]), secs > 1_000_000_000 {
            let nanos = finiteDouble(dict["nanos"]) ?? 0
            return Date(timeIntervalSince1970: secs + nanos / 1_000_000_000.0)
        }
        guard let raw = any as? String else { return nil }
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return nil }
        if let n = Double(s), n.isFinite, n > 1_000_000_000 {
            return Date(timeIntervalSince1970: n > 1e12 ? n / 1000 : n)
        }
        let frac = ISO8601DateFormatter()
        frac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = frac.date(from: s) { return d }
        let basic = ISO8601DateFormatter()
        basic.formatOptions = [.withInternetDateTime]
        if let d = basic.date(from: s) { return d }
        return nil
    }

    static func dateOnlyUTC(_ any: Any?) -> Date? {
        guard let s = (any as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              s.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil else { return nil }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy-MM-dd"
        return f.date(from: s)
    }

    static func naturalDate(_ text: String, now: Date, timeZone: TimeZone = .current) -> (date: Date, dateOnly: Bool)? {
        // Matches "Jan 1, 2027", "January 15 2027", "Jan 15", "2027-01-01"
        if let m = text.range(of: #"\d{4}-\d{2}-\d{2}"#, options: .regularExpression),
           let d = dateOnlyUTC(String(text[m])) {
            return (d, true)
        }
        let pattern = #"(Jan(?:uary)?|Feb(?:ruary)?|Mar(?:ch)?|Apr(?:il)?|May|Jun(?:e)?|Jul(?:y)?|Aug(?:ust)?|Sep(?:t(?:ember)?)?|Oct(?:ober)?|Nov(?:ember)?|Dec(?:ember)?)\.?\s+(\d{1,2})(?:,?\s+(\d{4}))?"#
        guard let re = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
              let match = re.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let mRange = Range(match.range(at: 1), in: text),
              let dRange = Range(match.range(at: 2), in: text) else { return nil }
        let month = String(text[mRange].prefix(3)).capitalized
        let day = String(text[dRange])
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = timeZone
        f.dateFormat = "MMM d yyyy"
        if let yRange = Range(match.range(at: 3), in: text) {
            let year = String(text[yRange])
            if let d = f.date(from: "\(month) \(day) \(year)") { return (d, true) }
        }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        let currentYear = cal.component(.year, from: now)
        for yr in [currentYear, currentYear + 1] {
            if let d = f.date(from: "\(month) \(day) \(yr)"), d.addingTimeInterval(86_400) > now {
                return (d, true)
            }
        }
        return nil
    }

    static func finiteDouble(_ any: Any?) -> Double? {
        if let b = any as? Bool { _ = b; return nil }
        guard let n = any as? NSNumber else {
            if let s = any as? String, let d = Double(s.trimmingCharacters(in: .whitespacesAndNewlines)), d.isFinite {
                return d
            }
            return nil
        }
        if CFGetTypeID(n) == CFBooleanGetTypeID() { return nil }
        let v = n.doubleValue
        return v.isFinite ? v : nil
    }

    static func boolValue(_ any: Any?) -> Bool? {
        if let b = any as? Bool { return b }
        if let n = any as? NSNumber, CFGetTypeID(n) == CFBooleanGetTypeID() { return n.boolValue }
        return nil
    }

    static func stripANSI(_ s: String) -> String {
        s.replacingOccurrences(of: #"\u{1B}\[[0-9;?]*[ -/]*[@-~]"#, with: "", options: .regularExpression)
    }

    static func looksSignedOut(_ text: String) -> Bool {
        let t = text.lowercased()
        let hints = [
            "not logged in", "not signed in", "please log in", "please sign in", "login required",
            "unauthenticated", "unauthorized", "no credentials", "not authenticated",
            "authentication required", "gh auth login", "kiro-cli login", "grok login",
            "amp login", "invalid or missing api key", "session expired"
        ]
        return hints.contains { t.contains($0) }
    }
}

// MARK: - GitHub Copilot parser (`gh api /copilot_internal/user`)

/// Parses GitHub Copilot's authorized `gh` CLI quota response.
/// Hard invariants enforced:
/// - Buckets with `has_quota == false` or `entitlement <= 0` are NEVER treated as 0% used or available.
/// - Buckets explicitly marked `unlimited == true` appear as labeled balances, never fabricated percentages.
/// - Monthly quota reset timestamp is extracted from `quota_reset_date_utc` (or date-only `quota_reset_date`).
public enum CopilotUsageParser {
    public static func parse(_ data: Data, now: Date = Date()) -> ParsedProviderReading {
        guard let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            let raw = String(decoding: data.prefix(2000), as: UTF8.self)
            if ParserHelpers.looksSignedOut(raw) { return .status(.signedOut) }
            return .status(.failed, issue: "GitHub Copilot returned unreadable output")
        }

        if let msg = obj["message"] as? String {
            if ParserHelpers.looksSignedOut(msg) || (obj["status"] as? String) == "401" {
                return .status(.signedOut)
            }
            if msg.lowercased().contains("not found") || msg.lowercased().contains("forbidden") {
                return .status(.failed, issue: "GitHub Copilot quota unavailable for this GitHub account")
            }
        }

        let plan = formatPlan(sku: obj["access_type_sku"] as? String, copilotPlan: obj["copilot_plan"] as? String)
        let resetTimestamp = ParserHelpers.isoDate(obj["quota_reset_date_utc"])
        let resetDateOnly = resetTimestamp == nil ? ParserHelpers.dateOnlyUTC(obj["quota_reset_date"]) : nil
        let resetAt = resetTimestamp ?? resetDateOnly
        let isDateOnly = resetTimestamp == nil && resetDateOnly != nil

        var windows: [ParsedProviderWindow] = []
        var balances: [QuotaBalance] = []
        var notes: [String] = []
        var latestMeasured: Date? = nil

        if let snapshots = obj["quota_snapshots"] as? [String: Any] {
            let specs: [(key: String, label: String, short: String)] = [
                ("premium_interactions", "Premium requests", "m"),
                ("chat", "Copilot Chat", "m"),
                ("completions", "Code completions", "m"),
            ]
            for spec in specs {
                guard let bucket = snapshots[spec.key] as? [String: Any] else { continue }
                if let ts = ParserHelpers.isoDate(bucket["timestamp_utc"]) {
                    if latestMeasured == nil || ts > latestMeasured! { latestMeasured = ts }
                }
                let unlimited = ParserHelpers.boolValue(bucket["unlimited"]) == true
                if unlimited {
                    balances.append(QuotaBalance(label: spec.label, value: "Unlimited", usedPercent: nil,
                                                 footnote: "Included in \(plan.isEmpty ? "plan" : plan)"))
                    continue
                }
                let hasQuota = ParserHelpers.boolValue(bucket["has_quota"])
                let entitlement = ParserHelpers.finiteDouble(bucket["entitlement"])
                // Hard invariant: unknown or unallocated capacity (`has_quota == false` or `entitlement <= 0`)
                // must never be interpreted as 0% used, unlimited, or available.
                if hasQuota == false || (entitlement != nil && entitlement! <= 0) {
                    notes.append("\(spec.label): not included on this plan")
                    continue
                }

                let usedPercent: Double? = {
                    if let pctRemaining = ParserHelpers.finiteDouble(bucket["percent_remaining"]),
                       pctRemaining >= 0, pctRemaining <= 100 {
                        return max(0, min(100, 100.0 - pctRemaining))
                    }
                    if let ent = entitlement, ent > 0,
                       let rem = ParserHelpers.finiteDouble(bucket["remaining"] ?? bucket["quota_remaining"]),
                       rem >= 0, rem <= ent + 0.01 {
                        return max(0, min(100, (1.0 - min(rem, ent) / ent) * 100.0))
                    }
                    return nil
                }()

                guard let verifiedUsed = usedPercent else { continue }
                let bucketReset = ParserHelpers.isoDate(bucket["quota_reset_at"]) ?? resetAt
                windows.append(ParsedProviderWindow(
                    label: spec.label,
                    shortLabel: spec.short,
                    period: .month,
                    usedPercent: verifiedUsed,
                    resetsAt: bucketReset,
                    resetIsDateOnly: bucketReset == resetAt ? isDateOnly : false
                ))

                if let ent = entitlement, ent > 0,
                   let rem = ParserHelpers.finiteDouble(bucket["remaining"] ?? bucket["quota_remaining"]) {
                    let overage = ParserHelpers.finiteDouble(bucket["overage_count"]) ?? 0
                    var foot = "Monthly allowance"
                    if overage > 0 { foot = "\(Int(overage.rounded())) overage requests billed" }
                    balances.append(QuotaBalance(
                        label: spec.label,
                        value: "\(Int(max(0, rem).rounded())) / \(Int(ent.rounded())) left",
                        usedPercent: verifiedUsed,
                        footnote: foot
                    ))
                }
            }
        }

        guard !windows.isEmpty || !balances.isEmpty else {
            return .status(.failed, issue: "GitHub Copilot reported no verifiable quota")
        }

        // Headline: highest-used finite quota window (or first window if tied)
        let headlineIdx = windows.indices.max { a, b in
            let ua = windows[a].usedPercent ?? -1
            let ub = windows[b].usedPercent ?? -1
            return ua == ub ? a > b : ua < ub
        }

        return ParsedProviderReading(
            status: .ok,
            plan: plan,
            headlineIndex: headlineIdx,
            windows: windows,
            balances: balances,
            notes: notes,
            measuredAt: latestMeasured ?? now,
            subscriptionRenewalAt: nil,
            promoExpiresAt: nil
        )
    }

    private static func formatPlan(sku: String?, copilotPlan: String?) -> String {
        let s = (sku ?? "").lowercased()
        let p = (copilotPlan ?? "").lowercased()
        if s.contains("free") { return "Copilot Free" }
        if s.contains("pro_plus") || p.contains("pro_plus") { return "Copilot Pro+" }
        if s.contains("enterprise") || p.contains("enterprise") { return "Copilot Enterprise" }
        if s.contains("business") || p.contains("business") { return "Copilot Business" }
        if s.contains("individual") || p == "individual" || p == "pro" { return "Copilot Pro" }
        if !p.isEmpty { return "Copilot " + p.prefix(1).uppercased() + p.dropFirst() }
        return ""
    }
}

// MARK: - Kiro parser (`kiro-cli chat --no-interactive "/usage"`)

/// Parses Kiro CLI `/usage` output (plain text or JSON if supported by newer Kiro builds).
/// Hard invariants enforced:
/// - Bonus/promotional credits carry their own expiration timestamp (`promoExpiresAt`), distinct from monthly reset.
/// - Missing numeric denominator or unparseable output returns `.failed` — never 0% or available.
public enum KiroUsageParser {
    public static func parse(_ rawOutput: String, now: Date = Date(), timeZone: TimeZone = .current) -> ParsedProviderReading {
        let cleaned = ParserHelpers.stripANSI(rawOutput).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else {
            return .status(.failed, issue: "kiro-cli gave no usage output")
        }
        if ParserHelpers.looksSignedOut(cleaned) {
            return .status(.signedOut)
        }

        // Structured JSON path if a future/ACP kiro-cli build emits JSON directly.
        if cleaned.hasPrefix("{"), let data = cleaned.data(using: .utf8),
           let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
            return parseJSON(obj, now: now, timeZone: timeZone)
        }

        let lines = cleaned.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }
        var plan = ""
        var monthlyWindow: ParsedProviderWindow?
        var bonusWindow: ParsedProviderWindow?
        var balances: [QuotaBalance] = []
        var notes: [String] = []
        var monthlyReset: (date: Date, dateOnly: Bool)?
        var promoExpiry: Date?

        // Pass 1: discover plan and reset/expiry dates
        for line in lines {
            let lower = line.lowercased()
            if plan.isEmpty, let m = firstCapture(line, pattern: #"(?i)(?:plan|tier|subscription)\s*[:|-]\s*(.+)$"#) {
                plan = m.trimmingCharacters(in: .whitespaces)
            } else if plan.isEmpty, lower.contains("kiro pro+") {
                plan = "Kiro Pro+"
            } else if plan.isEmpty, lower.contains("kiro power") {
                plan = "Kiro Power"
            } else if plan.isEmpty, lower.contains("kiro pro") {
                plan = "Kiro Pro"
            } else if plan.isEmpty, lower.contains("kiro free") {
                plan = "Kiro Free"
            }

            if (lower.contains("bonus") || lower.contains("promo") || lower.contains("gift")) && lower.contains("expir") {
                if let found = ParserHelpers.naturalDate(line, now: now, timeZone: timeZone) {
                    promoExpiry = found.date
                }
            } else if lower.contains("reset") {
                if let iso = ParserHelpers.isoDate(firstCapture(line, pattern: #"(\d{4}-\d{2}-\d{2}T[0-9:.+\-Z]+)"#)) {
                    monthlyReset = (iso, false)
                } else if let found = ParserHelpers.naturalDate(line, now: now, timeZone: timeZone) {
                    monthlyReset = found
                }
            }
        }

        // Pass 2: extract verified monthly credit usage and optional bonus/overage balances
        for line in lines {
            let lower = line.lowercased()
            let isBonus = lower.contains("bonus") || lower.contains("promo") || lower.contains("gift")
            let isOverage = lower.contains("overage") || lower.contains("extra") || lower.contains("pay-as-you-go")

            if isOverage {
                if let amt = firstCapture(line, pattern: #"(\$[0-9]+(?:\.[0-9]{1,2})?)"#) {
                    balances.append(QuotaBalance(label: "Overage spend", value: amt, usedPercent: nil,
                                                 footnote: "Billed beyond monthly credits"))
                }
                continue
            }

            if let ratio = extractRatio(line) {
                let usedPct: Double
                let remainingVal: Double
                if ratio.isRemaining {
                    remainingVal = ratio.numerator
                    usedPct = max(0, min(100, (1.0 - ratio.numerator / ratio.denominator) * 100.0))
                } else {
                    remainingVal = max(0, ratio.denominator - ratio.numerator)
                    usedPct = max(0, min(100, (ratio.numerator / ratio.denominator) * 100.0))
                }
                if isBonus {
                    let exp = ParserHelpers.naturalDate(line, now: now, timeZone: timeZone)?.date ?? promoExpiry
                    promoExpiry = exp
                    bonusWindow = ParsedProviderWindow(
                        label: "Bonus credits",
                        shortLabel: "c",
                        period: .credit,
                        usedPercent: usedPct,
                        resetsAt: exp,
                        resetIsDateOnly: exp != nil
                    )
                    balances.append(QuotaBalance(
                        label: "Bonus credits",
                        value: "\(formatNumber(remainingVal)) / \(formatNumber(ratio.denominator)) left",
                        usedPercent: usedPct,
                        footnote: exp.map { "Promotional credits expire \($0.formatted(date: .abbreviated, time: .omitted))" }
                    ))
                } else if monthlyWindow == nil {
                    monthlyWindow = ParsedProviderWindow(
                        label: "Monthly credits",
                        shortLabel: "m",
                        period: .month,
                        usedPercent: usedPct,
                        resetsAt: monthlyReset?.date,
                        resetIsDateOnly: monthlyReset?.dateOnly ?? false
                    )
                    balances.append(QuotaBalance(
                        label: "Plan credits",
                        value: "\(formatNumber(remainingVal)) / \(formatNumber(ratio.denominator)) left",
                        usedPercent: usedPct,
                        footnote: "Monthly allowance"
                    ))
                }
            } else if !isBonus, monthlyWindow == nil,
                      (lower.contains("credit") || lower.contains("usage") || lower.contains("vibe") || lower.contains("spec")),
                      let pct = extractExplicitPercent(line) {
                monthlyWindow = ParsedProviderWindow(
                    label: "Monthly credits",
                    shortLabel: "m",
                    period: .month,
                    usedPercent: pct,
                    resetsAt: monthlyReset?.date,
                    resetIsDateOnly: monthlyReset?.dateOnly ?? false
                )
            }
        }

        // Attach reset date discovered on a later line
        if var m = monthlyWindow, m.resetsAt == nil, let r = monthlyReset {
            m.resetsAt = r.date
            m.resetIsDateOnly = r.dateOnly
            monthlyWindow = m
        }

        let windows = [monthlyWindow, bonusWindow].compactMap { $0 }
        guard !windows.isEmpty else {
            return .status(.failed, issue: "No verifiable credit numbers in kiro-cli /usage")
        }
        if promoExpiry != nil {
            notes.append("Bonus credits expire separately from monthly quota reset")
        }

        return ParsedProviderReading(
            status: .ok,
            plan: plan,
            headlineIndex: 0,
            windows: windows,
            balances: balances,
            notes: notes,
            measuredAt: now,
            subscriptionRenewalAt: nil,
            promoExpiresAt: promoExpiry
        )
    }

    private static func parseJSON(_ obj: [String: Any], now: Date, timeZone: TimeZone) -> ParsedProviderReading {
        let plan = (obj["plan"] as? String) ?? (obj["tier"] as? String) ?? ""
        let resetAt = ParserHelpers.isoDate(obj["resetsAt"] ?? obj["resets_at"])
        let resetDay = resetAt == nil ? ParserHelpers.dateOnlyUTC(obj["resetsAt"] ?? obj["resets_at"]) : nil
        var windows: [ParsedProviderWindow] = []
        var balances: [QuotaBalance] = []
        var promoExpiry: Date?

        if let credits = (obj["monthlyCredits"] ?? obj["credits"]) as? [String: Any],
           let total = ParserHelpers.finiteDouble(credits["total"] ?? credits["limit"]), total > 0 {
            let used: Double? = ParserHelpers.finiteDouble(credits["used"])
                ?? ParserHelpers.finiteDouble(credits["remaining"]).map { max(0, total - $0) }
            if let u = used, u >= 0 {
                let pct = max(0, min(100, u / total * 100.0))
                windows.append(ParsedProviderWindow(
                    label: "Monthly credits", shortLabel: "m", period: .month,
                    usedPercent: pct, resetsAt: resetAt ?? resetDay, resetIsDateOnly: resetAt == nil && resetDay != nil
                ))
                balances.append(QuotaBalance(
                    label: "Plan credits",
                    value: "\(formatNumber(max(0, total - u))) / \(formatNumber(total)) left",
                    usedPercent: pct,
                    footnote: "Monthly allowance"
                ))
            }
        }

        if let bonus = (obj["bonusCredits"] ?? obj["bonus_credits"]) as? [String: Any],
           let total = ParserHelpers.finiteDouble(bonus["total"] ?? bonus["limit"]), total > 0 {
            let rem = ParserHelpers.finiteDouble(bonus["remaining"])
                ?? ParserHelpers.finiteDouble(bonus["used"]).map { max(0, total - $0) }
            let exp = ParserHelpers.isoDate(bonus["expiresAt"] ?? bonus["expires_at"])
                ?? ParserHelpers.dateOnlyUTC(bonus["expiresAt"] ?? bonus["expires_at"])
            promoExpiry = exp
            if let r = rem, r >= 0 {
                let pct = max(0, min(100, (1.0 - min(r, total) / total) * 100.0))
                windows.append(ParsedProviderWindow(
                    label: "Bonus credits", shortLabel: "c", period: .credit,
                    usedPercent: pct, resetsAt: exp, resetIsDateOnly: false
                ))
                balances.append(QuotaBalance(
                    label: "Bonus credits",
                    value: "\(formatNumber(r)) / \(formatNumber(total)) left",
                    usedPercent: pct,
                    footnote: exp.map { "Promotional credits expire \($0.formatted(date: .abbreviated, time: .omitted))" }
                ))
            }
        }

        guard !windows.isEmpty else {
            return .status(.failed, issue: "No verifiable credit numbers in Kiro JSON")
        }
        return ParsedProviderReading(
            status: .ok, plan: plan, headlineIndex: 0, windows: windows, balances: balances,
            measuredAt: now, promoExpiresAt: promoExpiry
        )
    }

    private static func extractRatio(_ line: String) -> (numerator: Double, denominator: Double, isRemaining: Bool)? {
        let pattern = #"([0-9][0-9,]*(?:\.[0-9]+)?)\s*(?:/|of)\s*([0-9][0-9,]*(?:\.[0-9]+)?)"#
        guard let re = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
              let m = re.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
              let r1 = Range(m.range(at: 1), in: line),
              let r2 = Range(m.range(at: 2), in: line),
              let a = Double(line[r1].replacingOccurrences(of: ",", with: "")),
              let b = Double(line[r2].replacingOccurrences(of: ",", with: "")),
              a.isFinite, b.isFinite, b > 0, a >= 0, a <= b * 1.001 else { return nil }
        let lower = line.lowercased()
        let isRemaining = lower.contains("remaining") || lower.contains("left")
        return (min(a, b), b, isRemaining)
    }

    private static func extractExplicitPercent(_ line: String) -> Double? {
        guard let cap = firstCapture(line, pattern: #"([0-9]+(?:\.[0-9]+)?)\s*%"#),
              let val = Double(cap), val.isFinite, val >= 0, val <= 100 else { return nil }
        let lower = line.lowercased()
        if lower.contains("remaining") || lower.contains("left") { return max(0, min(100, 100 - val)) }
        return val
    }

    private static func firstCapture(_ text: String, pattern: String) -> String? {
        guard let re = try? NSRegularExpression(pattern: pattern),
              let m = re.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              m.numberOfRanges > 1, let r = Range(m.range(at: 1), in: text) else { return nil }
        return String(text[r])
    }

    private static func formatNumber(_ v: Double) -> String {
        if abs(v.rounded() - v) < 0.05 { return String(Int(v.rounded())) }
        return String(format: "%.1f", v)
    }
}

// MARK: - Cursor parser (`https://cursor.com/api/usage-summary` inside isolated WebKit session)

/// Parses Cursor's first-party usage summary returned from the isolated `cursor.com` session.
/// Hard invariants enforced:
/// - Distinguishes included monthly plan quota reset vs subscription renewal date (`billingCycleEnd`).
/// - Keeps on-demand / overage dollar spend separate from included plan percentage (never double-counted).
/// - Refuses missing or zero limits as unknown/unavailable rather than 0% used or available.
public enum CursorUsageParser {
    public static func parse(_ d: [String: Any], now: Date = Date()) -> ParsedProviderReading {
        let plan = formatPlan(d["membershipType"] as? String ?? d["plan"] as? String)
        let cycleEnd = ParserHelpers.isoDate(d["billingCycleEnd"] ?? d["billing_cycle_end"])
        let isUnlimited = ParserHelpers.boolValue(d["isUnlimited"]) == true

        var windows: [ParsedProviderWindow] = []
        var balances: [QuotaBalance] = []
        var notes: [String] = []

        let individual = d["individualUsage"] as? [String: Any]
        let planObj = individual?["plan"] as? [String: Any]
        let onDemand = individual?["onDemand"] as? [String: Any]

        if isUnlimited {
            balances.append(QuotaBalance(label: "Included plan", value: "Unlimited", usedPercent: nil,
                                         footnote: plan.isEmpty ? nil : plan))
        } else if let p = planObj {
            let totalPct: Double? = {
                if let pct = ParserHelpers.finiteDouble(p["totalPercentUsed"]), pct >= 0, pct <= 100 { return pct }
                if let used = ParserHelpers.finiteDouble(p["used"]),
                   let limit = ParserHelpers.finiteDouble(p["limit"]), limit > 0, used >= 0 {
                    return max(0, min(100, used / limit * 100.0))
                }
                return nil
            }()

            if let pct = totalPct {
                windows.append(ParsedProviderWindow(
                    label: "Included plan", shortLabel: "m", period: .month,
                    usedPercent: pct, resetsAt: cycleEnd
                ))
            }

            if let autoPct = ParserHelpers.finiteDouble(p["autoPercentUsed"]), autoPct >= 0, autoPct <= 100 {
                windows.append(ParsedProviderWindow(
                    label: "Auto pool", shortLabel: "m", period: .month,
                    usedPercent: autoPct, resetsAt: cycleEnd
                ))
            }
            if let apiPct = ParserHelpers.finiteDouble(p["apiPercentUsed"]), apiPct >= 0, apiPct <= 100 {
                windows.append(ParsedProviderWindow(
                    label: "Named models", shortLabel: "m", period: .month,
                    usedPercent: apiPct, resetsAt: cycleEnd
                ))
            }

            if let used = ParserHelpers.finiteDouble(p["used"]),
               let limit = ParserHelpers.finiteDouble(p["limit"]), limit > 0 {
                let rem = max(0, limit - used)
                balances.append(QuotaBalance(
                    label: "Included credits",
                    value: String(format: "$%.2f left of $%.0f", rem / 100.0, limit / 100.0),
                    usedPercent: max(0, min(100, used / limit * 100.0)),
                    footnote: "Included monthly plan allowance"
                ))
            }
        }

        if let od = onDemand, ParserHelpers.boolValue(od["enabled"]) != false,
           let usedCents = ParserHelpers.finiteDouble(od["used"]), usedCents >= 0 {
            let limitCents = ParserHelpers.finiteDouble(od["limit"])
            if let lim = limitCents, lim > 0 {
                let pct = max(0, min(100, usedCents / lim * 100.0))
                balances.append(QuotaBalance(
                    label: "On-demand spend",
                    value: String(format: "$%.2f / $%.0f", usedCents / 100.0, lim / 100.0),
                    usedPercent: pct,
                    footnote: "Billed separately after included plan"
                ))
            } else if usedCents > 0 {
                balances.append(QuotaBalance(
                    label: "On-demand spend",
                    value: String(format: "$%.2f", usedCents / 100.0),
                    usedPercent: nil,
                    footnote: "Billed separately after included plan"
                ))
            }
        }

        if let team = d["teamUsage"] as? [String: Any], !team.isEmpty {
            notes.append("Team pooled usage reported separately; not added to individual allowance")
        }

        guard !windows.isEmpty || !balances.isEmpty else {
            return .status(.failed, issue: "Cursor reported no verifiable usage quota")
        }

        let isPaidRecurring = !plan.isEmpty && !plan.lowercased().contains("free")
        return ParsedProviderReading(
            status: .ok,
            plan: plan,
            headlineIndex: windows.isEmpty ? nil : 0,
            windows: windows,
            balances: balances,
            notes: notes,
            measuredAt: now,
            subscriptionRenewalAt: isPaidRecurring ? cycleEnd : nil,
            promoExpiresAt: nil
        )
    }

    private static func formatPlan(_ raw: String?) -> String {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return "" }
        switch raw.lowercased() {
        case "free", "free_trial": return "Cursor Free"
        case "pro": return "Cursor Pro"
        case "pro_plus", "pro+": return "Cursor Pro+"
        case "ultra": return "Cursor Ultra"
        case "team", "teams", "business", "enterprise": return "Cursor Teams"
        default: return raw.lowercased().hasPrefix("cursor") ? raw : "Cursor " + raw.prefix(1).uppercased() + raw.dropFirst()
        }
    }
}

// MARK: - Grok Build CLI parser (`grok usage --json` v2.x)

/// Parses `grok usage --json` (Grok Build 2.x) and ACP `_x.ai/account/usage` payloads.
/// Hard invariants enforced:
/// - `noBillingData`, `noPersonalLimit`, or missing finite percent/denominator NEVER produces 0% or available.
/// - `unlimited` is shown as a labeled balance rather than a fake 0% bar.
/// - On-demand / prepaid spend stays in `balances`, never mixed into the plan quota percentage.
public enum GrokUsageParser {
    public static func parse(_ data: Data, now: Date = Date()) -> ParsedProviderReading {
        let rawText = ParserHelpers.stripANSI(String(decoding: data.prefix(4096), as: UTF8.self))
        if ParserHelpers.looksSignedOut(rawText) { return .status(.signedOut) }

        guard let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return .status(.failed, issue: "grok gave no readable usage output")
        }

        if let kind = (obj["kind"] as? String)?.lowercased() {
            if kind == "signed_out" || kind == "signedout" { return .status(.signedOut) }
            if kind == "nobillingdata" || kind == "apikey" || kind == "modelendpoint" || kind == "selfmetered" {
                return .status(.failed, issue: "Grok account reports no plan quota (\(kind))")
            }
        }

        let cfg = obj["config"] as? [String: Any]
        let periodObj = cfg?["currentPeriod"] as? [String: Any]
        let plan = (obj["plan"] as? String) ?? (obj["subscription_tier"] as? String) ?? ""
        let periodStr = ((obj["period"] as? String) ?? (periodObj?["type"] as? String) ?? "weekly").lowercased()
        let isMonthly = periodStr.contains("month")
        let isWeekly = periodStr.contains("week") || !isMonthly
        let resetAt = ParserHelpers.isoDate(obj["resetsAtMs"] ?? obj["resetsAt"] ?? obj["resets_at"]
                                            ?? periodObj?["end"] ?? cfg?["billingPeriodEnd"])

        var windows: [ParsedProviderWindow] = []
        var balances: [QuotaBalance] = []
        var notes: [String] = []
        let isUnified = ParserHelpers.boolValue(obj["isUnifiedBillingUser"] ?? cfg?["isUnifiedBillingUser"] ?? obj["isUnified"]) == true

        let onDemandObj = obj["onDemand"] as? [String: Any]
        let spendObj = obj["spend"] as? [String: Any]
        let onDemandKind = (onDemandObj?["kind"] as? String)?.lowercased()
        let unlimited = ParserHelpers.boolValue(obj["unlimited"]) == true
            || (onDemandKind == "unlimited" && obj["usedPercent"] == nil && cfg?["creditUsagePercent"] == nil)

        if unlimited {
            balances.append(QuotaBalance(label: "Grok Build plan", value: "Unlimited", usedPercent: nil,
                                         footnote: plan.isEmpty ? nil : plan))
        } else if let usedPct = ParserHelpers.finiteDouble(obj["usedPercent"] ?? obj["creditUsagePercent"] ?? cfg?["creditUsagePercent"]),
                  usedPct >= 0, usedPct <= 100 {
            windows.append(ParsedProviderWindow(
                label: isMonthly ? "Monthly credits" : (isWeekly ? "Weekly credits" : "Credits"),
                shortLabel: isMonthly ? "m" : (isWeekly ? "w" : ""),
                period: isMonthly ? .month : .week,
                usedPercent: usedPct,
                resetsAt: resetAt
            ))
        } else if let usedCents = ParserHelpers.finiteDouble(obj["usedCents"] ?? spendObj?["usedCents"]),
                  let limitCents = ParserHelpers.finiteDouble(obj["limitCents"] ?? spendObj?["limitCents"]),
                  limitCents > 0, usedCents >= 0 {
            let pct = max(0, min(100, usedCents / limitCents * 100.0))
            windows.append(ParsedProviderWindow(
                label: isMonthly ? "Monthly spend" : "Spend limit",
                shortLabel: isMonthly ? "m" : "w",
                period: isMonthly ? .month : .week,
                usedPercent: pct,
                resetsAt: resetAt
            ))
            balances.append(QuotaBalance(
                label: "Spend allowance",
                value: String(format: "$%.2f / $%.0f", usedCents / 100.0, limitCents / 100.0),
                usedPercent: pct,
                footnote: "Plan spend cap"
            ))
        }

        // Separate on-demand spend nested under `onDemand` (Grok Build 2.x `planUsage`)
        if let od = onDemandObj,
           let usedCents = ParserHelpers.finiteDouble(od["usedCents"]), usedCents >= 0 {
            if let limitCents = ParserHelpers.finiteDouble(od["limitCents"]), limitCents > 0 {
                let pct = max(0, min(100, usedCents / limitCents * 100.0))
                balances.append(QuotaBalance(
                    label: "On-demand spend",
                    value: String(format: "$%.2f / $%.0f", usedCents / 100.0, limitCents / 100.0),
                    usedPercent: pct,
                    footnote: "Billed beyond included plan"
                ))
            } else if usedCents > 0 {
                balances.append(QuotaBalance(
                    label: "On-demand spend",
                    value: String(format: "$%.2f", usedCents / 100.0),
                    usedPercent: nil,
                    footnote: onDemandKind == "unlimited" ? "Unlimited on-demand" : "Billed beyond included plan"
                ))
            }
        }

        if let prepaid = ParserHelpers.finiteDouble(obj["prepaidBalance"] ?? cfg?["prepaidBalance"]), prepaid >= 0 {
            balances.append(QuotaBalance(
                label: "Prepaid balance",
                value: String(format: "$%.2f", prepaid > 500 ? prepaid / 100.0 : prepaid),
                usedPercent: nil,
                footnote: "Prepaid credits"
            ))
        }
        if isUnified {
            notes.append("Unified xAI billing — shared across Grok Build and Grok Bot")
        }
        if ParserHelpers.boolValue(obj["partialFailure"]) == true {
            notes.append("Grok reported partial usage telemetry")
        }

        guard !windows.isEmpty || !balances.isEmpty else {
            return .status(.failed, issue: "grok reported no verifiable quota")
        }

        return ParsedProviderReading(
            status: .ok,
            plan: plan,
            headlineIndex: windows.isEmpty ? nil : 0,
            windows: windows,
            balances: balances,
            notes: notes,
            measuredAt: now,
            billingPoolID: isUnified ? "xai-unified" : nil
        )
    }
}

// MARK: - Grok Bot parser (`grok.com/dashboard/billing` & Sand usage status)

/// Parses Grok Bot's quota/usage payload (weekly usage %, trial credit expiry, on-demand spend cap,
/// billing cycle renewal, banked free resets, and unified-billing awareness).
/// Hard invariants enforced:
/// - `usesPooledEnterpriseAllowance == true` or `hasNonZeroIncludedLimit == false` without finite capacity
///   NEVER produces fake 0% or available status.
/// - `sandTrialCredits` expiration (`promoExpiresAt`) is kept strictly distinct from weekly reset and billing renewal.
/// - Unified billing flag is surfaced clearly so shared pools are never silently double-counted.
public enum GrokBotUsageParser {
    public static func parse(_ d: [String: Any], now: Date = Date()) -> ParsedProviderReading {
        if ParserHelpers.boolValue(d["usesPooledEnterpriseAllowance"]) == true {
            return .status(.failed, issue: "Grok Bot uses pooled enterprise allowance (individual % unavailable)")
        }

        let billingBrandRaw = (d["billingBrand"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let billingBrand = billingBrandRaw.lowercased()
        let isUnified = ParserHelpers.boolValue(d["isUnified"]) == true || billingBrand.contains("xai") || billingBrand.contains("grok")
        let plan = formatPlan(
            grokLabel: d["grokPlanLabel"] as? String ?? d["includedUsageSuperGrokPlan"] as? String,
            planName: d["planName"] as? String ?? d["plan"] as? String ?? d["membershipType"] as? String ?? (billingBrandRaw.isEmpty ? nil : billingBrandRaw),
            isUnified: isUnified
        )
        let resetAt = ParserHelpers.isoDate(d["nextResetTimestampUtc"] ?? d["nextResetMs"] ?? d["resetsAt"])
        let renewalAt = ParserHelpers.isoDate(d["billingCycleEndMs"] ?? d["billingCycleEnd"] ?? d["renewalAt"])

        var windows: [ParsedProviderWindow] = []
        var balances: [QuotaBalance] = []
        var notes: [String] = []
        var promoExpiry: Date? = nil
        var bankedDates: [Date]? = nil

        let hasIncluded = ParserHelpers.boolValue(d["hasNonZeroIncludedLimit"]) != false
        if hasIncluded, let pct = ParserHelpers.finiteDouble(d["usagePercent"] ?? d["percentUsed"]),
           pct >= 0, pct <= 100 {
            windows.append(ParsedProviderWindow(
                label: "Weekly usage",
                shortLabel: "w",
                period: .week,
                usedPercent: pct,
                resetsAt: resetAt
            ))
        } else if hasIncluded,
                  let ind = d["individualUsage"] as? [String: Any],
                  let planObj = ind["plan"] as? [String: Any] {
            let pct: Double? = {
                if let p = ParserHelpers.finiteDouble(planObj["totalPercentUsed"]), p >= 0, p <= 100 { return p }
                if let u = ParserHelpers.finiteDouble(planObj["used"]),
                   let lim = ParserHelpers.finiteDouble(planObj["limit"]), lim > 0, lim < 2_000_000_000, u >= 0 {
                    return max(0, min(100, u / lim * 100.0))
                }
                return nil
            }()
            if let pct {
                windows.append(ParsedProviderWindow(
                    label: "Included plan",
                    shortLabel: "m",
                    period: .month,
                    usedPercent: pct,
                    resetsAt: resetAt ?? renewalAt
                ))
            }
        } else if hasIncluded,
                  let u = ParserHelpers.finiteDouble(d["individualUsed"]),
                  let lim = ParserHelpers.finiteDouble(d["individualLimit"]),
                  lim > 0, lim < 2_000_000_000, u >= 0 {
            let pct = max(0, min(100, u / lim * 100.0))
            windows.append(ParsedProviderWindow(
                label: resetAt != nil ? "Weekly usage" : "Included plan",
                shortLabel: resetAt != nil ? "w" : "m",
                period: resetAt != nil ? .week : .month,
                usedPercent: pct,
                resetsAt: resetAt ?? renewalAt
            ))
        }

        // Promotional / trial credits (distinct expiration date!)
        if let trial = d["sandTrialCredits"] as? [String: Any],
           let totalCents = ParserHelpers.finiteDouble(trial["totalCents"]), totalCents > 0,
           let remCents = ParserHelpers.finiteDouble(trial["remainingCents"]), remCents >= 0 {
            let exp = ParserHelpers.isoDate(trial["expiresMs"] ?? trial["expiresAt"])
            if exp == nil || exp! > now {
                promoExpiry = exp
                let clampedRem = min(remCents, totalCents)
                let usedPct = max(0, min(100, (1.0 - clampedRem / totalCents) * 100.0))
                windows.append(ParsedProviderWindow(
                    label: "Trial credits",
                    shortLabel: "c",
                    period: .credit,
                    usedPercent: usedPct,
                    resetsAt: exp
                ))
                balances.append(QuotaBalance(
                    label: "Trial credits",
                    value: String(format: "$%.2f left of $%.0f", clampedRem / 100.0, totalCents / 100.0),
                    usedPercent: usedPct,
                    footnote: exp.map { "Promotional credits expire \($0.formatted(date: .abbreviated, time: .omitted))" }
                ))
            }
        }

        // Prepaid available credits (distinct from recurring plan quota)
        if let prepaidCents = ParserHelpers.finiteDouble(d["prepaidAvailableCents"]), prepaidCents > 0 {
            balances.append(QuotaBalance(
                label: "Prepaid credits",
                value: String(format: "$%.2f", prepaidCents / 100.0),
                usedPercent: nil,
                footnote: "Available prepaid balance"
            ))
        }

        // On-demand / additional spend limit (supports both `{usedCents, limitCents}` and Connect-RPC `{individualUsed, individualLimit}`)
        if let spend = (d["spendLimitUsage"] ?? d["onDemandUsage"]) as? [String: Any],
           let usedCents = ParserHelpers.finiteDouble(spend["usedCents"] ?? spend["individualUsed"]), usedCents >= 0 {
            let rawLimit = ParserHelpers.finiteDouble(spend["limitCents"] ?? spend["individualLimit"])
            // Anysphere Connect-RPC uses Int32.max (2_147_483_647) to represent unlimited individual cap.
            let limitCents = rawLimit.flatMap { ($0 > 0 && $0 < 2_000_000_000) ? $0 : nil }
            let spendRenewal = ParserHelpers.isoDate(spend["resetTimestampMs"] ?? spend["billingCycleEndMs"]) ?? renewalAt
            if let lim = limitCents {
                let pct = max(0, min(100, usedCents / lim * 100.0))
                balances.append(QuotaBalance(
                    label: "Additional usage",
                    value: String(format: "$%.2f / $%.0f", usedCents / 100.0, lim / 100.0),
                    usedPercent: pct,
                    footnote: spendRenewal.map { "Cycle renews \($0.formatted(date: .abbreviated, time: .omitted))" }
                ))
            } else if usedCents > 0 {
                balances.append(QuotaBalance(
                    label: "Additional usage",
                    value: String(format: "$%.2f", usedCents / 100.0),
                    usedPercent: nil,
                    footnote: "On-demand spend"
                ))
            }
        }

        // Banked free resets when reported by Grok Bot
        if let rawResets = d["bankedResets"] as? [Any] {
            let parsed = rawResets.compactMap { item -> Date? in
                if let dict = item as? [String: Any] {
                    return ParserHelpers.isoDate(dict["expiresAt"] ?? dict["expiresMs"])
                }
                return ParserHelpers.isoDate(item)
            }.sorted()
            if !parsed.isEmpty { bankedDates = parsed }
        }

        if isUnified {
            notes.append("Unified xAI billing pool — shared with Grok Build (deduplicated in fleet totals)")
        }

        guard !windows.isEmpty || !balances.isEmpty else {
            return .status(.failed, issue: "Grok Bot reported no verifiable quota")
        }

        let isPaid = !plan.isEmpty && !plan.lowercased().contains("free")
        return ParsedProviderReading(
            status: .ok,
            plan: plan,
            headlineIndex: windows.isEmpty ? nil : 0,
            windows: windows,
            balances: balances,
            notes: notes,
            measuredAt: now,
            subscriptionRenewalAt: isPaid ? renewalAt : nil,
            promoExpiresAt: promoExpiry,
            bankedResets: bankedDates,
            billingPoolID: isUnified ? "xai-unified" : nil
        )
    }

    private static func formatPlan(grokLabel: String?, planName: String?, isUnified: Bool) -> String {
        if let g = grokLabel?.trimmingCharacters(in: .whitespacesAndNewlines), !g.isEmpty { return g }
        if let p = planName?.trimmingCharacters(in: .whitespacesAndNewlines), !p.isEmpty { return p }
        return isUnified ? "SuperGrok" : ""
    }
}

// MARK: - Amp CLI parser (`amp usage`)

/// Parses Sourcegraph Amp CLI (`amp usage`) output.
/// Hard invariants enforced:
/// - Signed-out (`Invalid or missing API key` / `amp login`) returns `.signedOut`.
/// - Missing numeric denominator or balance returns `.failed`, never 0% or available.
public enum AmpUsageParser {
    public static func parse(_ rawOutput: String, now: Date = Date(), timeZone: TimeZone = .current) -> ParsedProviderReading {
        let cleaned = ParserHelpers.stripANSI(rawOutput).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return .status(.failed, issue: "amp gave no usage output") }
        if ParserHelpers.looksSignedOut(cleaned) { return .status(.signedOut) }

        if cleaned.hasPrefix("{"), let data = cleaned.data(using: .utf8),
           let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
            return parseJSON(obj, now: now)
        }

        let lines = cleaned.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }
        var plan = ""
        var windows: [ParsedProviderWindow] = []
        var balances: [QuotaBalance] = []
        let notes: [String] = []

        for line in lines {
            let lower = line.lowercased()
            if plan.isEmpty {
                if lower.contains("amp free") || lower.contains("free tier") { plan = "Amp Free" }
                else if lower.contains("enterprise") { plan = "Amp Enterprise" }
                else if lower.contains("team") { plan = "Amp Team" }
                else if lower.contains("pro") { plan = "Amp Pro" }
            }

            // Dollar ratio: "$6.50 / $10.00 remaining" or "$3.50 / $10.00 used"
            if let m = dollarRatio(line) {
                let isRemaining = lower.contains("remaining") || lower.contains("left")
                let rem = isRemaining ? m.numerator : max(0, m.denominator - m.numerator)
                let usedPct = max(0, min(100, (1.0 - rem / m.denominator) * 100.0))
                let isDaily = lower.contains("daily") || lower.contains("day") || lower.contains("free")
                let reset = ParserHelpers.naturalDate(line, now: now, timeZone: timeZone)?.date
                let label = isDaily ? "Daily grant" : "Credit allowance"
                windows.append(ParsedProviderWindow(
                    label: label,
                    shortLabel: isDaily ? "d" : "m",
                    period: isDaily ? .day : .month,
                    usedPercent: usedPct,
                    resetsAt: reset,
                    resetIsDateOnly: reset != nil
                ))
                balances.append(QuotaBalance(
                    label: label,
                    value: String(format: "$%.2f / $%.2f left", rem, m.denominator),
                    usedPercent: usedPct,
                    footnote: lower.contains("replenish") ? line : nil
                ))
            } else if lower.contains("balance") || lower.contains("credits"),
                      let amt = singleDollar(line) {
                balances.append(QuotaBalance(
                    label: lower.contains("paid") || lower.contains("top") ? "Paid credits" : "Credit balance",
                    value: String(format: "$%.2f", amt),
                    usedPercent: nil,
                    footnote: nil
                ))
            }
        }

        guard !windows.isEmpty || !balances.isEmpty else {
            return .status(.failed, issue: "No verifiable credit numbers in amp usage")
        }
        return ParsedProviderReading(
            status: .ok,
            plan: plan,
            headlineIndex: windows.isEmpty ? nil : 0,
            windows: windows,
            balances: balances,
            notes: notes,
            measuredAt: now
        )
    }

    private static func parseJSON(_ obj: [String: Any], now: Date) -> ParsedProviderReading {
        let plan = (obj["plan"] as? String) ?? (obj["tier"] as? String) ?? ""
        var windows: [ParsedProviderWindow] = []
        var balances: [QuotaBalance] = []
        if let total = ParserHelpers.finiteDouble(obj["limit"] ?? obj["total"]), total > 0 {
            let rem = ParserHelpers.finiteDouble(obj["remaining"])
                ?? ParserHelpers.finiteDouble(obj["used"]).map { max(0, total - $0) }
            if let r = rem, r >= 0 {
                let pct = max(0, min(100, (1.0 - min(r, total) / total) * 100.0))
                windows.append(ParsedProviderWindow(
                    label: "Credit allowance", shortLabel: "d", period: .day,
                    usedPercent: pct, resetsAt: ParserHelpers.isoDate(obj["resetsAt"] ?? obj["resets_at"])
                ))
                balances.append(QuotaBalance(
                    label: "Credit allowance",
                    value: String(format: "$%.2f / $%.2f left", min(r, total), total),
                    usedPercent: pct
                ))
            }
        }
        guard !windows.isEmpty || !balances.isEmpty else {
            return .status(.failed, issue: "No verifiable credit numbers in Amp JSON")
        }
        return ParsedProviderReading(status: .ok, plan: plan, headlineIndex: 0, windows: windows, balances: balances, measuredAt: now)
    }

    private static func dollarRatio(_ line: String) -> (numerator: Double, denominator: Double)? {
        let pattern = #"\$([0-9]+(?:\.[0-9]{1,2})?)\s*(?:/|of)\s*\$([0-9]+(?:\.[0-9]{1,2})?)"#
        guard let re = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
              let m = re.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
              let r1 = Range(m.range(at: 1), in: line),
              let r2 = Range(m.range(at: 2), in: line),
              let a = Double(line[r1]), let b = Double(line[r2]),
              a.isFinite, b.isFinite, b > 0, a >= 0, a <= b + 0.01 else { return nil }
        return (min(a, b), b)
    }

    private static func singleDollar(_ line: String) -> Double? {
        guard let re = try? NSRegularExpression(pattern: #"\$([0-9]+(?:\.[0-9]{1,2})?)"#),
              let m = re.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
              let r = Range(m.range(at: 1), in: line),
              let val = Double(line[r]), val.isFinite, val >= 0 else { return nil }
        return val
    }
}

// MARK: - OpenRouter parser (`https://openrouter.ai/api/v1/credits` in isolated WebKit session)

/// Parses OpenRouter's credits & usage payload for multi-model tracking (DeepSeek, Qwen, Kimi, GLM, MiniMax, Llama, etc.).
/// Hard invariants enforced:
/// - `total_credits <= 0` or missing numbers NEVER report 0% used or available.
public enum OpenRouterUsageParser {
    public static func parse(_ d: [String: Any], now: Date = Date()) -> ParsedProviderReading {
        let payload = (d["data"] as? [String: Any]) ?? d
        guard let total = ParserHelpers.finiteDouble(payload["total_credits"]),
              let used = ParserHelpers.finiteDouble(payload["total_usage"]),
              total > 0, used >= 0 else {
            return .status(.failed, issue: "OpenRouter reported no prepaid credit pool")
        }
        let clampedUsed = min(used, total)
        let remaining = max(0, total - clampedUsed)
        let usedPct = max(0, min(100, (clampedUsed / total) * 100.0))

        let window = ParsedProviderWindow(
            label: "Prepaid credits",
            shortLabel: "c",
            period: .other,
            usedPercent: usedPct,
            resetsAt: nil
        )
        let balance = QuotaBalance(
            label: "OpenRouter balance",
            value: String(format: "$%.2f left of $%.2f", remaining, total),
            usedPercent: usedPct,
            footnote: "Multi-model prepaid credit pool"
        )
        let plan = (d["tier"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "Pay-as-you-go"
        return ParsedProviderReading(
            status: .ok,
            plan: plan,
            headlineIndex: 0,
            windows: [window],
            balances: [balance],
            notes: ["Covers DeepSeek, Qwen, Kimi, GLM, MiniMax, Llama & frontier models"],
            measuredAt: now
        )
    }
}

