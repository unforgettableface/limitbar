import LimitBarKit
import SwiftUI

/// A thin reset row: what it is, when it expires and how long is left, with a small pill once it is time to use it.
struct BankedResetRow: View {
    let reset: BankedReset
    let now: Date
    var estimate: ResetPacing.Estimate? = nil
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let timing = reset.useTiming(at: now)
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 3))
            : AnyLayout(HStackLayout(alignment: .center, spacing: 8))
        VStack(alignment: .leading, spacing: 3) {
            layout {
                Image(systemName: "clock.arrow.circlepath")
                    .font(.caption).foregroundStyle(.secondary)
                Text("\(reset.provider) · \(reset.count == 1 ? "reset" : "\(reset.count) resets")")
                    .font(.subheadline.weight(.medium)).lineLimit(1)
                    .layoutPriority(1)
                if let pill = Self.pill(timing) {
                    Text(pill.title)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(pill.text)
                        .padding(.horizontal, 7).padding(.vertical, 2)
                        .background(Capsule().fill(pill.fill))
                        .accessibilityIdentifier("banked-reset-pill")
                }
                if !typeSize.isAccessibilitySize { Spacer(minLength: 2) }
                VStack(alignment: typeSize.isAccessibilitySize ? .leading : .trailing, spacing: 1) {
                    Text(dateText).font(.caption.monospacedDigit())
                    if let left = reset.countdown(at: now) {
                        Text("\(left) left").font(.caption2.monospacedDigit())
                            .foregroundStyle(timing == .runningOut ? Color.red : Color.secondary)
                    }
                }
                .foregroundStyle(.secondary)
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
        .padding(.vertical, 1)
        .accessibilityElement(children: .combine)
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
        format.setLocalizedDateFormatFromTemplate(reset.includesTime ? "EEEMMMd jmm" : "EEEMMMd")
        return format.string(from: reset.date)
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
        Button { editing = reset } label: { BankedResetRow(reset: reset, now: now) }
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
                        ForEach(preview) { BankedResetRow(reset: $0, now: .now) }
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
