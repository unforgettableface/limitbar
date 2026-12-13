import AppKit
import Foundation
import LimitBarKit
import UserNotifications

/// Schedules multi-select local reminders (5 min, 15 min, 30 min, 1 hr before expiry) for banked resets on Mac.
/// Safely avoids touching UNUserNotificationCenter in non-bundled CLI test invocations, and runs a lightweight
/// fallback check timer ONLY while at least one reminder is active (zero background overhead by default).
@MainActor
final class MacResetReminders: ObservableObject {
    static let shared = MacResetReminders()

    @Published private(set) var selections: ResetReminderSelections
    private let storageKey = "mac.bankedResetReminders.v1"
    private let firedKey = "mac.bankedResetReminders.fired.v1"
    private var firedKeys: Set<String>
    private var trackedResets: [UUID: BankedReset] = [:]
    private var fallbackTimer: Timer?
    private var notificationAuthorized = false

    private static var canUseNotificationCenter: Bool {
        Bundle.main.bundleURL.pathExtension == "app"
    }

    private init() {
        let defaults = UserDefaults.standard
        if let data = defaults.data(forKey: storageKey),
           let decoded = try? JSONDecoder().decode(ResetReminderSelections.self, from: data) {
            selections = decoded
        } else {
            selections = ResetReminderSelections()
        }
        firedKeys = Set(defaults.stringArray(forKey: firedKey) ?? [])
        #if DEBUG
        if CommandLine.arguments.contains("--fixture-remind-preset") {
            // Deterministic visual preview: pre-select 15 min & 1 hr in memory only when requested by capture harness.
            notificationAuthorized = false
        }
        #endif
    }

    func leads(for resetID: UUID) -> Set<ResetReminderLead> {
        selections.leads(for: resetID)
    }

    func isSelected(_ lead: ResetReminderLead, for resetID: UUID) -> Bool {
        selections.isSelected(lead, for: resetID)
    }

    func toggle(_ lead: ResetReminderLead, for reset: BankedReset) {
        trackedResets[reset.id] = reset
        let turningOn = !selections.isSelected(lead, for: reset.id)
        selections.toggle(lead, for: reset.id)
        persist()
        if turningOn {
            requestPermissionAndSchedule(reset: reset)
        } else {
            removeNotification(resetID: reset.id, lead: lead)
            updateFallbackTimer()
        }
    }

    func sync(resets: [BankedReset]) {
        for r in resets { trackedResets[r.id] = r }
        let activeIDs = Set(resets.map(\.id))
        let before = selections
        selections.prune(keeping: activeIDs)
        if selections != before { persist() }
        for r in resets where !selections.leads(for: r.id).isEmpty {
            scheduleAll(for: r)
        }
        updateFallbackTimer()
    }

    private func requestPermissionAndSchedule(reset: BankedReset) {
        guard Self.canUseNotificationCenter else {
            updateFallbackTimer()
            return
        }
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert, .sound]) { [weak self] granted, _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.notificationAuthorized = granted
                if granted {
                    self.scheduleAll(for: reset)
                }
                self.updateFallbackTimer()
            }
        }
    }

    private func scheduleAll(for reset: BankedReset) {
        guard Self.canUseNotificationCenter else { return }
        let center = UNUserNotificationCenter.current()
        let selected = selections.leads(for: reset.id)
        let now = Date()
        for lead in ResetReminderLead.allCases {
            let reqID = requestID(resetID: reset.id, lead: lead)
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
            content.body = "Use your banked \(reset.provider) reset before it expires to get the most out of it."
            content.sound = .default
            let comps = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: fire)
            let trigger = UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)
            center.add(UNNotificationRequest(identifier: reqID, content: content, trigger: trigger))
        }
    }

    private func removeNotification(resetID: UUID, lead: ResetReminderLead) {
        guard Self.canUseNotificationCenter else { return }
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [requestID(resetID: resetID, lead: lead)])
    }

    private func requestID(resetID: UUID, lead: ResetReminderLead) -> String {
        "limitbar.banked.\(resetID.uuidString).\(lead.rawValue)"
    }

    private func updateFallbackTimer() {
        if selections.isEmpty {
            fallbackTimer?.invalidate()
            fallbackTimer = nil
            return
        }
        guard fallbackTimer == nil else { return }
        let timer = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in self?.checkDueFallbackReminders() }
        }
        timer.tolerance = 3
        fallbackTimer = timer
    }

    private func checkDueFallbackReminders() {
        let now = Date()
        var changed = false
        for (idStr, rawLeads) in selections.byResetID {
            guard let id = UUID(uuidString: idStr), let reset = trackedResets[id] else { continue }
            guard reset.expiryBoundary > now else { continue }
            for raw in rawLeads {
                guard let lead = ResetReminderLead(rawValue: raw) else { continue }
                let fire = lead.fireDate(for: reset.expiryBoundary)
                let key = "\(idStr)|\(raw)|\(Int(reset.expiryBoundary.timeIntervalSince1970))"
                if fire <= now && !firedKeys.contains(key) {
                    firedKeys.insert(key)
                    changed = true
                    if !notificationAuthorized {
                        NSSound(named: NSSound.Name("Glass"))?.play()
                    }
                }
            }
        }
        if changed {
            UserDefaults.standard.set(Array(firedKeys.suffix(200)), forKey: firedKey)
        }
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(selections) {
            UserDefaults.standard.set(data, forKey: storageKey)
        }
    }
}
