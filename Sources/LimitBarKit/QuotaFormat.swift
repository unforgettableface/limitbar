import Foundation

/// Text for percentages, resets and ages, identical on every surface.
public enum QuotaFormat {
    /// "42%"; 99.6 % never reads as 100 % (the Mac's rule); nil → "—".
    public static func percent(_ v: Double?) -> String {
        guard let v else { return "—" }
        return "\(percentNumber(v))%"
    }
    public static func percentNumber(_ v: Double) -> Int {
        let r = v.rounded()
        return Int(r >= 100 && v < 100 ? 99 : r)
    }

    /// "Resets in 3h 12m", "Expires in 2d 4h" (for expiring promo/bonus credits), or "Reset since last reading".
    public static func reset(_ w: QuotaWindow, now: Date, calendar: Calendar = .current,
                             locale: Locale = .current) -> String? {
        guard let r = w.resetsAt else { return nil }
        let isExpiringCredit = w.period == .credit && (w.label.localizedCaseInsensitiveContains("bonus")
            || w.label.localizedCaseInsensitiveContains("promo")
            || w.label.localizedCaseInsensitiveContains("expir"))
        let verb = isExpiringCredit ? "Expires" : "Resets"
        let passedText = isExpiringCredit ? "Expired since last reading" : "Reset since last reading"
        if w.resetPassed(at: now) { return passedText }
        if w.resetIsDateOnly {
            let f = DateFormatter(); f.calendar = calendar; f.locale = locale; f.timeZone = calendar.timeZone
            f.setLocalizedDateFormatFromTemplate("EEE MMM d")
            return "\(verb) \(f.string(from: r))"
        }
        return "\(verb) in \(duration(r.timeIntervalSince(now)))"
    }

    /// Compact countdown: "45m", "3h 12m", "2d 4h".
    public static func duration(_ seconds: TimeInterval) -> String {
        let s = max(0, Int(seconds.rounded()))
        let d = s / 86_400, h = (s % 86_400) / 3600, m = (s % 3600) / 60
        if d > 0 { return h > 0 ? "\(d)d \(h)h" : "\(d)d" }
        if h > 0 { return m > 0 ? "\(h)h \(m)m" : "\(h)h" }
        return m > 0 ? "\(m)m" : "<1m"
    }

    /// "just now", "4 min ago", "2 h ago", "3 days ago", or "clock ahead +…" when future-skewed.
    public static func age(_ date: Date, now: Date) -> String {
        let futureSkew = date.timeIntervalSince(now)
        if futureSkew > FreshnessPolicy.standard.maxFutureSkew {
            return "clock ahead +\(duration(futureSkew))"
        }
        let s = max(0, now.timeIntervalSince(date))
        switch s {
        case ..<60: return "just now"
        case ..<3600: return "\(Int(s / 60)) min ago"
        case ..<86_400: return "\(Int(s / 3600)) h ago"
        default:
            let d = Int(s / 86_400)
            return d == 1 ? "1 day ago" : "\(d) days ago"
        }
    }

    /// Plain-language status for providers without numbers.
    public static func status(_ p: ProviderQuota) -> String {
        switch p.status {
        case .ok: return p.windows.isEmpty ? "No limits reported" : "OK"
        case .missing: return "Not installed on the Mac"
        case .untrusted: return "Not run on the Mac (unsafe install)"
        case .signedOut: return "Signed out on the Mac"
        case .failed: return "The Mac couldn't read it"
        case .expired: return "Session expired on the Mac — sign in again"
        case .disabled: return "Turned off on the Mac"
        case .unavailable: return "Usage unavailable"
        case .unknown: return "Unknown state"
        }
    }

    /// VoiceOver sentence for one window: "Claude 5-hour: 42 percent used, resets in 3 hours 12 minutes."
    public static func accessibility(_ p: ProviderQuota, _ w: QuotaWindow, freshness: Freshness, now: Date) -> String {
        var parts = ["\(p.name) \(w.label)"]
        if w.resetPassed(at: now) {
            parts.append("reset since the last reading")
        } else if let u = w.usedPercent {
            parts.append("\(percentNumber(u)) percent used")
            if let r = reset(w, now: now) { parts.append(r.lowercased()) }
        } else {
            parts.append("no percentage reported")
        }
        switch freshness {
        case .fresh: break
        case .aging: parts.append("reading from \(age(p.measuredAt ?? now, now: now))")
        case .stale: parts.append("last known value, \(age(p.measuredAt ?? now, now: now))")
        case .unavailable: parts.append(status(p))
        }
        return parts.joined(separator: ", ")
    }
}
