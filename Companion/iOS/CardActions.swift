import LimitBarKit
import SwiftUI

/// "Notify": an alert a set time before a window resets. Pick the window, then the lead time on the wheel or by
/// typing minutes.
struct NotifySheet: View {
    @StateObject private var tracking = RoomTracking.shared
    @Environment(\.dismiss) private var dismiss
    var reading: ProviderReading

    @State private var window: AlertWindow = .fiveHour
    @State private var hours = 1
    @State private var minutes = 0
    @State private var typed = ""
    @FocusState private var typing: Bool

    private var available: [AlertWindow] { AlertWindow.allCases.filter { $0.window(in: reading.quota)?.effectiveReset != nil } }
    private var lead: Int { hours * 60 + minutes }

    var body: some View {
        NavigationStack {
            Form {
                Section("Quota") {
                    Toggle("Alert at 90% used", isOn: Binding(
                        get: { tracking.quotaAlerts.contains(reading.id.rawValue) },
                        set: { enabled in Task { await tracking.setQuotaAlert(enabled, for: reading.id) } }
                    ))
                }
                if available.isEmpty {
                    Text("\(reading.quota.name) has no quota window with a known reset time.")
                        .foregroundStyle(.secondary)
                } else {
                    Section("Window") {
                        Picker("Window", selection: $window) {
                            ForEach(available, id: \.self) { Text($0.title).tag($0) }
                        }
                        if let w = window.window(in: reading.quota), let r = QuotaFormat.reset(w, now: Date()) {
                            Text(r).font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    Section {
                        HStack(spacing: 0) {
                            Picker("Hours", selection: $hours) {
                                ForEach(0..<(window == .fiveHour ? 5 : 72), id: \.self) { Text("\($0) h").tag($0) }
                            }
                            Picker("Minutes", selection: $minutes) {
                                ForEach(Array(stride(from: 0, to: 60, by: 5)), id: \.self) { Text("\($0) min").tag($0) }
                            }
                        }
                        .pickerStyle(.wheel)
                        .frame(height: 140)
                        HStack {
                            Text("Or type minutes")
                            TextField("90", text: $typed)
                                .keyboardType(.numberPad).multilineTextAlignment(.trailing).focused($typing)
                                .onChange(of: typed) { _, v in
                                    guard let m = Int(v.filter(\.isNumber)), m > 0 else { return }
                                    hours = min(m / 60, window == .fiveHour ? 4 : 71); minutes = (m % 60) / 5 * 5
                                }
                        }
                    } header: {
                        Text("Alert me before it resets")
                    } footer: {
                        Text(lead == 0 ? "At the reset." : "\(RoomTracking.lead(lead)) before the reset.")
                    }
                    if tracking.alert(reading.id, window) != nil {
                        Section {
                            Button("Remove this alert", role: .destructive) {
                                tracking.removeAlert(reading.id, window); dismiss()
                            }
                        }
                    }
                }
            }
            .navigationTitle("Notify · \(reading.quota.name)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        Task {
                            await tracking.setAlert(ResetAlert(provider: reading.id.rawValue, window: window, leadMinutes: lead))
                            dismiss()
                        }
                    }
                    .disabled(available.isEmpty)
                }
            }
            .onAppear { load(available.first ?? .fiveHour) }
            .onChange(of: window) { _, w in load(w) }
        }
    }

    private func load(_ w: AlertWindow) {
        window = w
        let existing = tracking.alert(reading.id, w)?.leadMinutes ?? (w == .fiveHour ? 30 : 60)
        hours = existing / 60; minutes = existing % 60 / 5 * 5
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
