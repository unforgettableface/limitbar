import LimitBarKit
import SwiftUI

struct DashboardView: View {
    @EnvironmentObject private var store: CompanionStore
    @StateObject private var tracking = RoomTracking.shared
    @State private var showSettings = false
    @State private var showBanked = false
    @AppStorage("dashboard.bankedResets.v1") private var resetsData = Data()
    private var resets: [BankedReset] {
        (try? JSONDecoder().decode([BankedReset].self, from: resetsData)) ?? []
    }
    private var resetBinding: Binding<[BankedReset]> {
        Binding(get: { resets }, set: { if let data = try? JSONEncoder().encode($0) { resetsData = data; BankedResetUpkeep.run(store.snapshot.readings) } })
    }
    /// Typed in on this iPhone plus those the Mac reads from the providers (Codex).
    private var allResets: [BankedReset] { BankedResetUpkeep.all(manual: resets, readings: store.snapshot.readings) }
    @State private var notifyFor: ProviderReading?
    @State private var colorFor: ProviderReading?
    @AppStorage("dashboard.sort") private var sort = ProviderSort.standard
    @State private var barVisible = false
    @State private var hideBar: Task<Void, Never>?
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver

    var body: some View {
        NavigationStack {
            Group {
                if store.snapshot.isEmpty && BankedReset.active(allResets, at: store.now).isEmpty {
                    VStack {
                        EmptyStateView()
                        Button("Banked resets", systemImage: "clock.arrow.circlepath") { showBanked = true }
                            .padding(.bottom, 66)
                    }
                } else { list }
            }
            .toolbar(.hidden, for: .navigationBar)
            .overlay(alignment: .bottomTrailing) {
                if barVisible || voiceOver || store.snapshot.isEmpty {
                    ControlPill(sort: $sort, showSettings: $showSettings, touched: revealBar)
                        .padding(.trailing, 16).padding(.bottom, 8)
                        .transition(.move(edge: .trailing).combined(with: .opacity))
                }
            }
            .animation(.easeInOut(duration: 0.25), value: barVisible)
            .refreshable { await store.sync(reason: "pull") }
            .sheet(isPresented: $showSettings) { SettingsView().environmentObject(store) }
            .sheet(isPresented: $showBanked) { BankedResetsView(resets: resetBinding, reported: store.reportedResets, now: store.now) }
            .onAppear {
                BankedResetUpkeep.run(store.snapshot.readings)
            }
            .sheet(item: $notifyFor) { r in NotifySheet(reading: r).presentationDetents([.medium, .large]) }
            .sheet(item: $colorFor) { r in RingColorSheet(reading: r).presentationDetents([.medium]) }
            .alert("Roomies", isPresented: Binding(get: { tracking.message != nil }, set: { if !$0 { tracking.message = nil } })) {
                Button("OK", role: .cancel) {}
            } message: { Text(tracking.message ?? "") }
        }
    }

    /// The pill shows while scrolling and for a few seconds after (longer once touched), then gets out of the way.
    private func revealBar() { revealBar(for: 5) }
    private func revealBar(for seconds: Double) {
        barVisible = true
        hideBar?.cancel()
        hideBar = Task { @MainActor in
            try? await Task.sleep(for: .seconds(seconds))
            if !Task.isCancelled { barVisible = false }
        }
    }

    private var list: some View {
        List {
            if store.needsAttention { Section { SyncStatusHeader(problemsOnly: true) } }
            Section {
                ForEach(ResetDashboardRow.ordered(store.trackedReadings, banked: allResets, sort: sort, now: store.now)) { row in
                    switch row {
                    case .banked(let reset):
                        Button { showBanked = true } label: { BankedResetRow(reset: reset, now: store.now) }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("banked-reset-row")
                    case .provider(let r):
                        providerRow(r)
                    }
                }
            } footer: {
                if let limit = store.tier.providerLimit {
                    Text("Free tracks \(limit) providers. Change which ones, or tap Get More Roomies in Settings to track them all.")
                }
            }
            if !store.lockedReadings.isEmpty {
                Section("Also on your Mac") {
                    ForEach(store.lockedReadings) { r in LockedRow(reading: r) }
                }
            }
            Color.clear.frame(height: 40).listRowBackground(Color.clear)
        }
        .contentMargins(.top, 12, for: .scrollContent)
        .modifier(RevealOnScroll(reveal: revealBar))
        .navigationDestination(for: ProviderID.self) { id in ProviderDetailView(id: id) }
    }

    private func providerRow(_ r: ProviderReading) -> some View {
        NavigationLink(value: r.id) {
            ProviderCard(reading: r, now: store.now, live: tracking.isLive(r.id),
                         alerting: AlertWindow.allCases.contains { tracking.alert(r.id, $0) != nil })
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button { tracking.toggleLive(r.id) } label: {
                Label(tracking.isLive(r.id) ? "Stop live" : "Live",
                      systemImage: tracking.isLive(r.id) ? "stop.circle" : "smallcircle.filled.circle")
            }
            .tint(tracking.isLive(r.id) ? .gray : .green)
            Button { notifyFor = r } label: { Label("Notify", systemImage: "bell") }
                .tint(.orange)
        }
        .swipeActions(edge: .leading, allowsFullSwipe: false) {
            Button { colorFor = r } label: { Label("Color", systemImage: "paintpalette") }
                .tint(tracking.color(r.id).color)
        }
    }
}

/// Sort and settings in one small pill at the bottom right, shown only while the list moves.
private struct ControlPill: View {
    @Binding var sort: ProviderSort
    @Binding var showSettings: Bool
    var touched: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Menu {
                Picker("Sort", selection: $sort) {
                    ForEach(ProviderSort.allCases, id: \.self) { Text($0.title).tag($0) }
                }
            } label: {
                Image(systemName: "arrow.up.arrow.down").frame(width: 48, height: 44)
            }
            .simultaneousGesture(TapGesture().onEnded { touched() })
            .accessibilityLabel("Sort")
            .accessibilityValue(sort.title)
            Divider().frame(height: 22)
            Button { showSettings = true } label: {
                Image(systemName: "gearshape").frame(width: 48, height: 44)
            }
            .accessibilityLabel("Settings")
        }
        .font(.body.weight(.medium))
        .foregroundStyle(.primary)
        .padding(.horizontal, 8)
        .background(Capsule().fill(.regularMaterial))
        .overlay(Capsule().stroke(Color.primary.opacity(0.08)))
        .shadow(color: .black.opacity(0.15), radius: 8, y: 2)
        .onChange(of: sort) { touched() }
    }
}

/// Calls `reveal` whenever the list moves: its scroll offset changes (iOS 18+), or a drag starts.
private struct RevealOnScroll: ViewModifier {
    var reveal: () -> Void
    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content
                .onScrollGeometryChange(for: CGFloat.self, of: { $0.contentOffset.y }) { old, new in
                    if abs(new - old) > 0.5 { reveal() }
                }
                .onScrollPhaseChange { _, phase in if phase != .idle { reveal() } }
        } else {
            content.simultaneousGesture(DragGesture(minimumDistance: 8).onChanged { _ in reveal() })
        }
    }
}

/// Where the numbers come from and how current they are.
struct SyncStatusHeader: View {
    @EnvironmentObject private var store: CompanionStore
    /// On the dashboard only what needs attention shows; the Macs and their ages live in Settings.
    var problemsOnly = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let origin = store.snapshot.nonRealOrigin {
                SampleDataBadge(origin: origin)
                Text("These numbers are demo data, not from your Mac.").font(.footnote).foregroundStyle(.secondary)
            }
            ForEach(problemsOnly ? [] : store.snapshot.envelopes, id: \.envelope.source.id) { s in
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
                Label("Your Mac hasn't published recently. Numbers may be out of date — is Roomies Sync running and the Mac awake?",
                      systemImage: "exclamationmark.triangle")
                    .font(.footnote).foregroundStyle(.orange)
            }
            if let issue = store.cloudIssue {
                Label(issue, systemImage: "icloud.slash").font(.footnote).foregroundStyle(.secondary)
            }
            if store.syncing, !problemsOnly { ProgressView().controlSize(.small) }
        }
        .padding(.vertical, 2)
    }
}

struct ProviderCard: View {
    var reading: ProviderReading
    var now: Date
    var live = false
    var alerting = false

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
                    Spacer(minLength: 0)
                    if live {
                        Image(systemName: "smallcircle.filled.circle").font(.caption)
                            .foregroundStyle(RoomTracking.shared.color(reading.id).color)
                    }
                    if alerting { Image(systemName: "bell.fill").font(.caption).foregroundStyle(.orange) }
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
        let marks = (live ? ". Live" : "") + (alerting ? ". Reset alert on" : "")
        guard q.hasReading else { return "\(q.name): \(QuotaFormat.status(q))\(marks)" }
        return q.windows.prefix(ProviderSort.cardWindowLimit).map { QuotaFormat.accessibility(q, $0, freshness: f, now: now) }.joined(separator: ". ") + marks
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
            Text("Roomies on your Mac reads your AI quotas. Run Roomies Sync on that Mac, signed in to the same iCloud account as this iPhone, and your limits appear here.")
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


/// Keeps the banked list tidy: passed resets stay under Expired for a week, then are deleted.
enum BankedResetUpkeep {
    static let seedKey = "dashboard.bankedResets.seed.20261211"

    static let storageKey = "dashboard.bankedResets.v1"

    static func all(manual: [BankedReset], readings: [ProviderReading]) -> [BankedReset] {
        let reported = BankedReset.reported(by: readings.map(\.quota))
        return BankedReset.unreported(manual, reported: reported) + reported
    }

    /// Run when the app opens, after each sync and after each edit: drops old entries and hand-typed copies of resets
    /// the Mac now reports (so one that gets used disappears instead of falling back to the copy), then hands the
    /// widgets the full list.
    @MainActor static func run(_ readings: [ProviderReading]) {
        #if DEBUG
        if ScreenshotData.isOn { return }          // demo entries must never reach the real list or the widgets
        #endif
        let d = UserDefaults.standard
        let stored = d.data(forKey: storageKey) ?? Data()
        var data = tidy(stored, now: .now)
        let manual = (try? JSONDecoder().decode([BankedReset].self, from: data)) ?? []
        let kept = BankedReset.unreported(manual, reported: BankedReset.reported(by: readings.map(\.quota)))
        if kept != manual, let trimmed = try? JSONEncoder().encode(kept) { data = trimmed }
        if data != stored { d.set(data, forKey: storageKey) }
        let enc = JSONEncoder()
        enc.outputFormatting = .sortedKeys         // same list, same bytes: the widgets redraw only on a real change
        if let full = try? enc.encode(all(manual: kept, readings: readings)) { BankedResetMirror.save(full) }
    }

    private static func tidy(_ data: Data, now: Date) -> Data {
        var list = (try? JSONDecoder().decode([BankedReset].self, from: data)) ?? []
        let before = list
        list.removeAll { $0.provider.hasPrefix("Test ") }                       // early test entries
        list.removeAll { now.timeIntervalSince($0.expiryBoundary) > 7 * 86_400 }
        if !UserDefaults.standard.bool(forKey: seedKey) {
            UserDefaults.standard.set(true, forKey: seedKey)
            list = BankedReset.merging(seed(), into: list)
        }
        guard list != before else { return data }
        return (try? JSONEncoder().encode(list)) ?? data
    }

    /// The resets Jose had banked on Dec 11, 2026.
    private static func seed() -> [BankedReset] {
        let ny = TimeZone(identifier: "America/New_York") ?? .current
        var cal = Calendar(identifier: .gregorian); cal.timeZone = ny
        func at(_ m: Int, _ d: Int, _ h: Int, _ min: Int) -> Date {
            cal.date(from: DateComponents(year: 2026, month: m, day: d, hour: h, minute: min)) ?? .now
        }
        return [
            BankedReset(provider: "ChatGPT", date: at(12, 12, 13, 42), includesTime: true, timeZone: ny),
            BankedReset(provider: "ChatGPT", date: at(12, 26, 0, 46), includesTime: true, timeZone: ny),
            BankedReset(provider: "Claude", count: 2, date: at(12, 15, 23, 59), includesTime: true, timeZone: ny),
        ]
    }
}
