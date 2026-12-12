import Foundation

/// Reads a banked reset's deadline typed in plain words: "Dec 15 11:59 PM", "tomorrow at 5pm", "in 3 days",
/// "3d 11h", "2 resets Friday 6pm".
public struct ResetPhrase: Equatable, Sendable {
    public var date: Date
    public var count: Int
    /// No time was typed, so the deadline is the last minute of that day.
    public var assumedEndOfDay: Bool

    public enum Failure: Error, Equatable { case notUnderstood, alreadyPassed }

    public static func parse(_ input: String, now: Date = Date(), calendar cal: Calendar = .current) -> Result<Self, Failure> {
        var text = input.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.count <= 120 else { return .failure(.notUnderstood) }
        let count = takeCount(&text)
        func done(_ d: Date, endOfDay: Bool = false) -> Result<Self, Failure> {
            d > now ? .success(Self(date: d, count: count, assumedEndOfDay: endOfDay)) : .failure(.alreadyPassed)
        }

        // A plain span, as the app itself writes countdowns: "in 20 hours", "3 d 11 h left".
        let unit = #"(\d{1,4})\s*(weeks?|w|days?|d|hours?|hrs?|h|minutes?|mins?|m)\b"#
        if text.range(of: #"^(in\s+)?(\#(unit)(\s|,|and\b)*)+(left|from now)?$"#, options: .regularExpression) != nil {
            return done(now.addingTimeInterval(matches(unit, in: text).reduce(0) { $0 + seconds($1[1], $1[2]) }))
        }
        // "in 3 days at 5pm": turn the days into a date, then read the rest as usual.
        if let m = matches(#"\bin\s+(\d{1,3})\s+(weeks?|days?)\b"#, in: text).first,
           let day = cal.date(byAdding: .day, value: Int(seconds(m[1], m[2]) / 86_400), to: now) {
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX"); f.calendar = cal; f.timeZone = cal.timeZone
            f.dateFormat = "MMMM d, yyyy"
            text = text.replacingOccurrences(of: m[0], with: f.string(from: day))
        }

        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.date.rawValue),
              let hit = detector.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)), var date = hit.date else {
            return .failure(.notUnderstood)
        }
        let has = { (p: String) in text.range(of: p, options: .regularExpression) != nil }
        let timed = has(#"\d\s*[ap]\.?m\b|\d{1,2}:\d{2}|\bnoon\b|\bmidnight\b|\bat\s+\d{1,2}\b"#)
        if !timed {
            guard let end = cal.date(bySettingHour: 23, minute: 59, second: 0, of: date) else { return .failure(.notUnderstood) }
            date = end
        }
        if date <= now {
            let month = has(#"\b(jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)|\d/\d"#)
            let weekday = has(#"\b(mon|tue|wed|thu|fri|sat|sun)"#)
            if has(#"\b(20\d\d|yesterday|last|ago)\b"#) { return .failure(.alreadyPassed) }
            let rolled = month ? cal.date(byAdding: .year, value: 1, to: date)
                : cal.date(byAdding: .day, value: weekday ? 7 : 1, to: date)
            // "Jan 3" typed in December is next month; "Dec 10" typed on Dec 12 has simply passed.
            guard let r = rolled, r.timeIntervalSince(now) < 120 * 86_400, weekday || month || !has(#"\btoday\b|\btonight\b"#) else {
                return .failure(.alreadyPassed)
            }
            date = r
        }
        return done(date, endOfDay: !timed)
    }

    /// "2 resets", "two resets", "x2", "2x" → 2, removed from the text so it can't be read as a day or an hour.
    private static func takeCount(_ text: inout String) -> Int {
        let words = ["one": 1, "two": 2, "three": 3, "four": 4, "five": 5]
        for p in [#"\b(\d{1,2}|one|two|three|four|five)\s+(?:banked\s+|free\s+)?resets?\b"#, #"[x×]\s*(\d{1,2})\b"#, #"\b(\d{1,2})\s*[x×](?!\w)"#] {
            guard let m = matches(p, in: text).first, let n = words[m[1]] ?? Int(m[1]), (1...99).contains(n) else { continue }
            text = text.replacingOccurrences(of: m[0], with: " ").trimmingCharacters(in: CharacterSet(charactersIn: " ,;:-·"))
            return n
        }
        return 1
    }

    private static func seconds(_ n: String, _ unit: String) -> TimeInterval {
        let each: TimeInterval = switch unit.first { case "w": 7 * 86_400; case "d": 86_400; case "h": 3600; default: 60 }
        return (Double(n) ?? 0) * each
    }

    private static func matches(_ pattern: String, in text: String) -> [[String]] {
        guard let re = try? NSRegularExpression(pattern: pattern) else { return [] }
        return re.matches(in: text, range: NSRange(text.startIndex..., in: text)).map { m in
            (0..<m.numberOfRanges).map { Range(m.range(at: $0), in: text).map { String(text[$0]) } ?? "" }
        }
    }
}
