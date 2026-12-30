import Foundation

/// Quiet hours window during which local refill nudges are muted so they never disturb sleep.
/// Supports both overnight windows (e.g. 22:00 → 08:00) and same-day windows (e.g. 13:00 → 15:00).
public struct QuietHoursPolicy: Codable, Hashable, Sendable {
    public var enabled: Bool
    /// Minutes since midnight (0…1439), default 22:00 (1320).
    public var startMinuteOfDay: Int
    /// Minutes since midnight (0…1439), default 08:00 (480).
    public var endMinuteOfDay: Int

    public init(enabled: Bool = false, startMinuteOfDay: Int = 22 * 60, endMinuteOfDay: Int = 8 * 60) {
        self.enabled = enabled
        self.startMinuteOfDay = Self.clampMinute(startMinuteOfDay)
        self.endMinuteOfDay = Self.clampMinute(endMinuteOfDay)
    }

    public static func clampMinute(_ m: Int) -> Int {
        ((m % 1440) + 1440) % 1440
    }

    public func contains(_ date: Date, calendar: Calendar = .current) -> Bool {
        guard enabled, startMinuteOfDay != endMinuteOfDay else { return false }
        let comps = calendar.dateComponents([.hour, .minute], from: date)
        let minute = (comps.hour ?? 0) * 60 + (comps.minute ?? 0)
        if startMinuteOfDay < endMinuteOfDay {
            return minute >= startMinuteOfDay && minute < endMinuteOfDay
        }
        // Overnight wrap (e.g. 22:00 -> 08:00)
        return minute >= startMinuteOfDay || minute < endMinuteOfDay
    }
}

/// Notification trigger kind for a quota window refill.
public enum RefillAlertKind: String, Codable, Hashable, Sendable, CaseIterable {
    case beforeRefill
    case atRefill
}

/// Per-account/provider and per-window notification preferences.
/// `providerKey` is `"codex"` for single-account providers or an account-scoped key when multi-account is active.
public struct RefillAlertRule: Codable, Hashable, Sendable, Identifiable {
    public var providerKey: String
    public var windowID: String
    public var beforeRefillEnabled: Bool
    public var beforeRefillMinutes: Int
    public var atRefillEnabled: Bool

    public var id: String { "\(providerKey)::\(windowID)" }
    public var hasAnyAlert: Bool { beforeRefillEnabled || atRefillEnabled }

    public init(providerKey: String, windowID: String,
                beforeRefillEnabled: Bool = false, beforeRefillMinutes: Int = 30,
                atRefillEnabled: Bool = false) {
        self.providerKey = providerKey
        self.windowID = windowID
        self.beforeRefillEnabled = beforeRefillEnabled
        self.beforeRefillMinutes = max(1, beforeRefillMinutes)
        self.atRefillEnabled = atRefillEnabled
    }

    public func notificationID(for kind: RefillAlertKind) -> String {
        "room.refill.\(providerKey).\(windowID).\(kind.rawValue)"
    }
}

/// A concrete local notification request planned by `RefillAlertPlanner`.
public struct PlannedRefillNotification: Equatable, Sendable {
    public var identifier: String
    public var dedupeKey: String
    public var providerKey: String
    public var windowID: String
    public var kind: RefillAlertKind
    public var fireDate: Date
    public var title: String
    public var body: String

    public init(identifier: String, dedupeKey: String, providerKey: String, windowID: String,
                kind: RefillAlertKind, fireDate: Date, title: String, body: String) {
        self.identifier = identifier
        self.dedupeKey = dedupeKey
        self.providerKey = providerKey
        self.windowID = windowID
        self.kind = kind
        self.fireDate = fireDate
        self.title = title
        self.body = body
    }
}

/// Persisted ledger preventing duplicate notifications across minor reset-time jitter or repeated sync refreshes.
public struct RefillAlertDedupeLedger: Codable, Equatable, Sendable {
    /// Maps cycle dedupe key -> timestamp when recorded.
    public var recorded: [String: Date]

    public init(recorded: [String: Date] = [:]) {
        self.recorded = recorded
    }

    public func contains(_ key: String) -> Bool {
        recorded[key] != nil
    }

    public mutating func mark(_ key: String, at now: Date) {
        recorded[key] = now
    }

    public mutating func prune(olderThan maxAge: TimeInterval = 14 * 86_400, now: Date) {
        recorded = recorded.filter { now.timeIntervalSince($0.value) <= maxAge }
    }

    /// Rounds `resetsAt` to a 5-minute bucket so 10–30 second server timestamp drift never triggers a duplicate nudge
    /// for the same refill cycle.
    public static func cycleKey(providerKey: String, windowID: String, kind: RefillAlertKind, resetsAt: Date) -> String {
        let raw = (resetsAt.timeIntervalSince1970 / 300.0).rounded()
        let bucket: Int64
        if !raw.isFinite {
            bucket = 0
        } else if raw >= Double(Int64.max / 2) {
            bucket = Int64.max / 2
        } else if raw <= Double(Int64.min / 2) {
            bucket = Int64.min / 2
        } else {
            bucket = Int64(raw)
        }
        return "\(providerKey)|\(windowID)|\(kind.rawValue)|\(bucket)"
    }
}

/// Pure planner that computes exact local notifications to schedule and identifiers to cancel.
/// Enforces every promotion gate invariant:
/// - Independent before-refill and at-refill toggles per account/window.
/// - Exact rescheduling whenever `resetsAt` changes (deterministic identifiers overwrite pending triggers).
/// - Quiet hours suppression (never fires during configured quiet hours).
/// - Stale & reset-passed guard: NEVER schedules or claims replenishment on stale, silent-Mac, failed, or passed windows.
/// - Deduplication via `RefillAlertDedupeLedger` so no duplicate notifications fire for the same reset cycle.
public enum RefillAlertPlanner {
    public struct PlanResult: Equatable, Sendable {
        public var schedule: [PlannedRefillNotification]
        public var cancelIdentifiers: [String]
    }

    public static func plan(
        rules: [RefillAlertRule],
        readingsByKey: [String: ProviderReading],
        quietHours: QuietHoursPolicy,
        dedupe: RefillAlertDedupeLedger,
        macIsSilent: Bool = false,
        now: Date = Date(),
        calendar: Calendar = .current,
        policy: FreshnessPolicy = .standard
    ) -> PlanResult {
        var toSchedule: [PlannedRefillNotification] = []
        var toCancel: [String] = []

        for rule in rules {
            let beforeID = rule.notificationID(for: .beforeRefill)
            let atID = rule.notificationID(for: .atRefill)

            guard let reading = readingsByKey[rule.providerKey],
                  reading.quota.status == .ok,
                  !reading.quota.isCarriedOver,
                  !macIsSilent,
                  reading.freshness(now: now, policy: policy) < .stale,
                  let window = matchingWindow(id: rule.windowID, in: reading.quota),
                  !window.resetIsDateOnly,
                  let resetAt = window.resetsAt,
                  !window.resetPassed(at: now),
                  resetAt > now else {
                toCancel.append(beforeID)
                toCancel.append(atID)
                continue
            }

            // 1. Before-refill nudge
            if rule.beforeRefillEnabled {
                let leadMins = max(1, rule.beforeRefillMinutes)
                let fireDate = resetAt.addingTimeInterval(-Double(leadMins) * 60)
                let key = RefillAlertDedupeLedger.cycleKey(
                    providerKey: rule.providerKey, windowID: rule.windowID, kind: .beforeRefill, resetsAt: resetAt
                )
                if fireDate > now, !quietHours.contains(fireDate, calendar: calendar), !dedupe.contains(key) {
                    let leadText = formatLead(leadMins)
                    let body: String
                    if let left = window.remainingPercent {
                        body = "\(QuotaFormat.percent(left)) left before \(reading.quota.name) \(window.label) refills."
                    } else {
                        body = "\(reading.quota.name) \(window.label) refills in \(leadText)."
                    }
                    toSchedule.append(PlannedRefillNotification(
                        identifier: beforeID,
                        dedupeKey: key,
                        providerKey: rule.providerKey,
                        windowID: rule.windowID,
                        kind: .beforeRefill,
                        fireDate: fireDate,
                        title: "\(reading.quota.name) \(window.label) refills in \(leadText)",
                        body: body
                    ))
                } else {
                    toCancel.append(beforeID)
                }
            } else {
                toCancel.append(beforeID)
            }

            // 2. At-refill nudge (never falsely claims verified replenishment before post-reset sync)
            if rule.atRefillEnabled {
                let fireDate = resetAt
                let key = RefillAlertDedupeLedger.cycleKey(
                    providerKey: rule.providerKey, windowID: rule.windowID, kind: .atRefill, resetsAt: resetAt
                )
                if fireDate > now, !quietHours.contains(fireDate, calendar: calendar), !dedupe.contains(key) {
                    toSchedule.append(PlannedRefillNotification(
                        identifier: atID,
                        dedupeKey: key,
                        providerKey: rule.providerKey,
                        windowID: rule.windowID,
                        kind: .atRefill,
                        fireDate: fireDate,
                        title: "\(reading.quota.name) \(window.label) reset reached",
                        body: "Your scheduled \(window.label.lowercased()) reset time arrived. Open Roomies to confirm fresh quota."
                    ))
                } else {
                    toCancel.append(atID)
                }
            } else {
                toCancel.append(atID)
            }
        }

        return PlanResult(schedule: toSchedule, cancelIdentifiers: toCancel)
    }

    public static func matchingWindow(id windowID: String, in quota: ProviderQuota) -> QuotaWindow? {
        if let exact = quota.windows.first(where: { $0.id == windowID }) { return exact }
        // Legacy AlertWindow compatibility ("fiveHour" / "long")
        if windowID == "fiveHour" { return quota.windows.first { $0.period == .fiveHour } }
        if windowID == "long" {
            return quota.windows.first { $0.period == .week } ?? quota.windows.first { $0.period == .month }
        }
        return nil
    }

    public static func formatLead(_ minutes: Int) -> String {
        let h = minutes / 60, m = minutes % 60
        switch (h, m) {
        case (0, _): return "\(m) min"
        case (_, 0): return h == 1 ? "1 hour" : "\(h) hours"
        default: return "\(h) h \(m) min"
        }
    }
}
