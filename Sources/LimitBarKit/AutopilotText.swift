import Foundation

// Shared, explicit wording for the Limits card, VoiceOver and the read-only CLI.
extension RouteScore {
    public var summary: String {
        "\(total) points · \(fit) fit + \(headroom) headroom + \(expiry) expiry + \(evidence) confidence"
    }
}

extension QuotaRoute {
    public var modelExplanation: String {
        switch modelSource {
        case .quotaGroup: "Model group reported with this quota."
        case .recentUsage: "Model seen in Usage over the last 7 days. Check availability."
        case .providerDefault: "Use the provider default. No model-specific reading."
        }
    }
}

extension WindowForecast {
    public var paceText: String {
        guard let pace else { return "No pace yet" }
        let number = pace == 0 ? "0" : pace < 0.1 ? "<0.1" : pace.formatted(.number.precision(.fractionLength(0...1)))
        return "\(number) pts/h"
    }

    public var basisText: String {
        switch basis {
        case .observed: "\(sampleCount) readings over \(QuotaFormat.duration(span))"
        case .windowAverage: "Estimated from \(QuotaFormat.duration(span)) elapsed"
        case .snapshot: "Snapshot only"
        }
    }

    public func detail(now: Date) -> String {
        var parts = [label, "\(QuotaFormat.percent(remaining)) left", paceText, basisText]
        if let resetsAt {
            parts.append(dateOnly ? "Reset day only" : "Reset in \(QuotaFormat.duration(resetsAt.timeIntervalSince(now)))")
        } else {
            parts.append("Reset unknown")
        }
        return parts.joined(separator: " · ")
    }
}

extension QuotaEvent {
    public var subject: String {
        let group = window?.replacingOccurrences(of: " Models", with: "")
        return [provider, group].compactMap { $0 }.joined(separator: " ")
    }

    public var outcome: String {
        switch kind {
        case .exhaustion: return "Likely empty"
        case .reset:
            if let unused, unused >= 1 { return "Reset · ~\(QuotaFormat.percent(unused)) unused" }
            return "Resets"
        case .bankedExpiry:
            let countText = (count ?? 0) > 1 ? " ×\(count ?? 1)" : ""
            return lastKnown ? "Check banked\(countText)" : "Banked\(countText) expires"
        }
    }

    public func when(now: Date) -> String {
        guard dateOnly else { return QuotaFormat.duration(date.timeIntervalSince(now)) }
        let zone = timeZoneID.flatMap(TimeZone.init(identifier:)) ?? .gmt
        var format = Date.FormatStyle.dateTime.month(.abbreviated).day()
        format.timeZone = zone
        return date.formatted(format)
    }
}
