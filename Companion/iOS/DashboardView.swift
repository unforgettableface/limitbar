import LimitBarKit
import SwiftUI

struct DashboardView: View {
    enum Page: String, CaseIterable, Hashable { case limits, pulse, usage, providers }

    @EnvironmentObject private var store: CompanionStore
    @StateObject private var tracking = RoomTracking.shared
    @StateObject private var appearance = PhoneAppearanceStore.shared
    @State private var page: Page = {
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        if let idx = args.firstIndex(of: "-RoomiesPage"), idx + 1 < args.count,
           let p = Page(rawValue: args[idx + 1]) {
            return p
        }
        #endif
        return .limits
    }()
    @State private var showSettings = false
    @State private var showBanked = false
    @State private var quickAddProvider: String?
    @State private var limitAlert = false
    @State private var showPaywall = false
    @AppStorage("dashboard.bankedResets.v1") private var resetsData = Data()
    private var resets: [BankedReset] {
        (try? JSONDecoder().decode([BankedReset].self, from: resetsData)) ?? []
    }
    private var resetBinding: Binding<[BankedReset]> {
        Binding(get: { resets }, set: {
            if let data = try? JSONEncoder().encode($0) {
                resetsData = data
                BankedResetUpkeep.run(store.snapshot.readings)
                tracking.syncBankedReminders(BankedResetUpkeep.all(manual: $0, readings: store.snapshot.readings))
            }
        })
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
            ZStack {
                PhoneBackdropView()
                VStack(spacing: 0) {
                    PhoneSegmented(
                        items: [
                            (Page.limits, "Limits", "gauge.medium"),
                            (Page.pulse, "Pulse", "sparkles"),
                            (Page.usage, "Usage", "chart.bar.fill"),
                            (Page.providers, "Providers", "switch.2"),
                        ],
                        selection: $page,
                        height: 34,
                        font: 12.5
                    )
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .padding(.bottom, 6)

                    Group {
                        switch page {
                        case .limits:
                            if store.snapshot.isEmpty && BankedReset.active(allResets, at: store.now).isEmpty {
                                VStack(spacing: 14) {
                                    EmptyStateView()
                                    Button("Banked resets", systemImage: "clock.arrow.circlepath") { showBanked = true }
                                        .font(.subheadline.weight(.medium))
                                        .padding(.horizontal, 16).padding(.vertical, 9)
                                        .phoneGlassCard(cornerRadius: 16)
                                        .padding(.bottom, 66)
                                }
                            } else {
                                limitsList
                            }
                        case .pulse:
                            AmbientPulseView(bankedResets: allResets)
                        case .usage:
                            UsageTabView()
                        case .providers:
                            providersPage
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            .overlay(alignment: .bottomTrailing) {
                if barVisible || voiceOver || store.snapshot.isEmpty || page != .limits {
                    ControlPill(sort: $sort, showSettings: $showSettings, showSort: page == .limits, touched: revealBar)
                        .padding(.trailing, 16).padding(.bottom, 8)
                        .transition(.move(edge: .trailing).combined(with: .opacity))
                }
            }
            .animation(.spring(response: 0.28, dampingFraction: 0.72), value: barVisible)
            .sheet(isPresented: $showSettings) { SettingsView().environmentObject(store) }
            .sheet(isPresented: $showBanked) { BankedResetsView(resets: resetBinding, reported: store.reportedResets, now: store.now) }
            .sheet(item: Binding(
                get: { quickAddProvider.map(QuickAddTarget.init(name:)) },
                set: { quickAddProvider = $0?.name }
            )) { target in
                let names = store.readings.map(\.quota.name)
                QuickAddResetSheet(initialProvider: target.name, providerOptions: names.isEmpty ? ["Claude", "Codex"] : names) { added in
                    resetBinding.wrappedValue = BankedReset.merging([added], into: resets)
                }
            }
            .sheet(isPresented: $showPaywall) { PaywallView() }
            .onAppear {
                BankedResetUpkeep.run(store.snapshot.readings)
                tracking.syncBankedReminders(allResets)
            }
            .sheet(item: $notifyFor) { r in NotifySheet(reading: r).presentationDetents([.medium, .large]) }
            .sheet(item: $colorFor) { r in RingColorSheet(reading: r).presentationDetents([.medium]) }
            .alert("Roomies", isPresented: Binding(get: { tracking.message != nil }, set: { if !$0 { tracking.message = nil } })) {
                Button("OK", role: .cancel) {}
            } message: { Text(tracking.message ?? "") }
            .alert("Free limit reached", isPresented: $limitAlert) {
                Button("Get More Roomies") { showPaywall = true }
                Button("OK", role: .cancel) {}
            } message: {
                Text("Untrack a provider first, or tap Get More Roomies to track them all.")
            }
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

    private var limitsList: some View {
        let rows = ResetDashboardRow.ordered(store.trackedReadings, banked: allResets, sort: sort, now: store.now)
        let firstBankedID: UUID? = rows.compactMap { if case .banked(let r) = $0 { return r.id } else { return nil } }.first

        return List {
            if store.needsAttention {
                SyncStatusHeader(problemsOnly: true)
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    .phoneGlassCard(cornerRadius: 16)
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))
            }

            ForEach(rows) { row in
                switch row {
                case .banked(let reset):
                    HStack(spacing: 0) {
                        Button { showBanked = true } label: {
                            HStack(spacing: 8) {
                                PhoneReadinessDot(readiness: reset.readiness(at: store.now))
                                Text("\(reset.provider) \(reset.count == 1 ? "reset" : "×\(reset.count)")")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.85)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("banked-reset-row")
                        .accessibilityLabel("\(reset.provider), \(reset.count == 1 ? "banked reset" : "\(reset.count) banked resets"), \(reset.readiness(at: store.now).accessibilityDescription)")

                        PhoneRemindMeClockButton(reset: reset, autoOpenForFixture: reset.id == firstBankedID)
                            .padding(.leading, 7)

                        Spacer(minLength: 4)

                        Button { showBanked = true } label: {
                            VStack(alignment: .trailing, spacing: 1) {
                                Text(bankedDateText(reset))
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                                if let left = BankedResetRow.timeLeft(reset, at: store.now) {
                                    Text("Expires in \(left)")
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(reset.readiness(at: store.now) == .useNow ? Color.roomHot : Color.secondary)
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .phoneGlassCard(cornerRadius: 16)
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets(top: 5, leading: 16, bottom: 5, trailing: 16))
                case .provider(let r):
                    providerRow(r)
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                        .listRowInsets(EdgeInsets(top: 5, leading: 16, bottom: 5, trailing: 16))
                }
            }

            if let limit = store.tier.providerLimit {
                Text("The free plan tracks \(limit) providers. Choose them in Providers.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 4)
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets(top: 4, leading: 20, bottom: 4, trailing: 20))
            }

            if !store.lockedReadings.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Also on your Mac")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 4)
                    VStack(spacing: 0) {
                        ForEach(Array(store.lockedReadings.enumerated()), id: \.element.id) { idx, r in
                            if idx > 0 { Divider().opacity(0.4).padding(.leading, 36) }
                            LockedRow(reading: r)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 10)
                        }
                    }
                    .phoneGlassCard(cornerRadius: 18)
                }
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
                .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 4, trailing: 16))
            }

            Color.clear
                .frame(height: 54)
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(Color.clear)
        .refreshable { await store.sync(reason: "pull") }
        .modifier(RevealOnScroll(reveal: revealBar))
        .navigationDestination(for: ProviderID.self) { id in ProviderDetailView(id: id) }
    }

    private func providerRow(_ r: ProviderReading) -> some View {
        ZStack {
            NavigationLink(value: r.id) { EmptyView() }
                .opacity(0)
            ProviderCard(
                reading: r,
                now: store.now,
                live: tracking.isLive(r.id),
                alerting: AlertWindow.allCases.contains { tracking.alert(r.id, $0) != nil },
                addReset: appearance.givesResets(r.id) ? { quickAddProvider = r.quota.name } : nil
            )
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

    private var providersPage: some View {
        ScrollView {
            LazyVStack(spacing: 12) {
                HomeScreenOverlayControls()
                    .padding(16)
                    .phoneGlassCard(cornerRadius: 20)

                VStack(alignment: .leading, spacing: 0) {
                    HStack {
                        Text("Providers")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button { showBanked = true } label: {
                            Label("Banked resets", systemImage: "clock.arrow.circlepath")
                                .font(.caption.weight(.medium))
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 12)
                    .padding(.bottom, 8)

                    if store.readings.isEmpty {
                        Text("No providers synced yet. Run Roomies Sync on your Mac to see them here.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 16)
                            .padding(.bottom, 14)
                    } else {
                        ForEach(Array(store.readings.enumerated()), id: \.element.id) { idx, r in
                            if idx > 0 { Divider().opacity(0.4).padding(.leading, 48) }
                            providerSettingRow(r)
                        }
                    }
                }
                .padding(.bottom, 6)
                .phoneGlassCard(cornerRadius: 20)

                Color.clear.frame(height: 64)
            }
            .padding(.horizontal, 16)
            .padding(.top, 6)
        }
        .refreshable { await store.sync(reason: "pull") }
    }

    private func providerSettingRow(_ r: ProviderReading) -> some View {
        let on = store.tracked.contains(r.id)
        let statusNote: String = {
            switch r.quota.status {
            case .ok: return "" // no redundant "OK" clutter
            default: return QuotaFormat.status(r.quota)
            }
        }()

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                PhoneVendorMark(id: r.id, size: 20)
                VStack(alignment: .leading, spacing: 1) {
                    Text(r.quota.name)
                        .font(.subheadline.weight(.semibold))
                    if !statusNote.isEmpty {
                        Text(statusNote)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                PhoneLiquidGlassSwitch(
                    isOn: Binding(
                        get: { on },
                        set: { _ in
                            if store.toggleTracked(r.id) == .limitReached { limitAlert = true }
                        }
                    ),
                    label: r.quota.name
                )
            }
            if on {
                HStack(spacing: 16) {
                    Toggle("Gives resets?", isOn: Binding(
                        get: { appearance.givesResets(r.id) },
                        set: { appearance.setGivesResets(r.id, $0) }
                    ))
                    .toggleStyle(PhoneCircularCheckboxStyle(size: 16))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                .padding(.leading, 30)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private func bankedDateText(_ reset: BankedReset) -> String {
        let format = DateFormatter()
        format.timeZone = reset.timeZone
        format.setLocalizedDateFormatFromTemplate(reset.includesTime ? "MMMd jmm" : "EEEMMMd")
        return format.string(from: reset.date)
    }
}

private struct QuickAddTarget: Identifiable {
    let name: String
    var id: String { name }
}

/// Sort and settings in one Liquid Glass pill at the bottom right (Settings-only on tabs where Sort doesn't apply).
private struct ControlPill: View {
    @Binding var sort: ProviderSort
    @Binding var showSettings: Bool
    var showSort: Bool = true
    var touched: () -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let dark = scheme == .dark
        HStack(spacing: showSort ? 10 : 0) {
            if showSort {
                Menu {
                    Picker("Sort", selection: $sort) {
                        ForEach(ProviderSort.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                } label: {
                    Image(systemName: "arrow.up.arrow.down").frame(width: 46, height: 44)
                }
                .simultaneousGesture(TapGesture().onEnded { touched() })
                .accessibilityLabel("Sort")
                .accessibilityValue(sort.title)
                Divider().frame(height: 22)
            }
            Button { showSettings = true } label: {
                Image(systemName: "gearshape").frame(width: 44, height: 44)
            }
            .accessibilityLabel("Settings")
        }
        .font(.body.weight(.medium))
        .foregroundStyle(.primary)
        .padding(.horizontal, showSort ? 8 : 2)
        .background(Capsule().fill(.ultraThinMaterial))
        .overlay(
            Capsule().strokeBorder(
                LinearGradient(
                    colors: [Color.white.opacity(dark ? 0.36 : 0.85), Color.white.opacity(dark ? 0.10 : 0.28)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ),
                lineWidth: 0.75
            )
        )
        .shadow(color: .black.opacity(dark ? 0.30 : 0.14), radius: 10, y: 3)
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
                if origin == .sample {
                    Button("Exit sample data") { store.setShowSampleData(false) }
                        .font(.footnote)
                        .buttonStyle(.borderless)
                        .accessibilityIdentifier("dashboard-exit-sample")
                }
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
            let receipt = store.diagnosticReceipt
            if receipt.verdict == .clockSkew {
                Label("\(receipt.headline): \(receipt.detail)", systemImage: "clock.badge.exclamationmark")
                    .font(.footnote).foregroundStyle(.orange)
            } else if (receipt.verdict == .environmentMismatch || receipt.verdict == .schemaOrDecodeProblem),
                      store.cloudIssue == nil {
                Label("\(receipt.headline): \(receipt.detail)", systemImage: "exclamationmark.icloud")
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
    var addReset: (() -> Void)? = nil

    var body: some View {
        let q = reading.quota
        let f = reading.freshness(now: now)
        let windows = Array(q.windows.prefix(ProviderSort.cardWindowLimit))
        let showGeminiGroups = reading.id == .gemini && AntigravityWindowDisplay.showsModelGroups(labels: windows.map(\.label))

        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 8) {
                PhoneVendorMark(id: reading.id, size: 20)
                Text(q.name)
                    .font(.headline)
                    .lineLimit(1)
                if let addReset {
                    PhoneGlassPlusButton(providerName: q.name, action: addReset)
                }
                Spacer(minLength: 4)
                if live {
                    Image(systemName: "smallcircle.filled.circle").font(.caption)
                        .foregroundStyle(RoomTracking.shared.color(reading.id).color)
                }
                if alerting {
                    Image(systemName: "bell.fill").font(.caption).foregroundStyle(.orange)
                }
                if let m = q.measuredAt {
                    Text(f == .fresh ? QuotaFormat.age(m, now: now) : "\(f.label) · \(QuotaFormat.age(m, now: now))")
                        .font(.caption2)
                        .foregroundStyle(f == .stale ? Color.orange : Color.secondary)
                        .lineLimit(1)
                }
            }

            if q.hasReading {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(windows) { w in
                        let title = reading.id == .gemini
                            ? AntigravityWindowDisplay.rowTitle(label: w.label, short: w.shortLabel, showGroups: showGeminiGroups)
                            : w.label
                        WindowLine(window: w, providerID: reading.id, displayTitle: title, freshness: f, now: now)
                    }
                }
            } else {
                Text(QuotaFormat.status(q))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 13)
        .phoneGlassCard(cornerRadius: 20)
        .accessibilityElement(children: .contain)
    }
}

struct WindowLine: View {
    var window: QuotaWindow
    var providerID: ProviderID = .claude
    var displayTitle: String? = nil
    var freshness: Freshness
    var now: Date

    var body: some View {
        let passed = window.resetPassed(at: now)
        let hot = !passed && (window.usedPercent ?? 0) >= 90
        let dimmed = freshness >= .stale

        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(displayTitle ?? window.label)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1)
                if let r = QuotaFormat.reset(window, now: now) {
                    Text("· \(r)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                Text(passed ? "—" : QuotaFormat.percent(window.usedPercent))
                    .font(.subheadline.monospacedDigit().weight(.semibold))
                    .foregroundStyle(hot ? Color.roomHot : Color.primary)
            }
            PhoneQuotaTrack(
                fraction: passed ? 0 : (window.usedPercent ?? 0) / 100.0,
                providerID: providerID,
                hot: hot,
                height: 6,
                dimmed: dimmed
            )
        }
    }
}

struct LockedRow: View {
    @EnvironmentObject private var store: CompanionStore
    var reading: ProviderReading

    var body: some View {
        HStack(spacing: 10) {
            PhoneVendorMark(id: reading.id, size: 18)
            Text(reading.quota.name)
                .font(.subheadline.weight(.medium))
            Spacer()
            Image(systemName: "lock.fill").font(.caption).foregroundStyle(.secondary)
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
        VStack(spacing: 14) {
            Image(systemName: "laptopcomputer.and.iphone")
                .font(.system(size: 40, weight: .light))
                .foregroundStyle(.secondary)
            Text("No Mac has synced yet")
                .font(.headline)
            Text("Roomies on your Mac reads your AI quotas. Run Roomies Sync on that Mac, signed in to the same iCloud account as this iPhone, and your limits appear here.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            HStack(spacing: 10) {
                Button { Task { await store.sync() } } label: {
                    if store.syncing { ProgressView() } else { Text("Check again") }
                }
                .buttonStyle(.borderedProminent)
                Button("Show sample data") { store.setShowSampleData(true) }
                    .buttonStyle(.bordered)
            }
            if let issue = store.cloudIssue {
                Text(issue).font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
        }
        .padding(22)
        .phoneGlassCard(cornerRadius: 22)
        .padding(.horizontal, 20)
    }
}

struct ProviderDetailView: View {
    @EnvironmentObject private var store: CompanionStore
    var id: ProviderID

    var body: some View {
        if let r = store.snapshot.reading(id) ?? store.readings.first(where: { $0.id == id }) {
            let q = r.quota, f = r.freshness(now: store.now)
            let visibleBalances = q.balances.filter {
                !SyncedUsageSummary.isInternalBalance($0)
                && (store.now < ClaudeDuetMerge.promoCutoff || !ClaudeDuetMerge.isDuetPromoBalance($0))
            }
            let showGeminiGroups = id == .gemini && AntigravityWindowDisplay.showsModelGroups(labels: q.windows.map(\.label))

            ZStack {
                PhoneBackdropView()
                ScrollView {
                    VStack(spacing: 14) {
                        VStack(spacing: 12) {
                            HStack(spacing: 10) {
                                PhoneVendorMark(id: id, size: 24)
                                Text(q.name).font(.title3.weight(.bold))
                                Spacer()
                                FreshnessBadge(freshness: f, measuredAt: q.measuredAt, now: store.now)
                            }
                            if let h = q.headline {
                                QuotaRing(used: h.usedPercent, freshness: f, resetPassed: h.resetPassed(at: store.now), lineWidth: 14)
                                    .frame(width: 148, height: 148)
                                    .padding(.vertical, 4)
                                    .accessibilityElement()
                                    .accessibilityLabel(QuotaFormat.accessibility(q, h, freshness: f, now: store.now))
                            }
                            if r.origin != .collector { SampleDataBadge(origin: r.origin) }
                        }
                        .padding(16)
                        .phoneGlassCard(cornerRadius: 22)

                        VStack(alignment: .leading, spacing: 10) {
                            Text("Limits").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                            if q.windows.isEmpty {
                                Text(QuotaFormat.status(q)).foregroundStyle(.secondary)
                            }
                            ForEach(q.windows) { w in
                                let title = id == .gemini
                                    ? AntigravityWindowDisplay.rowTitle(label: w.label, short: w.shortLabel, showGroups: showGeminiGroups)
                                    : w.label
                                WindowLine(window: w, providerID: id, displayTitle: title, freshness: f, now: store.now)
                                    .accessibilityElement(children: .ignore)
                                    .accessibilityLabel(QuotaFormat.accessibility(q, w, freshness: f, now: store.now))
                            }
                        }
                        .padding(16)
                        .phoneGlassCard(cornerRadius: 20)

                        if !visibleBalances.isEmpty {
                            VStack(alignment: .leading, spacing: 8) {
                                Text("Balances").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                ForEach(visibleBalances, id: \.label) { b in
                                    HStack {
                                        Text(b.label).font(.subheadline)
                                        Spacer()
                                        Text(b.value).font(.subheadline.weight(.semibold).monospacedDigit())
                                    }
                                    if let foot = b.footnote {
                                        Text(foot).font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                            }
                            .padding(16)
                            .phoneGlassCard(cornerRadius: 20)
                        }

                        VStack(alignment: .leading, spacing: 8) {
                            Text("Details").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                            if let p = q.product { LabeledContent("Product", value: p) }
                            if let plan = q.plan { LabeledContent("Plan", value: plan) }
                            if let renewal = q.subscriptionRenewalAt {
                                LabeledContent("Subscription renewal", value: renewal.formatted(date: .abbreviated, time: .omitted))
                            }
                            if let promoExp = q.promoExpiresAt {
                                LabeledContent("Promo credit expires", value: promoExp.formatted(date: .abbreviated, time: .shortened))
                            }
                            if let shared = q.sharedWith { LabeledContent("Shares limits with", value: shared.rawValue.capitalized) }
                            if let m = q.measuredAt { LabeledContent("Measured", value: m.formatted(date: .abbreviated, time: .shortened)) }
                            LabeledContent("From", value: r.source.name)
                            if let issue = q.issue { Text(issue).font(.footnote).foregroundStyle(.secondary) }
                            ForEach(q.notes, id: \.self) { Text($0).font(.footnote).foregroundStyle(.secondary) }
                        }
                        .font(.subheadline)
                        .padding(16)
                        .phoneGlassCard(cornerRadius: 20)
                    }
                    .padding(16)
                }
            }
            .navigationTitle(q.name)
            .navigationBarTitleDisplayMode(.inline)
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
