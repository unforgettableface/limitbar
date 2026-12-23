import ActivityKit
import Foundation
import LimitBarKit
import UserNotifications

/// Which reset an alert is for: the 5-hour window, or the long one (weekly, else monthly).
enum AlertWindow: String, Codable, CaseIterable, Hashable {
    case fiveHour, long

    var title: String { self == .fiveHour ? "5-hour window" : "Weekly / monthly" }

    func window(in q: ProviderQuota) -> QuotaWindow? {
        switch self {
        case .fiveHour: return q.windows.first { $0.period == .fiveHour }
        case .long: return q.windows.first { $0.period == .week } ?? q.windows.first { $0.period == .month }
        }
    }
}

struct ResetAlert: Codable, Hashable, Identifiable {
    var provider: String
    var window: AlertWindow
    var leadMinutes: Int
    var id: String { "room.alert.\(provider).\(window.rawValue)" }
}

/// Per-provider choices made by swiping a card: Live Activity tracking, reset alerts and the ring colour.
/// Kept on this iPhone only (standard defaults); reapplied whenever new numbers arrive.
@MainActor
final class RoomTracking: ObservableObject {
    static let shared = RoomTracking()

    @Published private(set) var live: [String] = []                 // provider ids, in the order added
    @Published private(set) var colors: [String: RingColor] = [:]
    @Published private(set) var alerts: [String: ResetAlert] = [:]  // by alert id
    @Published private(set) var bankedReminders = ResetReminderSelections()
    @Published var message: String?

    private let defaults = UserDefaults.standard
    private var lastReadings: [ProviderReading] = []

    private init() {
        live = defaults.stringArray(forKey: "room.live") ?? []
        colors = (defaults.data(forKey: "room.colors")).flatMap { try? JSONDecoder().decode([String: RingColor].self, from: $0) } ?? [:]
        let list = (defaults.data(forKey: "room.alerts")).flatMap { try? JSONDecoder().decode([ResetAlert].self, from: $0) } ?? []
        alerts = Dictionary(uniqueKeysWithValues: list.map { ($0.id, $0) })
        if let remData = defaults.data(forKey: "room.bankedReminders.v1"),
           let decoded = try? JSONDecoder().decode(ResetReminderSelections.self, from: remData) {
            bankedReminders = decoded
        }
        // An activity the system ended (or that outlived a reinstall) no longer counts as live.
        if Activity<RoomActivityAttributes>.activities.isEmpty, !live.isEmpty { live = []; save() }
    }

    // MARK: colour

    func color(_ id: ProviderID) -> RingColor { colors[id.rawValue] ?? .default(for: id) }

    func setColor(_ c: RingColor, for id: ProviderID) {
        colors[id.rawValue] = c
        save()
        Task { await updateActivity() }
    }

    // MARK: Live Activity

    func isLive(_ id: ProviderID) -> Bool { live.contains(id.rawValue) }

    func toggleLive(_ id: ProviderID) {
        if isLive(id) {
            live.removeAll { $0 == id.rawValue }
        } else {
            guard ActivityAuthorizationInfo().areActivitiesEnabled else {
                message = "Live Activities are off for Roomies. Turn them on in Settings → Roomies."
                return
            }
            guard live.count < RoomActivityAttributes.maxRings else {
                message = "Up to \(RoomActivityAttributes.maxRings) providers can be live at once. Stop one first."
                return
            }
            live.append(id.rawValue)
        }
        save()
        Task { await updateActivity() }
    }

    static func activityRing(id: String, reading r: ProviderReading, now: Date,
                             ringColor: RingColor) -> RoomActivityAttributes.Ring {
        let q = r.quota
        let w = q.headline ?? q.windows.first
        let passed = w?.resetPassed(at: now) ?? false
        let resetText = !passed && w?.resetIsDateOnly == true ? w.flatMap { QuotaFormat.reset($0, now: now) } : nil
        return .init(id: id, name: q.name, window: w?.label ?? "",
                     usedPercent: passed ? 0 : w?.usedPercent, resetsAt: passed ? nil : w?.effectiveReset,
                     resetText: resetText,
                     color: ringColor, stale: r.freshness(now: now) >= .stale,
                     takenAt: q.measuredAt ?? r.generatedAt)
    }

    private func rings() -> [RoomActivityAttributes.Ring] {
        let now = Date()
        return live.compactMap { id in
            guard let r = lastReadings.first(where: { $0.id.rawValue == id }) else { return nil }
            return Self.activityRing(id: id, reading: r, now: now, ringColor: color(r.id))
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

    // MARK: reset alerts

    func alert(_ id: ProviderID, _ w: AlertWindow) -> ResetAlert? { alerts[ResetAlert(provider: id.rawValue, window: w, leadMinutes: 0).id] }

    func setAlert(_ a: ResetAlert) async {
        let center = UNUserNotificationCenter.current()
        let granted = (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
        guard granted else {
            message = "Notifications are off for Roomies. Turn them on in Settings → Notifications → Roomies."
            return
        }
        alerts[a.id] = a
        save()
        schedule()
    }

    func removeAlert(_ id: ProviderID, _ w: AlertWindow) {
        let key = ResetAlert(provider: id.rawValue, window: w, leadMinutes: 0).id
        alerts[key] = nil
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [key])
        save()
    }

    /// One pending notification per alert, at the window's next reset minus the lead time. Rescheduled whenever
    /// new numbers arrive, because reset times move.
    private func schedule() {
        let center = UNUserNotificationCenter.current()
        let now = Date()
        for a in alerts.values {
            guard let r = lastReadings.first(where: { $0.id.rawValue == a.provider }),
                  let w = a.window.window(in: r.quota), let reset = w.effectiveReset,
                  case let fire = reset.addingTimeInterval(-Double(a.leadMinutes) * 60), fire > now else {
                center.removePendingNotificationRequests(withIdentifiers: [a.id])
                continue
            }
            let c = UNMutableNotificationContent()
            c.title = "\(r.quota.name) \(w.label.lowercased()) resets in \(Self.lead(a.leadMinutes))"
            if let left = w.remainingPercent { c.body = "\(QuotaFormat.percent(left)) left to use before it resets." }
            c.sound = .default
            c.threadIdentifier = "room.alerts"
            let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: fire)
            center.add(UNNotificationRequest(identifier: a.id, content: c,
                                             trigger: UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)))
        }
    }

    static func lead(_ minutes: Int) -> String {
        let h = minutes / 60, m = minutes % 60
        switch (h, m) {
        case (0, _): return "\(m) min"
        case (_, 0): return h == 1 ? "1 hour" : "\(h) hours"
        default: return "\(h) h \(m) min"
        }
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
            let center = UNUserNotificationCenter.current()
            #if DEBUG
            let skipAuthPrompt = ScreenshotData.isOn || ProcessInfo.processInfo.arguments.contains("-RoomiesOfflineUITest")
            #else
            let skipAuthPrompt = false
            #endif
            if !skipAuthPrompt {
                let granted = (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
                guard granted else {
                    message = "Notifications are off for Roomies. Turn them on in Settings → Notifications → Roomies."
                    return
                }
            }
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

    // MARK: new numbers

    func refresh(_ readings: [ProviderReading]) {
        lastReadings = readings
        schedule()
        Task { await updateActivity() }
    }

    private func save() {
        defaults.set(live, forKey: "room.live")
        defaults.set(try? JSONEncoder().encode(colors), forKey: "room.colors")
        defaults.set(try? JSONEncoder().encode(Array(alerts.values)), forKey: "room.alerts")
        defaults.set(try? JSONEncoder().encode(bankedReminders), forKey: "room.bankedReminders.v1")
    }
}
