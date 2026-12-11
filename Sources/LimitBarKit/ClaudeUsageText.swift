import Foundation

/// The pure part of reading `claude -p /usage`: one limit line's percent and reset time.
///
/// Lines look like
///   `Current week (all models): 63% used · resets Dec 11 at 6pm (America/New_York)` (older CLIs), or
///   `Current week (all models): 63% used · day 7 of 7 · resets Dec 11 at 6pm (America/New_York)` (newer ones,
///   which put a progress part between the percent and the reset).
public enum ClaudeUsageText {
    public struct Line: Equatable, Sendable {
        public let used: Double
        public let resetsAt: Date?
    }

    /// The line that starts with `title` (e.g. "Current session"), or nil when there is none.
    public static func line(_ title: String, in text: String, now: Date = Date()) -> Line? {
        // Any "· …" parts may sit between "used" and "· resets …" (no newline crossed).
        let pat = NSRegularExpression.escapedPattern(for: title)
            + #":\s*(\d+(?:\.\d+)?)%\s*used(?:[^\n]*?·\s*resets\s+([^(\n]+?)\s*\(([^)\n]+)\))?"#
        guard let re = try? NSRegularExpression(pattern: pat),
              let m = re.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let r1 = Range(m.range(at: 1), in: text), let used = Double(text[r1]) else { return nil }
        var reset: Date?
        if let r2 = Range(m.range(at: 2), in: text), let r3 = Range(m.range(at: 3), in: text) {
            reset = parseReset(String(text[r2]), tz: String(text[r3]), now: now)
        }
        return Line(used: used, resetsAt: reset)
    }

    /// "Oct 21 at 9:10pm" / "Oct 24 at 11pm" in the given zone; the year is the next occurrence.
    public static func parseReset(_ s: String, tz: String, now: Date = Date()) -> Date? {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: tz) ?? .current
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = f.timeZone
        let year = cal.component(.year, from: now)
        let clean = s.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: " at ", with: " ").uppercased()
        for fmt in ["MMM d h:mma yyyy", "MMM d ha yyyy", "MMM d H:mm yyyy"] {
            f.dateFormat = fmt
            for y in [year, year + 1] {
                if let d = f.date(from: "\(clean) \(y)"), d > now.addingTimeInterval(-86400) { return d }
            }
        }
        return nil
    }
}
