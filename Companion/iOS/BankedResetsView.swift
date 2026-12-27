import LimitBarKit
import SwiftUI

/// Interactive clock "Remind me" button sitting right next to each banked reset's title.
/// Opens a compact popover with multi-select circular tickboxes for 5 min, 15 min, 30 min, and 1 hr.
struct PhoneRemindMeClockButton: View {
    let reset: BankedReset
    var autoOpenForFixture: Bool = false
    @ObservedObject private var tracking = RoomTracking.shared
    @State private var showPopover = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let dark = scheme == .dark
        let leads = tracking.bankedReminderLeads(for: reset.id)
        let active = !leads.isEmpty

        Button {
            showPopover.toggle()
        } label: {
            ZStack {
                Circle()
                    .fill(
                        active
                            ? Color.accentColor.opacity(dark ? 0.24 : 0.16)
                            : (dark ? Color.white.opacity(0.08) : Color.black.opacity(0.06))
                    )
                    .overlay(
                        Circle()
                            .strokeBorder(
                                active
                                    ? Color.accentColor.opacity(0.45)
                                    : (dark ? Color.white.opacity(0.18) : Color.black.opacity(0.10)),
                                lineWidth: 0.65
                            )
                    )
                Image(systemName: active ? "clock.fill" : "clock")
                    .font(.system(size: 11.5, weight: active ? .semibold : .medium))
                    .foregroundStyle(active ? Color.accentColor : Color.secondary)
            }
            .frame(width: 24, height: 24)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Remind me for \(reset.provider) reset")
        .accessibilityValue(active ? "\(leads.count) selected" : "Off")
        .popover(isPresented: $showPopover, attachmentAnchor: .rect(.bounds), arrowEdge: .top) {
            PhoneRemindMePopover(reset: reset)
                .presentationCompactAdaptation(.popover)
        }
        .onAppear {
            #if DEBUG
            if autoOpenForFixture && ProcessInfo.processInfo.arguments.contains("-RoomiesOpenRemind") {
                Task { @MainActor in
                    if tracking.bankedReminderLeads(for: reset.id).isEmpty {
                        await tracking.toggleBankedReminder(.fifteenMin, for: reset)
                        await tracking.toggleBankedReminder(.oneHour, for: reset)
                    }
                    try? await Task.sleep(for: .milliseconds(350))
                    showPopover = true
                }
            }
            #endif
        }
    }
}

private struct PhoneRemindMePopover: View {
    let reset: BankedReset
    @ObservedObject private var tracking = RoomTracking.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text("Remind me")
                    .font(.subheadline.weight(.semibold))
                Text("Before expiry")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Divider()
            VStack(alignment: .leading, spacing: 9) {
                ForEach(ResetReminderLead.allCases, id: \.self) { lead in
                    Toggle(lead.title, isOn: Binding(
                        get: { tracking.isBankedReminderSelected(lead, for: reset.id) },
                        set: { _ in
                            Task { await tracking.toggleBankedReminder(lead, for: reset) }
                        }
                    ))
                    .toggleStyle(PhoneCircularCheckboxStyle(size: 17))
                    .font(.subheadline)
                }
            }
        }
        .padding(14)
        .frame(minWidth: 162, alignment: .leading)
    }
}

/// A banked reset row with 4-color readiness dot on the left (white/green/yellow/red),
/// title, interactive right-side Clock "Remind me" button, and trailing expiry date + countdown.
struct BankedResetRow: View {
    let reset: BankedReset
    let now: Date
    var estimate: ResetPacing.Estimate? = nil
    var showReminderButton: Bool = true
    var isFirstBanked: Bool = false

    var body: some View {
        let readiness = reset.readiness(at: now)
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                PhoneReadinessDot(readiness: readiness)
                Text("\(reset.provider) \(reset.count == 1 ? "reset" : "×\(reset.count)")")
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                if showReminderButton {
                    PhoneRemindMeClockButton(reset: reset, autoOpenForFixture: isFirstBanked)
                }
                Spacer(minLength: 4)
                VStack(alignment: .trailing, spacing: 1) {
                    deadline
                    remaining(readiness)
                }
            }
            if let estimate {
                let duration = Duration.seconds(Int(estimate.timeFromExpiryToRefill))
                    .formatted(.units(allowed: [.days, .hours], width: .abbreviated, maximumUnitCount: 1))
                let summary = estimate.remainingPercentAtExpiry == 0
                    ? "At this pace: you may use all weekly quota before expiry. Refill is \(duration) after expiry."
                    : "At this pace: about \(estimate.remainingPercentAtExpiry)% weekly quota left at expiry, \(duration) before refill."
                Text(summary)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("banked-reset-pacing")
            }
        }
        .foregroundStyle(.primary)
        .padding(.vertical, 2)
    }

    private var deadline: some View {
        Text(dateText).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
    }

    @ViewBuilder private func remaining(_ readiness: BankedReset.Readiness) -> some View {
        if let left = Self.timeLeft(reset, at: now) {
            Text("Expires in \(left)").font(.caption2.monospacedDigit())
                .foregroundStyle(readiness == .useNow ? Color.roomHot : Color.secondary)
        }
    }

    /// In the last day, dropping the minutes can understate the window by almost an hour.
    static func timeLeft(_ reset: BankedReset, at now: Date) -> String? {
        let seconds = reset.expiryBoundary.timeIntervalSince(now)
        guard seconds > 0 else { return nil }
        if seconds < 60 { return "<1 min" }
        if seconds >= 86_400 { return reset.countdown(at: now) }
        let minutes = Int(seconds / 60)
        if minutes < 60 { return "\(minutes) min" }
        return "\(minutes / 60)h" + (minutes % 60 == 0 ? "" : " \(minutes % 60)m")
    }

    static func pill(_ t: BankedReset.UseTiming) -> (title: String, fill: Color, text: Color)? {
        switch t {
        case .later: return nil
        case .startUsing: return ("Start using", .yellow, .black)
        case .runningOut: return ("Use now", .red, .white)
        }
    }

    private var dateText: String {
        let format = DateFormatter()
        format.timeZone = reset.timeZone
        format.setLocalizedDateFormatFromTemplate(reset.includesTime ? "MMMd jmm" : "EEEMMMd")
        return format.string(from: reset.date)
    }
}

/// Natural-language quick-add sheet launched from the circular Liquid Glass `+` button next to a provider.
struct QuickAddResetSheet: View {
    let initialProvider: String
    let providerOptions: [String]
    let onAdd: (BankedReset) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var provider: String
    @State private var text = ""
    @FocusState private var focused: Bool

    init(initialProvider: String, providerOptions: [String], onAdd: @escaping (BankedReset) -> Void) {
        self.initialProvider = initialProvider
        self.providerOptions = providerOptions.isEmpty ? [initialProvider] : providerOptions
        self.onAdd = onAdd
        _provider = State(initialValue: initialProvider)
    }

    private var reading: Result<ResetPhrase, ResetPhrase.Failure> { ResetPhrase.parse(text) }

    var body: some View {
        NavigationStack {
            Form {
                Section("Provider") {
                    Picker("Provider", selection: $provider) {
                        ForEach(providerOptions, id: \.self) { Text($0).tag($0) }
                    }
                }
                Section {
                    TextField("Dec 15 at 11:59 PM, 2 resets", text: $text)
                        .focused($focused)
                        .onSubmit(submit)
                } header: {
                    Text("When does it expire?")
                } footer: {
                    Text(hint)
                        .foregroundStyle((try? reading.get()) != nil ? Color.primary : Color.secondary)
                }
            }
            .navigationTitle("Add \(provider) reset")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add", action: submit)
                        .disabled((try? reading.get()) == nil)
                }
            }
            .onAppear { focused = true }
        }
        .presentationDetents([.medium, .large])
    }

    private var hint: String {
        switch reading {
        case .success(let p):
            let f = DateFormatter()
            f.setLocalizedDateFormatFromTemplate("EEEMMMd jmm")
            return (p.count > 1 ? "\(p.count) resets · " : "") + f.string(from: p.date)
                + (p.assumedEndOfDay ? " (end of day)" : "")
        case .failure(.alreadyPassed): return "That time has already passed"
        case .failure(.notUnderstood):
            return text.isEmpty ? "Also works: tomorrow at 5pm, in 3 days, 2d 4h" : "Try a date and time, like Dec 15 at 5pm"
        }
    }

    private func submit() {
        guard let p = try? reading.get() else { return }
        onAdd(BankedReset(provider: provider, count: p.count, date: p.date, includesTime: true, timeZone: .current))
        dismiss()
    }
}

struct BankedResetsView: View {
    @Binding var resets: [BankedReset]
    var reported: [BankedReset] = []
    let now: Date
    @Environment(\.dismiss) private var dismiss
    @State private var editing: BankedReset?
    @State private var importing = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Button("Add a reset", systemImage: "plus") {
                        editing = BankedReset(provider: "", date: .now, includesTime: false, timeZone: .current)
                    }
                    Button("Paste reset dates", systemImage: "doc.on.clipboard") { importing = true }
                } footer: {
                    Text("Resets you add are saved on this iPhone. Codex resets come from your Mac on their own.")
                }
                let fromMac = BankedReset.active(reported, at: now)
                if !fromMac.isEmpty {
                    Section("From your Mac") { ForEach(fromMac) { BankedResetRow(reset: $0, now: now) } }
                }
                let active = BankedReset.active(resets, at: now)
                if !active.isEmpty {
                    Section("Upcoming") { ForEach(active) { row($0) } }
                }
                let expired = resets.filter { $0.expiryBoundary <= now }.sorted { $0.expiryBoundary > $1.expiryBoundary }
                if !expired.isEmpty {
                    Section("Expired") { ForEach(expired) { row($0) } }
                }
            }
            .navigationTitle("Banked resets")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .sheet(item: $editing) { reset in
                BankedResetEditor(reset: reset) { updated in
                    if let index = resets.firstIndex(where: { $0.id == updated.id }) { resets[index] = updated }
                    else { resets.append(updated) }
                }
            }
            .sheet(isPresented: $importing) { importSheet }
        }
    }

    private func row(_ reset: BankedReset) -> some View {
        Button { editing = reset } label: { BankedResetRow(reset: reset, now: now, showReminderButton: false) }
            .buttonStyle(.plain)
            .swipeActions(allowsFullSwipe: false) {
                Button("Remove", role: .destructive) { resets.removeAll { $0.id == reset.id } }
                if reset.expiryBoundary > now {
                    Button("Use one") {
                        guard let index = resets.firstIndex(where: { $0.id == reset.id }) else { return }
                        if resets[index].count > 1 { resets[index].count -= 1 }
                        else { resets.remove(at: index) }
                    }
                    .tint(.indigo)
                }
            }
    }

    private var importSheet: some View {
        BankedResetImport { parsed in resets = BankedReset.merging(parsed, into: resets) }
    }
}

private struct BankedResetEditor: View {
    let reset: BankedReset
    let save: (BankedReset) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var provider: String
    @State private var count: Int
    @State private var date: Date
    @State private var includesTime: Bool

    init(reset: BankedReset, save: @escaping (BankedReset) -> Void) {
        self.reset = reset
        self.save = save
        _provider = State(initialValue: reset.provider)
        _count = State(initialValue: reset.count)
        _date = State(initialValue: reset.date)
        _includesTime = State(initialValue: reset.includesTime)
    }

    var body: some View {
        NavigationStack {
            Form {
                TextField("Provider (e.g. Claude)", text: $provider)
                Stepper("Resets: \(count)", value: $count, in: 1...99)
                Section {
                    Toggle("I know the exact time", isOn: $includesTime)
                    DatePicker("Expiration", selection: $date, displayedComponents: includesTime ? [.date, .hourAndMinute] : [.date])
                        .environment(\.timeZone, reset.timeZone)
                } footer: {
                    Text(includesTime ? reset.timeZone.identifier : "The exact time won’t be shown if it’s unknown.")
                }
            }
            .navigationTitle("Banked reset")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        save(BankedReset(id: reset.id, provider: provider, count: count, date: date,
                                         includesTime: includesTime, timeZone: reset.timeZone))
                        dismiss()
                    }
                    .disabled(!((1...40).contains(provider.trimmingCharacters(in: .whitespacesAndNewlines).count)))
                }
            }
        }
    }
}

private struct BankedResetImport: View {
    let save: ([BankedReset]) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var input = ""
    @State private var eastern = false
    @State private var preview: [BankedReset] = []
    @State private var error: String?
    private var zone: TimeZone { eastern ? TimeZone(identifier: "America/New_York") ?? .current : .current }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextEditor(text: $input)
                        .frame(minHeight: 105)
                        .font(.footnote.monospaced())
                        .accessibilityLabel("Reset dates")
                    Toggle("Dates are in Eastern Time", isOn: $eastern)
                    Button("Preview") {
                        do { preview = try BankedReset.parse(input, timeZone: zone); error = nil }
                        catch { preview = []; self.error = error.localizedDescription }
                    }
                    .disabled(input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    if let error { Text(error).foregroundStyle(.red) }
                } footer: {
                    Text("One per line: Provider | YYYY-MM-DD [HH:mm] | Count. Local time unless Eastern Time is selected.")
                }
                if !preview.isEmpty {
                    Section("Preview") {
                        ForEach(preview) { BankedResetRow(reset: $0, now: .now, showReminderButton: false) }
                    }
                }
            }
            .onChange(of: input) { _, _ in preview = []; error = nil }
            .onChange(of: eastern) { _, _ in preview = []; error = nil }
            .navigationTitle("Paste reset dates")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save(preview); dismiss() }.disabled(preview.isEmpty)
                }
            }
        }
    }
}
