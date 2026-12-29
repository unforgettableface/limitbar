import LimitBarKit
import SwiftUI

/// Unified per-window countdown & refill alert sheet ("Track & Notify").
/// Independently controls:
/// 1. Dynamic Island & Lock Screen live countdown (per window)
/// 2. Pre-refill notification nudge (with preset chips, wheel, or typed minutes)
/// 3. At-refill notification nudge
/// 4. Quiet hours suppression window
struct NotifySheet: View {
    @StateObject private var tracking = RoomTracking.shared
    @Environment(\.dismiss) private var dismiss
    var reading: ProviderReading
    var initialWindowID: String? = nil

    @State private var selectedWindowID: String = ""
    @State private var liveCountdownOn = false
    @State private var beforeEnabled = false
    @State private var beforeMinutes = 30
    @State private var atRefillEnabled = false
    @State private var hours = 0
    @State private var minutes = 30
    @State private var typed = ""
    @State private var quietEnabled = false
    @State private var quietStart = Date()
    @State private var quietEnd = Date()
    @FocusState private var typing: Bool

    private var timedWindows: [QuotaWindow] {
        reading.quota.windows.filter { $0.resetsAt != nil && !$0.resetIsDateOnly }
    }
    private var selectedWindow: QuotaWindow? {
        timedWindows.first(where: { $0.id == selectedWindowID }) ?? timedWindows.first
    }
    private var leadTotalMinutes: Int {
        if let custom = Int(typed.filter(\.isNumber)), custom > 0 {
            return min(custom, isShortWindow ? 295 : 4320)
        }
        return max(1, hours * 60 + minutes)
    }
    private var isShortWindow: Bool { selectedWindow?.period == .fiveHour }

    var body: some View {
        NavigationStack {
            Form {
                if timedWindows.isEmpty {
                    Section {
                        Text("\(reading.quota.name) currently has no timed quota reset window to track or notify on.")
                            .foregroundStyle(.secondary)
                    }
                    Section("Low Quota") {
                        Toggle("Alert at 90% used", isOn: Binding(
                            get: { tracking.quotaAlerts.contains(reading.id.rawValue) },
                            set: { enabled in Task { await tracking.setQuotaAlert(enabled, for: reading.id) } }
                        ))
                    }
                } else {
                    Section("Window") {
                        if timedWindows.count <= 3 {
                            Picker("Window", selection: $selectedWindowID) {
                                ForEach(timedWindows) { w in
                                    Text(w.label).tag(w.id)
                                }
                            }
                            .pickerStyle(.segmented)
                        } else {
                            Picker("Window", selection: $selectedWindowID) {
                                ForEach(timedWindows) { w in
                                    Text(w.label).tag(w.id)
                                }
                            }
                        }
                        if let w = selectedWindow, let r = QuotaFormat.reset(w, now: Date()) {
                            HStack {
                                Text(r).font(.footnote).foregroundStyle(.secondary)
                                Spacer()
                                if let left = w.remainingPercent {
                                    Text("\(QuotaFormat.percent(left)) left")
                                        .font(.footnote.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }

                    Section {
                        Toggle(isOn: $liveCountdownOn) {
                            Label("Live countdown", systemImage: "timer")
                        }
                        .accessibilityIdentifier("refill-toggle-live")
                    } header: {
                        Text("Dynamic Island & Lock Screen")
                    } footer: {
                        Text("Shows this window's live refill countdown on your Lock Screen and Dynamic Island.")
                    }

                    Section {
                        Toggle(isOn: $atRefillEnabled) {
                            Label("Notify at refill", systemImage: "sparkles")
                        }
                        .accessibilityIdentifier("refill-toggle-at")

                        Toggle(isOn: $beforeEnabled) {
                            Label("Notify before refill", systemImage: "bell.badge")
                        }
                        .accessibilityIdentifier("refill-toggle-before")

                        if beforeEnabled {
                            HStack(spacing: 8) {
                                ForEach(isShortWindow ? [15, 30, 60, 120] : [30, 60, 180, 360], id: \.self) { preset in
                                    let active = leadTotalMinutes == preset
                                    Button(RoomTracking.lead(preset)) {
                                        hours = preset / 60
                                        minutes = preset % 60
                                        typed = ""
                                    }
                                    .font(.caption.weight(.semibold))
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(Capsule().fill(active ? Color.accentColor : Color.secondary.opacity(0.16)))
                                    .foregroundStyle(active ? Color.white : Color.primary)
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.vertical, 2)

                            HStack(spacing: 0) {
                                Picker("Hours", selection: $hours) {
                                    ForEach(0..<(isShortWindow ? 5 : 72), id: \.self) { Text("\($0) h").tag($0) }
                                }
                                Picker("Minutes", selection: $minutes) {
                                    ForEach(Array(stride(from: 0, to: 60, by: 5)), id: \.self) { Text("\($0) min").tag($0) }
                                }
                            }
                            .pickerStyle(.wheel)
                            .frame(height: 112)

                            HStack {
                                Text("Custom minutes")
                                TextField("30", text: $typed)
                                    .keyboardType(.numberPad)
                                    .multilineTextAlignment(.trailing)
                                    .focused($typing)
                                    .onChange(of: typed) { _, v in
                                        guard let m = Int(v.filter(\.isNumber)), m > 0 else { return }
                                        hours = min(m / 60, isShortWindow ? 4 : 71)
                                        minutes = (m % 60) / 5 * 5
                                        if hours == 0 && minutes == 0 { minutes = 5 }
                                    }
                            }
                        }
                    } header: {
                        Text("Refill Notifications")
                    } footer: {
                        if reading.freshness(now: Date()) >= .stale {
                            Text("Data is currently stale — notifications pause until your Mac syncs fresh quota.")
                                .foregroundStyle(.orange)
                        } else {
                            Text("Automatically rescheduled if the reset time shifts and deduplicated per cycle. Never fires on stale data.")
                        }
                    }

                    Section {
                        Toggle("Alert at 90% used", isOn: Binding(
                            get: { tracking.quotaAlerts.contains(reading.id.rawValue) },
                            set: { enabled in Task { await tracking.setQuotaAlert(enabled, for: reading.id) } }
                        ))
                        .accessibilityIdentifier("refill-toggle-quota-90")
                        Toggle("Quiet hours", isOn: $quietEnabled)
                            .accessibilityIdentifier("refill-toggle-quiet-hours")
                        if quietEnabled {
                            DatePicker("Start", selection: $quietStart, displayedComponents: .hourAndMinute)
                            DatePicker("End", selection: $quietEnd, displayedComponents: .hourAndMinute)
                        }
                    } header: {
                        Text("Low Quota & Quiet Hours")
                    } footer: {
                        Text("Alerts once per cycle at 90% used and mutes refill nudges scheduled during quiet hours.")
                    }
                }
            }
            .navigationTitle("Refill Alerts · \(reading.quota.name)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        saveChanges()
                    }
                    .disabled(timedWindows.isEmpty)
                    .accessibilityIdentifier("refill-save-button")
                }
            }
            .onAppear {
                let firstID = resolvedInitialWindowID()
                loadQuietHours()
                loadWindow(firstID)
            }
            .onChange(of: selectedWindowID) { _, newID in
                loadWindow(newID)
            }
        }
    }

    private func resolvedInitialWindowID() -> String {
        let windows = timedWindows
        if let id = initialWindowID, let match = windows.first(where: { $0.id == id }) {
            return match.id
        }
        if let id = tracking.pinnedWindowID(for: reading.id), let match = windows.first(where: { $0.id == id }) {
            return match.id
        }
        if let h = reading.quota.headline, let match = windows.first(where: { $0.id == h.id }) {
            return match.id
        }
        return windows.first?.id ?? ""
    }

    private func loadQuietHours() {
        let qh = tracking.quietHours
        quietEnabled = qh.enabled
        quietStart = dateFromMinuteOfDay(qh.startMinuteOfDay)
        quietEnd = dateFromMinuteOfDay(qh.endMinuteOfDay)
    }

    private func loadWindow(_ id: String) {
        selectedWindowID = id
        guard !id.isEmpty else { return }
        liveCountdownOn = tracking.isLive(reading.id, windowID: id)
        let rule = tracking.rule(for: reading.id, windowID: id)
        beforeEnabled = rule.beforeRefillEnabled
        atRefillEnabled = rule.atRefillEnabled
        let defaultLead = timedWindows.first(where: { $0.id == id })?.period == .fiveHour ? 30 : 60
        let mins = rule.beforeRefillEnabled ? rule.beforeRefillMinutes : defaultLead
        hours = mins / 60
        minutes = (mins % 60) / 5 * 5
        if hours == 0 && minutes == 0 { minutes = 5 }
        typed = (mins % 5 == 0) ? "" : "\(mins)"
    }

    private func saveChanges() {
        guard let win = selectedWindow else { dismiss(); return }
        let qh = QuietHoursPolicy(
            enabled: quietEnabled,
            startMinuteOfDay: minuteOfDay(from: quietStart),
            endMinuteOfDay: minuteOfDay(from: quietEnd)
        )
        tracking.setQuietHours(qh)

        // Apply Live Activity countdown state for this window.
        if liveCountdownOn {
            tracking.setLive(reading.id, windowID: win.id, enabled: true)
        } else if tracking.isLive(reading.id, windowID: win.id) {
            tracking.setLive(reading.id, windowID: nil, enabled: false)
        }

        let rule = RefillAlertRule(
            providerKey: reading.id.rawValue,
            windowID: win.id,
            beforeRefillEnabled: beforeEnabled,
            beforeRefillMinutes: leadTotalMinutes,
            atRefillEnabled: atRefillEnabled
        )
        Task {
            await tracking.setRefillRule(rule)
            dismiss()
        }
    }

    private func dateFromMinuteOfDay(_ minute: Int) -> Date {
        let comps = DateComponents(hour: minute / 60, minute: minute % 60)
        return Calendar.current.date(from: comps) ?? Date()
    }

    private func minuteOfDay(from date: Date) -> Int {
        let comps = Calendar.current.dateComponents([.hour, .minute], from: date)
        return (comps.hour ?? 0) * 60 + (comps.minute ?? 0)
    }
}

/// The colour of this provider's ring in the Live Activity and Dynamic Island (never the in-app bars).
struct RingColorSheet: View {
    @StateObject private var tracking = RoomTracking.shared
    @Environment(\.dismiss) private var dismiss
    var reading: ProviderReading

    var body: some View {
        let current = tracking.color(reading.id)
        let used = reading.quota.headline?.usedPercent
        NavigationStack {
            VStack(spacing: 20) {
                ActivityRing(ring: .init(id: reading.id.rawValue, name: reading.quota.name, window: "",
                                         usedPercent: used, resetsAt: nil, color: current, stale: false),
                             lineWidth: 8, showsPercent: true)
                    .frame(width: 96, height: 96)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 5), spacing: 16) {
                    ForEach(RingColor.allCases, id: \.self) { c in
                        Button { tracking.setColor(c, for: reading.id) } label: {
                            Circle().fill(c.color).frame(width: 40, height: 40)
                                .overlay(Circle().stroke(Color.primary, lineWidth: c == current ? 3 : 0).padding(-4))
                        }
                        .accessibilityLabel(c.name)
                        .accessibilityAddTraits(c == current ? .isSelected : [])
                    }
                }
                Text("Only the Live Activity and Dynamic Island ring use this colour.")
                    .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            .padding()
            .navigationTitle("Ring colour · \(reading.quota.name)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}
