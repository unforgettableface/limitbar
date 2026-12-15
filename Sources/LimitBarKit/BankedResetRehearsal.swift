import Foundation

/// Advisory only. Explicit fixture inputs; no provider credentials, automation, or reset operation.
public enum BankedResetRehearsal {
    public struct Voucher: Equatable, Sendable {
        public let name: String
        public let expiresAt: Date
        public init(_ name: String, expiresAt: Date) {
            self.name = name
            self.expiresAt = expiresAt
        }
    }

    public struct Reading: Equatable, Sendable {
        public let sessionUsed: Double?
        public let weeklyUsed: Double?
        public let at: Date
        public init(sessionUsed: Double?, weeklyUsed: Double?, at: Date) {
            self.sessionUsed = sessionUsed
            self.weeklyUsed = weeklyUsed
            self.at = at
        }
    }

    public struct Report: Equatable, Sendable {
        public let disposition: String
        public let nowCase: String
        public let waitCase: String
        public let evidence: String
    }

    /// Compares explicit options under a both-full policy. A routine rollover does not imply fresh
    /// weekly quota, and the second voucher is never treated as automatically available for this job.
    public static func compare(now: Date, reading: Reading?, first: Voucher?, second: Voucher?,
                               recurring: Date?, job: QuotaTask?) -> Report {
        let live = [first, second].compactMap { $0 }.filter { $0.expiresAt > now }
            .sorted { $0.expiresAt < $1.expiresAt }
        let active = live.first
        let pending = live.dropFirst().first
        let available = active.map { "\($0.name) expires in \(QuotaFormat.duration($0.expiresAt.timeIntervalSince(now)))." }
            ?? "No unexpired voucher."
        let preserved = pending.map { " \($0.name) stays separate and expires in \(QuotaFormat.duration($0.expiresAt.timeIntervalSince(now)))." } ?? ""
        let wait: String
        if let recurring, recurring > now {
            let eta = QuotaFormat.duration(recurring.timeIntervalSince(now))
            if let active, recurring >= active.expiresAt {
                wait = "Routine session refill in \(eta), at or after \(active.name) expires. Weekly capacity remains unknown."
            } else {
                wait = "Routine session refill in \(eta). Recheck both limits then; this alone does not clear the weekly cap."
            }
        } else {
            wait = "No verified future routine refill; waiting time is unknown."
        }
        let evidence = available + preserved
        func result(_ headline: String, _ nowCase: String, _ detail: String = "") -> Report {
            Report(disposition: headline, nowCase: nowCase, waitCase: wait, evidence: evidence + detail)
        }
        guard let active else { return result("No voucher to use", "Use now is unavailable.") }
        guard let reading, reading.at <= now, now.timeIntervalSince(reading.at) <= 300,
              let session = reading.sessionUsed.flatMap(QuotaWindow.validPercent),
              let week = reading.weeklyUsed.flatMap(QuotaWindow.validPercent)
        else { return result("Refresh before deciding", "Use now cannot be evaluated without both fresh readings.") }
        let measured = " Session \(Int(session))% used; weekly \(Int(week))% used."
        guard let job else { return result("Keep the voucher for useful work", "No queued job justifies using it now.", measured) }
        let required = job.reserve
        let headroom = min(100 - session, 100 - week)
        if headroom >= Double(required) {
            return result("Try the current allowance", "The observed \(Int(headroom)) points of headroom meet this job’s \(required)-point planning hold.", measured)
        }
        guard session == 100 && week == 100 else {
            return result("Hold under the both-full rule",
                          "The \(required)-point hold does not fit, but both limits are not full. Defer or choose another route.", measured)
        }
        return result("Use-now is an eligible option",
                      "Both limits are full and a \(job.title.lowercased()) job is queued. \(active.name) is the first unexpired voucher; benefit is not guaranteed until a new reading.", measured)
    }
}
