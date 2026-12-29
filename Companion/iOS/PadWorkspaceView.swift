#if os(iOS)
import LimitBarKit
import SwiftUI

/// Rich, direct-action provider inspector shared by iPad and iPhone Duo Book views
/// (replaces touch swipe-actions with explicit Liquid Glass action buttons).
struct RoomiesProviderInspector: View {
    @EnvironmentObject private var store: CompanionStore
    @StateObject private var tracking = RoomTracking.shared
    @StateObject private var appearance = PhoneAppearanceStore.shared

    let providerID: ProviderID
    var onNotify: (ProviderReading) -> Void
    var onColor: (ProviderReading) -> Void
    var onAddReset: (String) -> Void

    var body: some View {
        if let r = store.readings.first(where: { $0.id == providerID }) ?? store.snapshot.reading(providerID) {
            let q = r.quota
            let f = r.freshness(now: store.now)
            let visibleBalances = q.balances.filter {
                !SyncedUsageSummary.isInternalBalance($0)
                && (store.now < ClaudeDuetMerge.promoCutoff || !ClaudeDuetMerge.isDuetPromoBalance($0))
            }
            let showGeminiGroups = providerID == .gemini && AntigravityWindowDisplay.showsModelGroups(labels: q.windows.map(\.label))

            ScrollView {
                VStack(spacing: 14) {
                    VStack(spacing: 12) {
                        HStack(spacing: 10) {
                            RoomVendorMark(id: providerID, size: 26)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(q.name).font(.title3.weight(.bold))
                                if let plan = q.plan ?? q.product {
                                    Text(plan).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                            if let origin = store.activeNonRealOrigin ?? (r.origin != .collector ? r.origin : nil) {
                                SampleDataBadge(origin: origin)
                            } else {
                                FreshnessBadge(freshness: f, measuredAt: q.measuredAt, now: store.now)
                            }
                        }

                        if let h = q.headline {
                            QuotaRing(used: h.usedPercent, freshness: f, resetPassed: h.resetPassed(at: store.now), lineWidth: 14)
                                .frame(width: 148, height: 148)
                                .padding(.vertical, 2)
                                .accessibilityElement()
                                .accessibilityLabel(QuotaFormat.accessibility(q, h, freshness: f, now: store.now))
                        } else {
                            Text(QuotaFormat.status(q))
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(.secondary)
                                .padding(.vertical, 14)
                        }

                        // Direct action buttons (no hidden swipe required on iPad / Duo Book)
                        LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                            inspectorActionButton(
                                title: tracking.isLive(providerID) ? "Stop Live" : "Live Activity",
                                symbol: tracking.isLive(providerID) ? "stop.circle.fill" : "smallcircle.filled.circle",
                                tint: tracking.isLive(providerID) ? .secondary : .green
                            ) {
                                tracking.toggleLive(providerID)
                            }
                            inspectorActionButton(
                                title: tracking.hasAnyAlert(for: providerID) ? "Alerts On" : "Notify",
                                symbol: "bell.fill",
                                tint: .orange
                            ) {
                                onNotify(r)
                            }
                            inspectorActionButton(
                                title: "Ring Color",
                                symbol: "paintpalette.fill",
                                tint: tracking.color(providerID).color
                            ) {
                                onColor(r)
                            }
                            inspectorActionButton(
                                title: "Add Reset",
                                symbol: "plus.circle.fill",
                                tint: .accentColor
                            ) {
                                onAddReset(q.name)
                            }
                        }
                    }
                    .padding(16)
                    .phoneGlassCard(cornerRadius: 22)

                    VStack(alignment: .leading, spacing: 10) {
                        Text("Limits").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        if q.windows.isEmpty {
                            Text(QuotaFormat.status(q)).font(.subheadline).foregroundStyle(.secondary)
                        }
                        ForEach(q.windows) { w in
                            let title = providerID == .gemini
                                ? AntigravityWindowDisplay.rowTitle(label: w.label, short: w.shortLabel, showGroups: showGeminiGroups)
                                : w.label
                            WindowLine(window: w, providerID: providerID, displayTitle: title, freshness: f, now: store.now)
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
                            LabeledContent("Renewal", value: renewal.formatted(date: .abbreviated, time: .omitted))
                        }
                        if let promoExp = q.promoExpiresAt {
                            LabeledContent("Promo expires", value: promoExp.formatted(date: .abbreviated, time: .shortened))
                        }
                        if let shared = q.sharedWith { LabeledContent("Shared with", value: shared.rawValue.capitalized) }
                        if let m = q.measuredAt { LabeledContent("Measured", value: m.formatted(date: .abbreviated, time: .shortened)) }
                        LabeledContent("Source", value: r.source.name)
                        if let issue = q.issue { Text(issue).font(.footnote).foregroundStyle(.secondary) }
                        ForEach(q.notes, id: \.self) { Text($0).font(.footnote).foregroundStyle(.secondary) }
                    }
                    .font(.subheadline)
                    .padding(16)
                    .phoneGlassCard(cornerRadius: 20)
                }
                .padding(.bottom, 20)
            }
        } else {
            VStack(spacing: 10) {
                Image(systemName: "sidebar.right")
                    .font(.largeTitle)
                    .foregroundStyle(.secondary)
                Text("Select a provider")
                    .font(.headline)
                Text("Tap any provider card to inspect its rings, reset schedule, and actions.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .phoneGlassCard(cornerRadius: 22)
        }
    }

    private func inspectorActionButton(title: String, symbol: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: symbol)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(tint)
                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 9)
            .padding(.horizontal, 8)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.06)))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.white.opacity(0.18), lineWidth: 0.6))
        }
        .buttonStyle(.plain)
    }
}

/// Native iPad multi-column workspace using NavigationSplitView, responsive card grid, and pinned Provider Inspector.
struct PadWorkspaceView: View {
    @EnvironmentObject private var store: CompanionStore
    @StateObject private var tracking = RoomTracking.shared
    @StateObject private var appearance = PhoneAppearanceStore.shared

    @State private var page: DashboardView.Page = {
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        if let idx = args.firstIndex(of: "-RoomiesPage"), idx + 1 < args.count,
           let p = DashboardView.Page(rawValue: args[idx + 1]) {
            return p
        }
        #endif
        return .limits
    }()
    @State private var selectedProviderID: ProviderID?
    @State private var showSettings = false
    @State private var showBanked = false
    @State private var showPaywall = false
    @State private var limitAlert = false
    @State private var quickAddProvider: String?
    @State private var notifyFor: ProviderReading?
    @State private var colorFor: ProviderReading?
    @AppStorage("dashboard.sort") private var sort = ProviderSort.standard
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
    private var allResets: [BankedReset] {
        let live = BankedResetUpkeep.all(manual: resets, readings: store.snapshot.readings)
        return live.isEmpty ? store.fixtureBankedResetsIfEnabled() : live
    }
    private var activeProviderID: ProviderID? {
        selectedProviderID ?? store.trackedReadings.first?.id ?? store.readings.first?.id
    }

    var body: some View {
        NavigationSplitView {
            sidebarContent
                .navigationSplitViewColumnWidth(min: 240, ideal: 268, max: 310)
        } detail: {
            ZStack {
                PhoneBackdropView()
                VStack(spacing: 0) {
                    if let origin = store.activeNonRealOrigin {
                        HStack(spacing: 8) {
                            SampleDataBadge(origin: origin)
                            Text("Simulator fixture — not live-account verification.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Spacer()
                            if origin == .sample {
                                Button("Exit sample") { store.setShowSampleData(false) }
                                    .font(.caption.weight(.semibold))
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                        .phoneGlassCard(cornerRadius: 14)
                        .padding(.horizontal, 20)
                        .padding(.top, 12)
                    }

                    switch page {
                    case .limits:
                        padLimitsView
                    case .pulse:
                        padPulseView
                    case .usage:
                        padUsageView
                    case .providers:
                        padProvidersView
                    case .models:
                        ModelIntelligenceView(layoutMode: .splitWide)
                    }
                }
            }
            .toolbar(.hidden, for: .navigationBar)
        }
        .navigationSplitViewStyle(.balanced)
        .sheet(isPresented: $showSettings) { SettingsView().environmentObject(store) }
        .sheet(isPresented: $showBanked) { BankedResetsView(resets: resetBinding, reported: store.reportedResets, now: store.now) }
        .sheet(isPresented: $showPaywall) { PaywallView() }
        .sheet(item: Binding(get: { quickAddProvider.map(PadQuickAddTarget.init(name:)) }, set: { quickAddProvider = $0?.name })) { target in
            let names = store.readings.map(\.quota.name)
            QuickAddResetSheet(initialProvider: target.name, providerOptions: names.isEmpty ? ["Claude", "Codex"] : names) { added in
                resetBinding.wrappedValue = BankedReset.merging([added], into: resets)
            }
        }
        .sheet(item: $notifyFor) { r in NotifySheet(reading: r).presentationDetents([.medium, .large]) }
        .sheet(item: $colorFor) { r in RingColorSheet(reading: r).presentationDetents([.medium, .large]) }
        .alert("Roomies", isPresented: Binding(get: { tracking.message != nil }, set: { if !$0 { tracking.message = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(tracking.message ?? "") }
        .alert("Free limit reached", isPresented: $limitAlert) {
            Button("Get More Roomies") { showPaywall = true }
            Button("OK", role: .cancel) {}
        } message: { Text("Untrack a provider first, or tap Get More Roomies to track them all.") }
        .onAppear {
            if selectedProviderID == nil { selectedProviderID = store.trackedReadings.first?.id }
            BankedResetUpkeep.run(store.snapshot.readings)
            tracking.syncBankedReminders(allResets)
        }
        .background {
            // Keyboard shortcuts for iPad Magic Keyboard
            Group {
                Button("") { Task { await store.sync(reason: "keyboard") } }
                    .keyboardShortcut("r", modifiers: .command)
                Button("") { showSettings = true }
                    .keyboardShortcut(",", modifiers: .command)
            }
            .opacity(0)
            .allowsHitTesting(false)
        }
    }

    private var sidebarContent: some View {
        let macSilent = store.macIsSilent && store.snapshot.hasRealData
        let available = AmbientIntelligence.availableNow(readings: store.intelligenceReadings, now: store.now, macSilent: macSilent)
        let fleet = AmbientIntelligence.fleetHealth(readings: store.intelligenceReadings, now: store.now, macSilent: macSilent)
        let alerts = AmbientIntelligence.quotaGuardian(readings: store.intelligenceReadings, banked: allResets, history: store.quotaHistory, now: store.now, macSilent: macSilent)

        return ZStack {
            PhoneBackdropView()
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 10) {
                    Image(systemName: "square.grid.2x2.fill")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(Color.accentColor)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Roomies")
                            .font(.title3.weight(.bold))
                        Text("iPad Command Deck")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                .padding(.horizontal, 16)
                .padding(.top, 14)

                VStack(spacing: 6) {
                    sidebarRow(.limits, title: "Limits", symbol: "gauge.medium", badge: "\(store.trackedReadings.count)")
                    sidebarRow(.pulse, title: "Pulse", symbol: "sparkles", badge: alerts.isEmpty ? nil : "\(alerts.count)")
                    sidebarRow(.usage, title: "Usage", symbol: "chart.bar.fill", badge: nil)
                    sidebarRow(.providers, title: "Providers", symbol: "switch.2", badge: "\(store.readings.count)")
                    #if DEBUG || ROOMIES_INTERNAL_TEST
                    sidebarRow(.models, title: "Models", symbol: "chart.bar.xaxis", badge: nil)
                    #endif
                }
                .padding(.horizontal, 12)

                // Pinned Available Now summary
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("AVAILABLE NOW")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.secondary)
                        Spacer()
                        if let origin = store.activeNonRealOrigin {
                            SampleDataBadge(origin: origin)
                        } else {
                            WidgetConfidenceChip(
                                confidence: available.recommended != nil ? .verified : (available.staleUnverified.isEmpty ? .unavailable : .stale),
                                compact: true
                            )
                        }
                    }
                    if let rec = available.recommended, let rem = rec.bindingRemainingPercent {
                        HStack(spacing: 8) {
                            RoomVendorMark(id: rec.id, size: 20)
                            Text(rec.reading.quota.name).font(.headline)
                            Spacer()
                            Text("\(QuotaFormat.percent(rem))")
                                .font(.headline.monospacedDigit().weight(.bold))
                                .foregroundStyle(rec.capacityState == .verifiedLow ? Color.orange : Color.green)
                        }
                        if let win = rec.bindingWindow, let r = QuotaFormat.reset(win, now: store.now) {
                            Text("\(win.label) · \(r)")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    } else {
                        Text(available.staleUnverified.isEmpty ? "No verified capacity" : "Telemetry stale")
                            .font(.subheadline.weight(.semibold))
                    }
                    Divider().opacity(0.35)
                    Text(fleet.headlineSummary)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                }
                .padding(14)
                .phoneGlassCard(cornerRadius: 18)
                .padding(.horizontal, 12)

                Spacer()

                VStack(alignment: .leading, spacing: 8) {
                    if let src = store.snapshot.envelopes.first?.envelope {
                        HStack(spacing: 6) {
                            Circle().fill(store.macIsSilent ? Color.orange : Color.green).frame(width: 7, height: 7)
                            Text(src.source.name).font(.caption.weight(.semibold)).lineLimit(1)
                            Spacer()
                            Text(QuotaFormat.age(src.generatedAt, now: store.now))
                                .font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                    HStack(spacing: 8) {
                        Button {
                            Task { await store.sync(reason: "ipad-sidebar") }
                        } label: {
                            Label(store.syncing ? "Syncing…" : "Sync", systemImage: "arrow.triangle.2.circlepath")
                                .font(.caption.weight(.semibold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 7)
                        }
                        .buttonStyle(.bordered)
                        .disabled(store.syncing)

                        Button { showBanked = true } label: {
                            Image(systemName: "clock.arrow.circlepath")
                                .font(.caption.weight(.semibold))
                                .padding(8)
                        }
                        .buttonStyle(.bordered)
                        .accessibilityLabel("Banked resets")

                        Button { showSettings = true } label: {
                            Image(systemName: "gearshape")
                                .font(.caption.weight(.semibold))
                                .padding(8)
                        }
                        .buttonStyle(.bordered)
                        .accessibilityLabel("Settings")
                    }
                }
                .padding(12)
                .phoneGlassCard(cornerRadius: 16)
                .padding(.horizontal, 12)
                .padding(.bottom, 14)
            }
        }
    }

    private func sidebarRow(_ target: DashboardView.Page, title: String, symbol: String, badge: String?) -> some View {
        let active = page == target
        return Button {
            withAnimation(.spring(response: 0.28, dampingFraction: 0.72)) { page = target }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: symbol)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(active ? Color.accentColor : .secondary)
                    .frame(width: 22)
                Text(title)
                    .font(.subheadline.weight(active ? .semibold : .medium))
                    .foregroundStyle(.primary)
                Spacer()
                if let badge {
                    Text(badge)
                        .font(.caption2.monospacedDigit().weight(.semibold))
                        .foregroundStyle(active ? Color.accentColor : .secondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(active ? Color.accentColor.opacity(0.18) : Color.primary.opacity(0.08)))
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(active ? Color.accentColor.opacity(0.14) : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var padLimitsView: some View {
        let macSilent = store.macIsSilent && store.snapshot.hasRealData
        let rows = ResetDashboardRow.ordered(store.trackedReadings, banked: allResets, sort: sort, now: store.now)
        let activeBanked = BankedReset.active(allResets, at: store.now)
        let events = AmbientIntelligence.lifecycleEvents(readings: store.intelligenceReadings, banked: allResets, now: store.now, macSilent: macSilent)

        return HStack(spacing: 16) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    // Top At-a-Glance Ribbon
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Limits")
                                .font(.title2.weight(.bold))
                            if let next = events.first {
                                Text("Next \(next.kind.shortTag.lowercased()): \(next.providerName) in \(next.countdown(at: store.now))")
                                    .font(.caption)
                                    .foregroundStyle(next.kind == .promoCreditExpiry ? Color.orange : Color.secondary)
                            }
                        }
                        Spacer()
                        Menu {
                            Picker("Sort", selection: $sort) {
                                ForEach(ProviderSort.allCases, id: \.self) { Text($0.title).tag($0) }
                            }
                        } label: {
                            Label(sort.title, systemImage: "arrow.up.arrow.down")
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 7)
                                .phoneGlassCard(cornerRadius: 12)
                        }
                        .accessibilityLabel("Sort providers")
                    }

                    if !activeBanked.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 10) {
                                ForEach(activeBanked) { reset in
                                    Button { showBanked = true } label: {
                                        HStack(spacing: 8) {
                                            RoomReadinessDot(readiness: reset.readiness(at: store.now))
                                            Text("\(reset.provider) \(reset.count == 1 ? "reset" : "×\(reset.count)")")
                                                .font(.caption.weight(.semibold))
                                            if let left = BankedResetRow.timeLeft(reset, at: store.now) {
                                                Text(left)
                                                    .font(.caption2.monospacedDigit())
                                                    .foregroundStyle(reset.readiness(at: store.now) == .useNow ? Color.roomHot : Color.secondary)
                                            }
                                            PhoneRemindMeClockButton(reset: reset)
                                        }
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 8)
                                        .phoneGlassCard(cornerRadius: 14)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }

                    let providerRows = rows.compactMap { row -> ProviderReading? in
                        if case .provider(let r) = row { return r }
                        return nil
                    }

                    if store.needsAttention {
                        SyncStatusHeader(problemsOnly: true)
                            .padding(14)
                            .phoneGlassCard(cornerRadius: 16)
                    }

                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 270), spacing: 14)], spacing: 14) {
                        ForEach(providerRows) { r in
                            let selected = activeProviderID == r.id
                            Button { selectedProviderID = r.id } label: {
                                ProviderCard(
                                    reading: r,
                                    now: store.now,
                                    live: tracking.isLive(r.id),
                                    alerting: AlertWindow.allCases.contains { tracking.alert(r.id, $0) != nil },
                                    addReset: appearance.givesResets(r.id) ? { quickAddProvider = r.quota.name } : nil
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                                        .strokeBorder(selected ? Color.accentColor.opacity(0.85) : Color.clear, lineWidth: 1.8)
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    if !store.lockedReadings.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Also on your Mac")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), spacing: 10)], spacing: 10) {
                                ForEach(store.lockedReadings) { r in
                                    LockedRow(reading: r)
                                        .padding(.horizontal, 14)
                                        .padding(.vertical, 10)
                                        .phoneGlassCard(cornerRadius: 14)
                                }
                            }
                        }
                    }
                }
                .padding(.vertical, 16)
            }
            .refreshable { await store.sync(reason: "ipad-pull") }

            // Pinned Inspector Pane
            if let id = activeProviderID {
                RoomiesProviderInspector(
                    providerID: id,
                    onNotify: { notifyFor = $0 },
                    onColor: { colorFor = $0 },
                    onAddReset: { quickAddProvider = $0 }
                )
                .frame(width: 340)
                .padding(.top, 16)
            }
        }
        .padding(.horizontal, 20)
    }

    private var padPulseView: some View {
        let macSilent = store.macIsSilent && store.snapshot.hasRealData
        let readings = store.intelligenceReadings
        let available = AmbientIntelligence.availableNow(readings: readings, now: store.now, macSilent: macSilent)
        let events = AmbientIntelligence.lifecycleEvents(readings: readings, banked: allResets, now: store.now, macSilent: macSilent)
        let fleet = AmbientIntelligence.fleetHealth(readings: readings, now: store.now, macSilent: macSilent)
        let alerts = AmbientIntelligence.quotaGuardian(readings: readings, banked: allResets, history: store.quotaHistory, now: store.now, macSilent: macSilent)
        let forecasts = AmbientIntelligence.usageForecast(readings: readings, history: store.quotaHistory, now: store.now, macSilent: macSilent)
        let subs = AmbientIntelligence.subscriptionIntelligence(readings: readings, banked: allResets, now: store.now, macSilent: macSilent)
        let history = AmbientIntelligence.usageHistory(readings: readings, now: store.now, macSilent: macSilent)
        let models = AmbientIntelligence.modelAvailability(readings: readings, now: store.now, macSilent: macSilent)

        return ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Ambient Pulse")
                    .font(.title2.weight(.bold))

                AvailableNowSurface(report: available, family: .systemExtraLarge, now: store.now)
                    .padding(18)
                    .frame(maxWidth: .infinity, minHeight: 220, alignment: .topLeading)
                    .phoneGlassCard(cornerRadius: 24)

                NextResetSurface(events: events, family: .systemExtraLarge, now: store.now)
                    .padding(18)
                    .frame(maxWidth: .infinity, minHeight: 196, alignment: .topLeading)
                    .phoneGlassCard(cornerRadius: 24)

                LazyVGrid(columns: [GridItem(.adaptive(minimum: 340), spacing: 16)], spacing: 16) {
                    AIFleetSurface(fleet: fleet, family: .systemMedium, now: store.now)
                        .padding(16)
                        .frame(maxWidth: .infinity, minHeight: 180, alignment: .topLeading)
                        .phoneGlassCard(cornerRadius: 22)

                    QuotaGuardianSurface(alerts: alerts, family: .systemLarge)
                        .padding(16)
                        .frame(maxWidth: .infinity, minHeight: 180, alignment: .topLeading)
                        .phoneGlassCard(cornerRadius: 22)

                    UsageForecastSurface(items: forecasts, family: .systemLarge, now: store.now)
                        .padding(16)
                        .frame(maxWidth: .infinity, minHeight: 180, alignment: .topLeading)
                        .phoneGlassCard(cornerRadius: 22)

                    SubscriptionPulseSurface(report: subs, family: .systemLarge, now: store.now)
                        .padding(16)
                        .frame(maxWidth: .infinity, minHeight: 180, alignment: .topLeading)
                        .phoneGlassCard(cornerRadius: 22)

                    UsageHistorySurface(report: history, family: .systemMedium)
                        .padding(16)
                        .frame(maxWidth: .infinity, minHeight: 180, alignment: .topLeading)
                        .phoneGlassCard(cornerRadius: 22)

                    if !models.isEmpty {
                        ModelAvailabilitySurface(items: models, family: .systemLarge, now: store.now, origin: store.activeNonRealOrigin)
                            .padding(16)
                            .frame(maxWidth: .infinity, minHeight: 180, alignment: .topLeading)
                            .phoneGlassCard(cornerRadius: 22)
                    }
                }
            }
            .padding(20)
        }
        .refreshable { await store.sync(reason: "ipad-pulse-pull") }
    }

    private var padUsageView: some View {
        let macSilent = store.macIsSilent && store.snapshot.hasRealData
        let subs = AmbientIntelligence.subscriptionIntelligence(readings: store.intelligenceReadings, banked: allResets, now: store.now, macSilent: macSilent)
        let history = AmbientIntelligence.usageHistory(readings: store.intelligenceReadings, now: store.now, macSilent: macSilent)
        let alerts = AmbientIntelligence.quotaGuardian(readings: store.intelligenceReadings, banked: allResets, history: store.quotaHistory, now: store.now, macSilent: macSilent)
        return HStack(alignment: .top, spacing: 16) {
            UsageTabView()
                .frame(maxWidth: .infinity)
            ScrollView {
                VStack(spacing: 14) {
                    SubscriptionPulseSurface(report: subs, family: .systemLarge, now: store.now)
                        .padding(16)
                        .phoneGlassCard(cornerRadius: 22)
                    UsageHistorySurface(report: history, family: .systemMedium)
                        .padding(16)
                        .phoneGlassCard(cornerRadius: 22)
                    QuotaGuardianSurface(alerts: alerts, family: .systemMedium)
                        .padding(16)
                        .phoneGlassCard(cornerRadius: 22)
                }
                .padding(.top, 12)
                .padding(.trailing, 20)
            }
            .frame(width: 340)
        }
    }

    private var padProvidersView: some View {
        ScrollView {
            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: 0) {
                    HStack {
                        Text("Tracked Providers")
                            .font(.headline)
                        Spacer()
                        Button("Banked resets", systemImage: "clock.arrow.circlepath") { showBanked = true }
                            .font(.caption.weight(.semibold))
                    }
                    .padding(16)
                    ForEach(Array(store.readings.enumerated()), id: \.element.id) { idx, r in
                        if idx > 0 { Divider().opacity(0.4).padding(.leading, 48) }
                        let on = store.tracked.contains(r.id)
                        let stale = r.quota.hasReading && r.freshness(now: store.now) >= .stale
                        HStack(spacing: 12) {
                            RoomVendorMark(id: r.id, size: 22)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(r.quota.name).font(.subheadline.weight(.semibold))
                                if stale {
                                    Text("Stale · last known \(r.quota.measuredAt.map { QuotaFormat.age($0, now: store.now) } ?? "")")
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(.orange)
                                } else if r.quota.status != .ok {
                                    Text(QuotaFormat.status(r.quota)).font(.caption2).foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                            if on {
                                Toggle("Gives resets", isOn: Binding(
                                    get: { appearance.givesResets(r.id) },
                                    set: { appearance.setGivesResets(r.id, $0) }
                                ))
                                .toggleStyle(PhoneCircularCheckboxStyle(size: 16))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .padding(.trailing, 8)
                            }
                            PhoneLiquidGlassSwitch(
                                isOn: Binding(
                                    get: { on },
                                    set: { _ in if store.toggleTracked(r.id) == .limitReached { limitAlert = true } }
                                ),
                                label: r.quota.name
                            )
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                    }
                    if !store.availableCatalogProviders.isEmpty {
                        Divider().opacity(0.4).padding(.vertical, 4)
                        Text("Enable on Mac")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 6)
                        ForEach(store.availableCatalogProviders) { entry in
                            let pending = store.pendingProviderActions[entry.id]
                            HStack(spacing: 12) {
                                RoomVendorMark(id: entry.id, size: 22)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(entry.name).font(.subheadline.weight(.semibold))
                                    Text(pending == .enable ? "Requested on Mac…" : entry.setupHint)
                                        .font(.caption2)
                                        .foregroundStyle(pending == .enable ? .orange : .secondary)
                                }
                                Spacer()
                                Button(pending == .enable ? "Queued" : "Enable") {
                                    Task { await store.requestProviderAction(entry.id, action: .enable) }
                                }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.small)
                                .disabled(pending == .enable)
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 8)
                        }
                    }
                }
                .phoneGlassCard(cornerRadius: 22)
                .frame(maxWidth: .infinity)

                VStack(spacing: 16) {
                    HomeScreenOverlayControls()
                        .padding(16)
                        .phoneGlassCard(cornerRadius: 22)
                }
                .frame(width: 340)
            }
            .padding(20)
        }
    }
}

private struct PadQuickAddTarget: Identifiable {
    let name: String
    var id: String { name }
}
#endif
