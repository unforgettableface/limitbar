import ActivityKit
import Foundation
import LimitBarKit
import UserNotifications

/// Legacy window bucket kept for migration and backwards compatibility with existing swipe/alert callers.
enum AlertWindow: String, Codable, CaseIterable, Hashable {
    case fiveHour, long, day, credit, other

    var title: String {
        switch self {
        case .fiveHour: "5-hour window"
        case .long: "Weekly / monthly"
        case .day: "Daily"
        case .credit: "Credits"
        case .other: "Other"
        }
    }

    func window(in q: ProviderQuota) -> QuotaWindow? {
        switch self {
        case .fiveHour: return q.windows.first { $0.period == .fiveHour }
        case .long: return q.windows.first { $0.period == .week } ?? q.windows.first { $0.period == .month }
        case .day: return q.windows.first { $0.period == .day }
        case .credit: return q.windows.first { $0.period == .credit }
        case .other: return q.windows.first { $0.period == .other }
        }
    }
}

struct ResetAlert: Codable, Hashable, Identifiable {
    var provider: String
    var window: AlertWindow
    var leadMinutes: Int
    var id: String { "room.alert.\(provider).\(window.rawValue)" }
}

/// Single ActivityKit & local notification engine for Roomies on iPhone/iPad:
/// - Per-window Dynamic Island & Lock Screen Live Activity countdowns (`live`, `liveWindowByProvider`, `colors`)
/// - Independent per-window Before-Refill & At-Refill notifications (`refillRules`)
/// - Quiet hours suppression, exact rescheduling on reset-time updates, stale-data guard, and cycle deduplication
/// - Banked reset multi-reminders (`bankedReminders`)
@MainActor
final class RoomTracking: ObservableObject {
    static let shared = RoomTracking()

    @Published private(set) var live: [String] = []                             // provider keys, in order added
    @Published private(set) var liveWindowByProvider: [String: String] = [:]    // provider key -> pinned windowID
    @Published private(set) var colors: [String: RingColor] = [:]
    @Published private(set) var refillRules: [String: RefillAlertRule] = [:]    // rule.id -> rule
    @Published private(set) var quietHours = QuietHoursPolicy()
    @Published private(set) var dedupeLedger = RefillAlertDedupeLedger()
    @Published private(set) var quotaAlerts: Set<String> = []
    private var lowQuotaWindows: [String: [String]] = [:]
    @Published private(set) var bankedReminders = ResetReminderSelections()
    @Published var message: String?

    /// Legacy mirror retained for backwards compatibility with older callers.
    var alerts: [String: ResetAlert] {
        var out: [String: ResetAlert] = [:]
        for rule in refillRules.values where rule.hasAnyAlert {
            if rule.windowID == "fiveHour" || rule.windowID.contains("5-hour") || rule.windowID.contains("5h") {
                let a = ResetAlert(provider: rule.providerKey, window: .fiveHour,
                                   leadMinutes: rule.beforeRefillEnabled ? rule.beforeRefillMinutes : 0)
                out[a.id] = a
            } else {
                let a = ResetAlert(provider: rule.providerKey, window: .long,
                                   leadMinutes: rule.beforeRefillEnabled ? rule.beforeRefillMinutes : 0)
                out[a.id] = a
            }
        }
        return out
    }

    private let defaults = UserDefaults.standard
    private var lastReadings: [ProviderReading] = []
    private var lastMacIsSilent = false
    /// Maps pending notification identifier -> cycle dedupe key + planned fire date so we record delivered cycles cleanly.
    private var scheduledCycles: [String: ScheduledCycleRecord] = [:]

    private struct ScheduledCycleRecord: Codable, Equatable {
        var dedupeKey: String
        var fireDate: Date
    }

    private init() {
        live = defaults.stringArray(forKey: "room.live") ?? []
        liveWindowByProvider = (defaults.dictionary(forKey: "room.liveWindows.v1") as? [String: String]) ?? [:]
        colors = (defaults.data(forKey: "room.colors")).flatMap { try? JSONDecoder().decode([String: RingColor].self, from: $0) } ?? [:]
        if let qhData = defaults.data(forKey: "room.quietHours.v1"),
           let qh = try? JSONDecoder().decode(QuietHoursPolicy.self, from: qhData) {
            quietHours = qh
        }
        if let ledData = defaults.data(forKey: "room.refillDedupe.v1"),
           let led = try? JSONDecoder().decode(RefillAlertDedupeLedger.self, from: ledData) {
            dedupeLedger = led
        }
        if let scData = defaults.data(forKey: "room.scheduledCycles.v1"),
           let sc = try? JSONDecoder().decode([String: ScheduledCycleRecord].self, from: scData) {
            scheduledCycles = sc
        }
        quotaAlerts = Set(defaults.stringArray(forKey: "room.quotaAlerts") ?? [])
        lowQuotaWindows = (defaults.dictionary(forKey: "room.lowQuotaWindows") as? [String: [String]]) ?? [:]
        if let rulesData = defaults.data(forKey: "room.refillRules.v2"),
           let list = try? JSONDecoder().decode([RefillAlertRule].self, from: rulesData) {
            refillRules = Dictionary(uniqueKeysWithValues: list.map { ($0.id, $0) })
        } else if let legacyData = defaults.data(forKey: "room.alerts"),
                  let legacyList = try? JSONDecoder().decode([ResetAlert].self, from: legacyData) {
            // Migrate legacy v1 single-lead ResetAlerts to v2 independent before/at rules without losing user settings.
            var migrated: [String: RefillAlertRule] = [:]
            for a in legacyList {
                let rule = RefillAlertRule(
                    providerKey: a.provider,
                    windowID: a.window.rawValue,
                    beforeRefillEnabled: a.leadMinutes > 0,
                    beforeRefillMinutes: max(5, a.leadMinutes > 0 ? a.leadMinutes : 30),
                    atRefillEnabled: a.leadMinutes == 0
                )
                migrated[rule.id] = rule
            }
            refillRules = migrated
            save()
        }
        if let remData = defaults.data(forKey: "room.bankedReminders.v1"),
           let decoded = try? JSONDecoder().decode(ResetReminderSelections.self, from: remData) {
            bankedReminders = decoded
        }
        // An activity the system ended (or that outlived a reinstall) no longer counts as live.
        if Activity<RoomActivityAttributes>.activities.isEmpty, !live.isEmpty { live = []; save() }
    }

    // MARK: colour

    func color(_ id: ProviderID) -> RingColor { colors[id.rawValue] ?? .default(for: id.vendorID) }

    func setColor(_ c: RingColor, for id: ProviderID) {
        colors[id.rawValue] = c
        save()
        Task { await updateActivity() }
    }

    // MARK: Live Activity (per-provider & per-window countdown)

    func isLive(_ id: ProviderID) -> Bool { live.contains(id.rawValue) }

    func pinnedWindowID(for id: ProviderID) -> String? { liveWindowByProvider[id.rawValue] }

    func isLive(_ id: ProviderID, windowID: String) -> Bool {
        guard live.contains(id.rawValue) else { return false }
        if let pinned = liveWindowByProvider[id.rawValue] {
            return pinned == windowID
        }
        guard let r = lastReadings.first(where: { $0.id == id }) else { return false }
        return (r.quota.headline ?? r.quota.windows.first)?.id == windowID
    }

    func toggleLive(_ id: ProviderID) {
        setLive(id, windowID: liveWindowByProvider[id.rawValue], enabled: !isLive(id))
    }

    func toggleLive(_ id: ProviderID, windowID: String) {
        if isLive(id, windowID: windowID) {
            setLive(id, windowID: nil, enabled: false)
        } else {
            setLive(id, windowID: windowID, enabled: true)
        }
    }

    func setLive(_ id: ProviderID, windowID: String?, enabled: Bool) {
        let key = id.rawValue
        if !enabled {
            live.removeAll { $0 == key }
            liveWindowByProvider[key] = nil
        } else {
            guard ActivityAuthorizationInfo().areActivitiesEnabled else {
                message = "Live Activities are off for Roomies. Turn them on in Settings → Roomies."
                return
            }
            if !live.contains(key) {
                guard live.count < RoomActivityAttributes.maxRings else {
                    message = "Up to \(RoomActivityAttributes.maxRings) providers can be live at once. Stop one first."
                    return
                }
                live.append(key)
            }
            liveWindowByProvider[key] = windowID
        }
        save()
        Task { await updateActivity() }
    }

    static func activityRing(id: String, reading r: ProviderReading, now: Date,
                             ringColor: RingColor, preferredWindowID: String? = nil) -> RoomActivityAttributes.Ring {
        let q = r.quota
        let w: QuotaWindow? = {
            if let pref = preferredWindowID, let exact = RefillAlertPlanner.matchingWindow(id: pref, in: q) {
                return exact
            }
            return q.headline ?? q.windows.first
        }()
        let passed = w?.resetPassed(at: now) ?? false
        let resetText = !passed && w?.resetIsDateOnly == true ? w.flatMap { QuotaFormat.reset($0, now: now) } : nil
        return .init(id: id, name: q.name, window: passed ? "Reset" : (w?.label ?? ""),
                     windowID: w?.id,
                     usedPercent: passed ? nil : w?.usedPercent, resetsAt: passed ? nil : w?.effectiveReset,
                     resetText: resetText,
                     color: ringColor, stale: r.freshness(now: now) >= .stale,
                     takenAt: q.measuredAt ?? r.generatedAt)
    }

    private func rings() -> [RoomActivityAttributes.Ring] {
        let now = Date()
        return live.compactMap { id in
            guard let r = lastReadings.first(where: { $0.id.rawValue == id }) else { return nil }
            return Self.activityRing(id: id, reading: r, now: now, ringColor: color(r.id),
                                     preferredWindowID: liveWindowByProvider[id])
        }
    }

    private func updateActivity() async {
        let rings = rings()
        let current = Activity<RoomActivityAttributes>.activities
        let state = RoomActivityAttributes.ContentState(rings: rings)
        let content = ActivityContent(state: state, staleDate: state.nextChange(after: Date()))
        if rings.isEmpty {
            for a in current { await a.end(nil, dismissalPolicy: .immediate) }
            return
        }
        if let a = current.first {
            await a.update(content)
            for extra in current.dropFirst() { await extra.end(nil, dismissalPolicy: .immediate) }
        } else {
            do {
                _ = try Activity.request(attributes: RoomActivityAttributes(), content: content)
            } catch {
                message = "Couldn't start the Live Activity: \(error.localizedDescription)"
            }
        }
    }

    // MARK: per-window refill alerts (before refill, at refill, quiet hours, dedupe)

    func rule(for id: ProviderID, windowID: String) -> RefillAlertRule {
        let exact = RefillAlertRule(providerKey: id.rawValue, windowID: windowID)
        if let existing = refillRules[exact.id] { return existing }
        // Check legacy AlertWindow key fallback so migrated rules pre-populate the sheet cleanly.
        if let reading = lastReadings.first(where: { $0.id == id }) {
            for legacy in AlertWindow.allCases {
                if legacy.window(in: reading.quota)?.id == windowID,
                   let found = refillRules["\(id.rawValue)::\(legacy.rawValue)"] {
                    return RefillAlertRule(
                        providerKey: id.rawValue,
                        windowID: windowID,
                        beforeRefillEnabled: found.beforeRefillEnabled,
                        beforeRefillMinutes: found.beforeRefillMinutes,
                        atRefillEnabled: found.atRefillEnabled
                    )
                }
            }
        }
        return exact
    }

    func hasAnyAlert(for id: ProviderID) -> Bool {
        quotaAlerts.contains(id.rawValue)
            || refillRules.values.contains { $0.providerKey == id.rawValue && $0.hasAnyAlert }
    }

    func hasAlert(for id: ProviderID, windowID: String) -> Bool {
        rule(for: id, windowID: windowID).hasAnyAlert
    }

    func setRefillRule(_ rule: RefillAlertRule) async {
        if rule.hasAnyAlert {
            let granted = await requestNotificationPermissionIfNeeded()
            guard granted else { return }
        }
        // Remove any legacy AlertWindow duplicate for the same provider+window.
        if let reading = lastReadings.first(where: { $0.id.rawValue == rule.providerKey }) {
            for legacy in AlertWindow.allCases where legacy.window(in: reading.quota)?.id == rule.windowID {
                let legacyKey = "\(rule.providerKey)::\(legacy.rawValue)"
                if legacyKey != rule.id, let old = refillRules.removeValue(forKey: legacyKey) {
                    UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [
                        old.notificationID(for: .beforeRefill),
                        old.notificationID(for: .atRefill),
                        "room.alert.\(rule.providerKey).\(legacy.rawValue)",
                    ])
                }
            }
        }
        if rule.hasAnyAlert {
            refillRules[rule.id] = rule
        } else {
            refillRules[rule.id] = nil
            UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [
                rule.notificationID(for: .beforeRefill),
                rule.notificationID(for: .atRefill),
            ])
        }
        save()
        await scheduleRefillAlerts()
    }

    func setQuietHours(_ policy: QuietHoursPolicy) {
        quietHours = policy
        save()
        Task { await scheduleRefillAlerts() }
    }

    // Legacy helpers kept for callers using AlertWindow
    func alert(_ id: ProviderID, _ w: AlertWindow) -> ResetAlert? {
        alerts[ResetAlert(provider: id.rawValue, window: w, leadMinutes: 0).id]
    }

    func setAlert(_ a: ResetAlert) async {
        let resolvedWindowID: String = {
            if let r = lastReadings.first(where: { $0.id.rawValue == a.provider }),
               let w = a.window.window(in: r.quota) {
                return w.id
            }
            return a.window.rawValue
        }()
        let rule = RefillAlertRule(
            providerKey: a.provider,
            windowID: resolvedWindowID,
            beforeRefillEnabled: a.leadMinutes > 0,
            beforeRefillMinutes: max(1, a.leadMinutes > 0 ? a.leadMinutes : 30),
            atRefillEnabled: a.leadMinutes == 0
        )
        await setRefillRule(rule)
    }

    func removeAlert(_ id: ProviderID, _ w: AlertWindow) {
        let resolvedWindowID = lastReadings.first(where: { $0.id == id })
            .flatMap { w.window(in: $0.quota)?.id } ?? w.rawValue
        let key = "\(id.rawValue)::\(resolvedWindowID)"
        let legacyKey = "\(id.rawValue)::\(w.rawValue)"
        var idsToRemove = ["room.alert.\(id.rawValue).\(w.rawValue)"]
        for k in [key, legacyKey] {
            if let old = refillRules.removeValue(forKey: k) {
                idsToRemove.append(old.notificationID(for: .beforeRefill))
                idsToRemove.append(old.notificationID(for: .atRefill))
            }
        }
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: idsToRemove)
        save()
    }

    private func requestNotificationPermissionIfNeeded() async -> Bool {
        #if DEBUG
        if ScreenshotData.isOn || ProcessInfo.processInfo.arguments.contains("-RoomiesOfflineUITest") {
            return true
        }
        #endif
        let center = UNUserNotificationCenter.current()
        let granted = (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
        if !granted {
            message = "Notifications are off for Roomies. Turn them on in Settings → Notifications → Roomies."
        }
        return granted
    }

    /// Reconciles delivered refill notifications into the dedupe ledger and reschedules all active rules via `RefillAlertPlanner`.
    func scheduleRefillAlerts() async {
        let center = UNUserNotificationCenter.current()
        let now = Date()
        // 1. Mark any delivered or past-fire-date scheduled notifications in the dedupe ledger so they never fire twice.
        let delivered = await center.deliveredNotifications()
        var ledgerChanged = false
        for n in delivered {
            let reqID = n.request.identifier
            if let rec = scheduledCycles[reqID] {
                if !dedupeLedger.contains(rec.dedupeKey) {
                    dedupeLedger.mark(rec.dedupeKey, at: n.date)
                    ledgerChanged = true
                }
                scheduledCycles[reqID] = nil
            } else if let key = n.request.content.userInfo["dedupeKey"] as? String, !dedupeLedger.contains(key) {
                dedupeLedger.mark(key, at: n.date)
                ledgerChanged = true
            }
        }
        for (reqID, rec) in scheduledCycles where rec.fireDate <= now {
            if !dedupeLedger.contains(rec.dedupeKey) {
                dedupeLedger.mark(rec.dedupeKey, at: now)
                ledgerChanged = true
            }
            scheduledCycles[reqID] = nil
        }
        let beforePrune = dedupeLedger.recorded.count
        dedupeLedger.prune(now: now)
        if dedupeLedger.recorded.count != beforePrune { ledgerChanged = true }

        // 2. Plan exact notifications using pure RefillAlertPlanner.
        let readingsByKey = Dictionary(uniqueKeysWithValues: lastReadings.map { ($0.id.rawValue, $0) })
        let result = RefillAlertPlanner.plan(
            rules: Array(refillRules.values),
            readingsByKey: readingsByKey,
            quietHours: quietHours,
            dedupe: dedupeLedger,
            macIsSilent: lastMacIsSilent,
            now: now
        )

        if !result.cancelIdentifiers.isEmpty {
            center.removePendingNotificationRequests(withIdentifiers: result.cancelIdentifiers)
            for id in result.cancelIdentifiers { scheduledCycles[id] = nil }
        }

        for item in result.schedule {
            let content = UNMutableNotificationContent()
            content.title = item.title
            content.body = item.body
            content.sound = .default
            content.threadIdentifier = "room.alerts"
            content.userInfo = ["dedupeKey": item.dedupeKey, "providerKey": item.providerKey, "windowID": item.windowID]
            let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: item.fireDate)
            let req = UNNotificationRequest(
                identifier: item.identifier,
                content: content,
                trigger: UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)
            )
            try? await center.add(req)
            scheduledCycles[item.identifier] = ScheduledCycleRecord(dedupeKey: item.dedupeKey, fireDate: item.fireDate)
            ledgerChanged = true
        }

        if ledgerChanged { save() }
    }

    static func lead(_ minutes: Int) -> String {
        RefillAlertPlanner.formatLead(minutes)
    }

    // MARK: banked reset multi-reminders

    func bankedReminderLeads(for resetID: UUID) -> Set<ResetReminderLead> {
        bankedReminders.leads(for: resetID)
    }

    func isBankedReminderSelected(_ lead: ResetReminderLead, for resetID: UUID) -> Bool {
        bankedReminders.isSelected(lead, for: resetID)
    }

    func toggleBankedReminder(_ lead: ResetReminderLead, for reset: BankedReset) async {
        let turningOn = !bankedReminders.isSelected(lead, for: reset.id)
        if turningOn {
            let granted = await requestNotificationPermissionIfNeeded()
            guard granted else { return }
        }
        bankedReminders.toggle(lead, for: reset.id)
        save()
        scheduleBankedReminders(for: reset)
    }

    func syncBankedReminders(_ resets: [BankedReset]) {
        let activeIDs = Set(resets.map(\.id))
        let before = bankedReminders
        bankedReminders.prune(keeping: activeIDs)
        if bankedReminders != before { save() }
        for r in resets where !bankedReminders.leads(for: r.id).isEmpty {
            scheduleBankedReminders(for: r)
        }
    }

    private func scheduleBankedReminders(for reset: BankedReset) {
        let center = UNUserNotificationCenter.current()
        let selected = bankedReminders.leads(for: reset.id)
        let now = Date()
        for lead in ResetReminderLead.allCases {
            let reqID = "room.banked.\(reset.id.uuidString).\(lead.rawValue)"
            guard selected.contains(lead) else {
                center.removePendingNotificationRequests(withIdentifiers: [reqID])
                continue
            }
            let fire = lead.fireDate(for: reset.expiryBoundary)
            guard fire > now else {
                center.removePendingNotificationRequests(withIdentifiers: [reqID])
                continue
            }
            let content = UNMutableNotificationContent()
            content.title = "\(reset.provider) reset expires in \(lead.title)"
            content.body = "Use your banked \(reset.provider) reset now to get the most out of it."
            content.sound = .default
            content.threadIdentifier = "room.banked"
            let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: fire)
            center.add(UNNotificationRequest(identifier: reqID, content: content,
                                             trigger: UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)))
        }
    }

    func setQuotaAlert(_ enabled: Bool, for id: ProviderID) async {
        if enabled {
            let granted = await requestNotificationPermissionIfNeeded()
            guard granted else { return }
            quotaAlerts.insert(id.rawValue)
        } else {
            quotaAlerts.remove(id.rawValue)
            lowQuotaWindows[id.rawValue] = nil
        }
        save()
        checkQuotaAlerts()
    }

    private func checkQuotaAlerts(now: Date = Date()) {
        guard !quotaAlerts.isEmpty else { return }
        let center = UNUserNotificationCenter.current()
        for r in lastReadings where quotaAlerts.contains(r.id.rawValue) {
            guard r.origin.isReal, r.freshness(now: now) == .fresh else { continue }
            let previous = Set(lowQuotaWindows[r.id.rawValue] ?? [])
            let critical = r.quota.windows.filter { !$0.resetPassed(at: now) && ($0.usedPercent ?? -1) >= 90 }
            let current = Set(critical.map(quotaWindowCycle))
            guard previous != current else { continue }
            lowQuotaWindows[r.id.rawValue] = current.sorted()
            for window in critical where !previous.contains(quotaWindowCycle(window)) {
                let content = UNMutableNotificationContent()
                content.title = "\(r.quota.name) · \(window.label)"
                if let remaining = window.remainingPercent {
                    content.body = "\(QuotaFormat.percent(remaining)) of this quota is left."
                }
                content.sound = .default
                content.threadIdentifier = "room.quota.\(r.id.rawValue)"
                center.add(UNNotificationRequest(identifier: "room.quota.\(r.id.rawValue).\(window.id)",
                                                 content: content, trigger: nil))
            }
        }
        defaults.set(lowQuotaWindows, forKey: "room.lowQuotaWindows")
    }

    private func quotaWindowCycle(_ window: QuotaWindow) -> String {
        let reset = window.effectiveReset.map { String(Int($0.timeIntervalSince1970 / 60)) } ?? "unknown"
        return "\(window.id):\(reset)"
    }

    // MARK: new numbers

    func refresh(_ readings: [ProviderReading], macIsSilent: Bool = false) {
        lastReadings = readings
        lastMacIsSilent = macIsSilent
        checkQuotaAlerts()
        Task {
            await scheduleRefillAlerts()
            await updateActivity()
        }
    }

    private func save() {
        defaults.set(live, forKey: "room.live")
        defaults.set(liveWindowByProvider, forKey: "room.liveWindows.v1")
        defaults.set(quotaAlerts.sorted(), forKey: "room.quotaAlerts")
        defaults.set(lowQuotaWindows, forKey: "room.lowQuotaWindows")
        defaults.set(try? JSONEncoder().encode(colors), forKey: "room.colors")
        defaults.set(try? JSONEncoder().encode(Array(refillRules.values)), forKey: "room.refillRules.v2")
        defaults.set(try? JSONEncoder().encode(quietHours), forKey: "room.quietHours.v1")
        defaults.set(try? JSONEncoder().encode(dedupeLedger), forKey: "room.refillDedupe.v1")
        defaults.set(try? JSONEncoder().encode(scheduledCycles), forKey: "room.scheduledCycles.v1")
        defaults.set(try? JSONEncoder().encode(bankedReminders), forKey: "room.bankedReminders.v1")
    }
}
