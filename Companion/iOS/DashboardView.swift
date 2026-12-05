import LimitBarKit
import SwiftUI

struct DashboardView: View {
    @EnvironmentObject private var store: CompanionStore
    @State private var showSettings = false
    @AppStorage("dashboard.sort") private var sort = ProviderSort.standard

    var body: some View {
        NavigationStack {
            Group {
                if store.snapshot.isEmpty { EmptyStateView() } else { list }
            }
            .navigationTitle("Room")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { showSettings = true } label: { Image(systemName: "gearshape") }
                        .accessibilityLabel("Settings")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Picker("Sort", selection: $sort) {
                            Text("Default order").tag(ProviderSort.standard)
                            Text("5-hour reset soonest").tag(ProviderSort.fiveHourSoonest)
                            Text("Weekly reset soonest").tag(ProviderSort.weekSoonest)
                            Text("Any reset soonest").tag(ProviderSort.resetSoonest)
                        }
                    } label: { Image(systemName: "arrow.up.arrow.down") }
                        .accessibilityLabel("Sort")
                }
            }
            .refreshable { await store.sync(reason: "pull") }
            .sheet(isPresented: $showSettings) { SettingsView().environmentObject(store) }
        }
    }

    private var list: some View {
        List {
            Section { SyncStatusHeader() }
            Section {
                ForEach(sort.apply(to: store.trackedReadings, now: store.now)) { r in
                    NavigationLink(value: r.id) { ProviderCard(reading: r, now: store.now) }
                }
            } header: {
                Text("Tracked")
            } footer: {
                if let limit = store.tier.providerLimit {
                    Text("Free tracks \(limit) providers. Change which ones in Settings.")
                }
            }
            if !store.lockedReadings.isEmpty {
                Section("Also on your Mac") {
                    ForEach(store.lockedReadings) { r in LockedRow(reading: r) }
                }
            }
        }
        .navigationDestination(for: ProviderID.self) { id in ProviderDetailView(id: id) }
    }
}

/// Where the numbers come from and how current they are.
struct SyncStatusHeader: View {
    @EnvironmentObject private var store: CompanionStore

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let origin = store.snapshot.nonRealOrigin {
                SampleDataBadge(origin: origin)
                Text("These numbers are demo data, not from your Mac.").font(.footnote).foregroundStyle(.secondary)
            }
            ForEach(store.snapshot.envelopes, id: \.envelope.source.id) { s in
                HStack {
                    Image(systemName: "laptopcomputer")
                    Text(s.envelope.source.name).font(.subheadline.weight(.medium))
                    Spacer()
                    Text("updated \(QuotaFormat.age(s.envelope.generatedAt, now: store.now))")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
            }
            if store.macIsSilent, store.snapshot.hasRealData {
                Label("Your Mac hasn't published recently. Numbers may be out of date — is Room Sync running and the Mac awake?",
                      systemImage: "exclamationmark.triangle")
                    .font(.footnote).foregroundStyle(.orange)
            }
            if let issue = store.cloudIssue {
                Label(issue, systemImage: "icloud.slash").font(.footnote).foregroundStyle(.secondary)
            }
            if store.syncing { ProgressView().controlSize(.small) }
        }
        .padding(.vertical, 2)
    }
}

struct ProviderCard: View {
    var reading: ProviderReading
    var now: Date

    var body: some View {
        let q = reading.quota
        let f = reading.freshness(now: now)
        HStack(spacing: 14) {
            if let h = q.headline {
                QuotaRing(used: h.usedPercent, freshness: f, resetPassed: h.resetPassed(at: now), lineWidth: 8)
                    .frame(width: 64, height: 64)
            } else {
                Image(systemName: "questionmark.circle").font(.largeTitle).foregroundStyle(.secondary)
                    .frame(width: 64, height: 64)
            }
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline) {
                    Text(q.name).font(.headline)
                    if let plan = q.plan { Text(plan).font(.caption).foregroundStyle(.secondary) }
                }
                if q.hasReading {
                    ForEach(q.windows.prefix(ProviderSort.cardWindowLimit)) { w in
                        WindowLine(window: w, freshness: f, now: now)
                    }
                } else {
                    Text(QuotaFormat.status(q)).font(.subheadline).foregroundStyle(.secondary)
                }
                FreshnessBadge(freshness: f, measuredAt: q.measuredAt, now: now)
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText(q, f))
    }

    private func accessibilityText(_ q: ProviderQuota, _ f: Freshness) -> String {
        guard q.hasReading else { return "\(q.name): \(QuotaFormat.status(q))" }
        return q.windows.prefix(ProviderSort.cardWindowLimit).map { QuotaFormat.accessibility(q, $0, freshness: f, now: now) }.joined(separator: ". ")
    }
}

struct WindowLine: View {
    var window: QuotaWindow
    var freshness: Freshness
    var now: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(window.label).font(.caption)
                Spacer()
                Text(window.resetPassed(at: now) ? "—" : QuotaFormat.percent(window.usedPercent))
                    .font(.caption.monospacedDigit().weight(.semibold))
            }
            QuotaBar(used: window.usedPercent, freshness: freshness, resetPassed: window.resetPassed(at: now))
            if let r = QuotaFormat.reset(window, now: now) {
                Text(r).font(.caption2).foregroundStyle(.secondary)
            }
        }
    }
}

struct LockedRow: View {
    @EnvironmentObject private var store: CompanionStore
    var reading: ProviderReading

    var body: some View {
        HStack {
            Image(systemName: "lock.fill").foregroundStyle(.secondary)
            Text(reading.quota.name)
            Spacer()
            Text(reading.quota.hasReading ? "Not tracked" : QuotaFormat.status(reading.quota))
                .font(.caption).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
        .accessibilityHint("Track it in Settings")
    }
}

struct EmptyStateView: View {
    @EnvironmentObject private var store: CompanionStore

    var body: some View {
        ContentUnavailableView {
            Label("No Mac has synced yet", systemImage: "laptopcomputer.and.iphone")
        } description: {
            Text("Room on your Mac reads your AI quotas. Run Room Sync on that Mac, signed in to the same iCloud account as this iPhone, and your limits appear here.")
        } actions: {
            Button { Task { await store.sync() } } label: {
                if store.syncing { ProgressView() } else { Text("Check again") }
            }
            .buttonStyle(.borderedProminent)
            Button("Show sample data") { store.setShowSampleData(true) }
            if let issue = store.cloudIssue { Text(issue).font(.footnote).foregroundStyle(.secondary) }
        }
    }
}

struct ProviderDetailView: View {
    @EnvironmentObject private var store: CompanionStore
    var id: ProviderID

    var body: some View {
        if let r = store.snapshot.reading(id) {
            let q = r.quota, f = r.freshness(now: store.now)
            List {
                Section {
                    if let h = q.headline {
                        QuotaRing(used: h.usedPercent, freshness: f, resetPassed: h.resetPassed(at: store.now), lineWidth: 16)
                            .frame(width: 160, height: 160)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical)
                            .accessibilityElement()
                            .accessibilityLabel(QuotaFormat.accessibility(q, h, freshness: f, now: store.now))
                    }
                    FreshnessBadge(freshness: f, measuredAt: q.measuredAt, now: store.now)
                    if r.origin != .collector { SampleDataBadge(origin: r.origin) }
                }
                Section("Limits") {
                    if q.windows.isEmpty { Text(QuotaFormat.status(q)).foregroundStyle(.secondary) }
                    ForEach(q.windows) { w in
                        WindowLine(window: w, freshness: f, now: store.now)
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel(QuotaFormat.accessibility(q, w, freshness: f, now: store.now))
                    }
                }
                if !q.balances.isEmpty {
                    Section("Balances") {
                        ForEach(q.balances, id: \.label) { b in
                            LabeledContent(b.label, value: b.value)
                            if let foot = b.footnote { Text(foot).font(.caption).foregroundStyle(.secondary) }
                        }
                    }
                }
                Section("Details") {
                    if let p = q.product { LabeledContent("Product", value: p) }
                    if let plan = q.plan { LabeledContent("Plan", value: plan) }
                    if let shared = q.sharedWith { LabeledContent("Shares limits with", value: shared.rawValue.capitalized) }
                    if let m = q.measuredAt { LabeledContent("Measured", value: m.formatted(date: .abbreviated, time: .shortened)) }
                    LabeledContent("From", value: r.source.name)
                    if let issue = q.issue { Text(issue).font(.footnote).foregroundStyle(.secondary) }
                    ForEach(q.notes, id: \.self) { Text($0).font(.footnote).foregroundStyle(.secondary) }
                }
            }
            .navigationTitle(q.name)
        } else {
            ContentUnavailableView("Provider not found", systemImage: "questionmark")
        }
    }
}
