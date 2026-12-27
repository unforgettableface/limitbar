import LimitBarKit
import StoreKit
import SwiftUI

// MARK: - 10-Foot Studio Wallboard for Apple TV (Siri Remote D-pad Focus Navigation)

struct TVWallboardView: View {
    enum Tab: String, Hashable { case limits, pulse, usage, providers }

    @EnvironmentObject private var store: CompanionStore
    @ObservedObject private var pro = ProStore.shared

    @State private var tab: Tab = {
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        if let idx = args.firstIndex(of: "-RoomiesPage"), idx + 1 < args.count,
           let parsed = Tab(rawValue: args[idx + 1]) {
            return parsed
        }
        #endif
        return .limits
    }()
    @State private var detailReading: ProviderReading?
    @State private var usageRange: UsageRange = .week
    @State private var showPaywall = false
    @State private var limitAlert = false
    @AppStorage("dashboard.bankedResets.v1") private var resetsData = Data()

    enum UsageRange: Hashable { case today, week }

    private var manualResets: [BankedReset] {
        (try? JSONDecoder().decode([BankedReset].self, from: resetsData)) ?? []
    }
    private var allResets: [BankedReset] {
        let live = BankedResetUpkeep.all(manual: manualResets, readings: store.snapshot.readings)
        return live.isEmpty ? store.fixtureBankedResetsIfEnabled() : live
    }

    var body: some View {
        ZStack {
            TVBackdropView()
            TabView(selection: $tab) {
                wallboardTab
                    .tabItem { Label("Wallboard", systemImage: "rectangle.grid.3x2.fill") }
                    .tag(Tab.limits)

                pulseTab
                    .tabItem { Label("Pulse", systemImage: "sparkles") }
                    .tag(Tab.pulse)

                usageTab
                    .tabItem { Label("Usage", systemImage: "chart.bar.fill") }
                    .tag(Tab.usage)

                providersTab
                    .tabItem { Label("Providers", systemImage: "switch.2") }
                    .tag(Tab.providers)
            }
        }
        .sheet(item: $detailReading) { r in
            TVProviderDetailModal(reading: r)
                .environmentObject(store)
        }
        .sheet(isPresented: $showPaywall) {
            SubscriptionStoreView(productIDs: ProConfig.productIDs) {
                VStack(spacing: 16) {
                    Text("Roomies Pro").font(.largeTitle.bold())
                    Text("Track every AI provider across Apple TV, iPhone, iPad, Watch, and Vision Pro.")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .alert("Free limit reached", isPresented: $limitAlert) {
            Button("Get More Roomies") { showPaywall = true }
            Button("OK", role: .cancel) {}
        } message: { Text("Untrack a provider first, or upgrade to Roomies Pro.") }
    }

    // MARK: 1. Wallboard

    private var wallboardTab: some View {
        let macSilent = store.macIsSilent && store.snapshot.hasRealData
        let available = AmbientIntelligence.availableNow(readings: store.intelligenceReadings, now: store.now, macSilent: macSilent)
        let events = AmbientIntelligence.lifecycleEvents(readings: store.intelligenceReadings, banked: allResets, now: store.now, macSilent: macSilent)
        let fleet = AmbientIntelligence.fleetHealth(readings: store.intelligenceReadings, now: store.now, macSilent: macSilent)

        return ScrollView {
            VStack(alignment: .leading, spacing: 32) {
                // Header
                HStack(alignment: .center, spacing: 20) {
                    Text("Roomies")
                        .font(.system(size: 48, weight: .bold, design: .rounded))
                    if let origin = store.activeNonRealOrigin {
                        Label(origin == .fixture ? "Test data" : "Sample data", systemImage: "flask")
                            .font(.system(size: 20, weight: .bold))
                            .padding(.horizontal, 16)
                            .padding(.vertical, 8)
                            .background(Capsule().fill(Color.purple.opacity(0.28)))
                            .foregroundStyle(.purple)
                    }
                    Spacer()
                    Text(store.now.formatted(date: .abbreviated, time: .shortened))
                        .font(.system(size: 24, weight: .medium).monospacedDigit())
                        .foregroundStyle(.secondary)
                }

                // Top 3-Card Hero Ribbon
                HStack(spacing: 26) {
                    // Card 1: Available Now
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Text("AVAILABLE NOW")
                                .font(.system(size: 18, weight: .bold))
                                .foregroundStyle(.secondary)
                            Spacer()
                            if let origin = store.activeNonRealOrigin {
                                Label(origin == .fixture ? "Test data" : "Sample data", systemImage: "flask")
                                    .font(.system(size: 15, weight: .bold))
                                    .padding(.horizontal, 12).padding(.vertical, 5)
                                    .background(Capsule().fill(Color.purple.opacity(0.35)))
                                    .foregroundStyle(Color.purple)
                            } else {
                                let conf: TelemetryConfidence = available.recommended != nil ? .verified : (available.staleUnverified.isEmpty ? .unavailable : .stale)
                                Text(conf.label.uppercased())
                                    .font(.system(size: 15, weight: .bold))
                                    .padding(.horizontal, 12).padding(.vertical, 5)
                                    .background(Capsule().fill(conf.tint.opacity(0.24)))
                                    .foregroundStyle(conf.tint)
                            }
                        }
                        if let rec = available.recommended, let rem = rec.bindingRemainingPercent {
                            HStack(spacing: 14) {
                                RoomVendorMark(id: rec.id, size: 36)
                                Text(rec.reading.quota.name).font(.system(size: 32, weight: .bold)).lineLimit(1)
                            }
                            Text("\(QuotaFormat.percent(rem)) left")
                                .font(.system(size: 58, weight: .bold, design: .rounded).monospacedDigit())
                                .foregroundStyle(rec.capacityState == .verifiedLow ? Color.orange : Color.green)
                            if let win = rec.bindingWindow {
                                Text([win.label, QuotaFormat.reset(win, now: store.now)].compactMap { $0 }.joined(separator: " · "))
                                    .font(.system(size: 20))
                                    .foregroundStyle(.secondary)
                            }
                        } else {
                            Spacer()
                            Text(available.staleUnverified.isEmpty ? "No verified capacity" : "Telemetry stale")
                                .font(.system(size: 30, weight: .bold))
                            Text("Unknown is never shown as available")
                                .font(.system(size: 20)).foregroundStyle(.secondary)
                            Spacer()
                        }
                    }
                    .padding(28)
                    .frame(maxWidth: .infinity, minHeight: 230, alignment: .topLeading)
                    .tvGlassCard()

                    // Card 2: Next Reset & Capacity Clock
                    VStack(alignment: .leading, spacing: 12) {
                        Text("NEXT DEADLINE")
                            .font(.system(size: 18, weight: .bold))
                            .foregroundStyle(.secondary)
                        if let next = events.first {
                            Text(next.countdown(at: store.now))
                                .font(.system(size: 54, weight: .bold, design: .rounded).monospacedDigit())
                                .foregroundStyle(next.kind.tint)
                            Text(next.title)
                                .font(.system(size: 26, weight: .bold)).lineLimit(1)
                            Text(next.kind.badgeLabel)
                                .font(.system(size: 20, weight: .semibold))
                                .foregroundStyle(next.kind.tint)
                        } else {
                            Spacer()
                            Text("None scheduled").font(.system(size: 28, weight: .bold))
                            Spacer()
                        }
                        Spacer(minLength: 0)
                        // Simple 7-day timeline strip
                        HStack(spacing: 8) {
                            ForEach(events.prefix(5)) { ev in
                                Circle().fill(ev.kind.tint).frame(width: 12, height: 12)
                            }
                            Spacer()
                            Text("Reset · Promo · Renewal").font(.system(size: 16)).foregroundStyle(.secondary)
                        }
                    }
                    .padding(28)
                    .frame(maxWidth: .infinity, minHeight: 230, alignment: .topLeading)
                    .tvGlassCard()

                    // Card 3: Fleet Health & Sync
                    VStack(alignment: .leading, spacing: 14) {
                        Text("FLEET HEALTH")
                            .font(.system(size: 18, weight: .bold))
                            .foregroundStyle(.secondary)
                        Text(fleet.headlineSummary)
                            .font(.system(size: 32, weight: .bold))
                        if let src = store.snapshot.envelopes.first?.envelope {
                            Text("\(src.source.name) · updated \(QuotaFormat.age(src.generatedAt, now: store.now))")
                                .font(.system(size: 20))
                                .foregroundStyle(store.macIsSilent ? Color.orange : Color.secondary)
                        } else {
                            Text("No Mac synced yet").font(.system(size: 20)).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                        Button {
                            Task { await store.sync(reason: "tv-manual") }
                        } label: {
                            Label(store.syncing ? "Syncing…" : "Sync Now", systemImage: "arrow.triangle.2.circlepath")
                                .font(.system(size: 22, weight: .semibold))
                                .frame(maxWidth: .infinity)
                        }
                    }
                    .padding(28)
                    .frame(maxWidth: .infinity, minHeight: 230, alignment: .topLeading)
                    .tvGlassCard()
                }

                // 3-Column Provider Wallboard Grid
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 26), GridItem(.flexible(), spacing: 26), GridItem(.flexible(), spacing: 26)], spacing: 26) {
                    ForEach(store.trackedReadings) { r in
                        Button { detailReading = r } label: {
                            tvProviderCard(r)
                        }
                        .buttonStyle(.card)
                    }
                }

                if !BankedReset.active(allResets, at: store.now).isEmpty {
                    VStack(alignment: .leading, spacing: 14) {
                        Text("Banked Resets")
                            .font(.system(size: 24, weight: .bold))
                            .foregroundStyle(.secondary)
                        HStack(spacing: 22) {
                            ForEach(BankedReset.active(allResets, at: store.now).prefix(4)) { reset in
                                HStack(spacing: 12) {
                                    RoomReadinessDot(readiness: reset.readiness(at: store.now), size: 12)
                                    Text("\(reset.provider) \(reset.count == 1 ? "reset" : "×\(reset.count)")")
                                        .font(.system(size: 24, weight: .bold))
                                    if let left = reset.countdown(at: store.now) {
                                        Text(left)
                                            .font(.system(size: 22).monospacedDigit())
                                            .foregroundStyle(reset.readiness(at: store.now) == .useNow ? Color.roomHot : Color.secondary)
                                    }
                                }
                                .padding(.horizontal, 22)
                                .padding(.vertical, 14)
                                .tvGlassCard()
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 64)
            .padding(.vertical, 44)
        }
    }

    private func tvProviderCard(_ r: ProviderReading) -> some View {
        let q = r.quota
        let f = r.freshness(now: store.now)
        let h = q.headline ?? q.windows.first
        let passed = h?.resetPassed(at: store.now) ?? false
        let showGeminiGroups = r.id == .gemini && AntigravityWindowDisplay.showsModelGroups(labels: q.windows.map(\.label))

        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                QuotaRing(used: h?.usedPercent, freshness: f, resetPassed: passed, lineWidth: 9, showsText: true)
                    .frame(width: 74, height: 74)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        RoomVendorMark(id: r.id, size: 24)
                        Text(q.name).font(.system(size: 25, weight: .bold)).lineLimit(1)
                    }
                    let planAndLeft = [
                        q.plan ?? q.product,
                        passed ? nil : h?.remainingPercent.map { "\(QuotaFormat.percent($0)) left" },
                    ].compactMap { $0 }.joined(separator: " · ")
                    if !planAndLeft.isEmpty {
                        Text(planAndLeft).font(.system(size: 17)).foregroundStyle(.secondary).lineLimit(1)
                    }
                    if f != .fresh {
                        Text(f.label)
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(f == .stale ? Color.orange : Color.secondary)
                    }
                }
                Spacer(minLength: 0)
            }

            if q.hasReading {
                VStack(alignment: .leading, spacing: 7) {
                    ForEach(Array(q.windows.prefix(2))) { w in
                        let wp = w.resetPassed(at: store.now)
                        let hot = !wp && (w.usedPercent ?? 0) >= 85
                        let title = r.id == .gemini
                            ? AntigravityWindowDisplay.rowTitle(label: w.label, short: w.shortLabel, showGroups: showGeminiGroups)
                            : w.label
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(title).font(.system(size: 18, weight: .medium)).lineLimit(1)
                                Spacer()
                                Text(wp ? "—" : "\(QuotaFormat.percent(w.usedPercent)) used")
                                    .font(.system(size: 17, weight: .bold).monospacedDigit())
                                    .foregroundStyle(hot ? Color.roomHot : Color.primary)
                            }
                            RoomQuotaTrack(fraction: wp ? 0 : (w.usedPercent ?? 0) / 100.0, providerID: r.id, hot: hot, height: 8, dimmed: f >= .stale)
                            if let reset = QuotaFormat.reset(w, now: store.now) {
                                Text(reset).font(.system(size: 15)).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            } else {
                Text(QuotaFormat.status(q))
                    .font(.system(size: 20))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, minHeight: 208, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 24, style: .continuous).fill(Color.white.opacity(0.08)))
    }

    // MARK: 2. 10-Foot Pulse Intelligence

    private var pulseTab: some View {
        let macSilent = store.macIsSilent && store.snapshot.hasRealData
        let readings = store.intelligenceReadings
        let alerts = AmbientIntelligence.quotaGuardian(readings: readings, banked: allResets, history: store.quotaHistory, now: store.now, macSilent: macSilent)
        let forecasts = AmbientIntelligence.usageForecast(readings: readings, history: store.quotaHistory, now: store.now, macSilent: macSilent)
        let subs = AmbientIntelligence.subscriptionIntelligence(readings: readings, banked: allResets, now: store.now, macSilent: macSilent)
        let models = AmbientIntelligence.modelAvailability(readings: readings, now: store.now, macSilent: macSilent)

        return ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                HStack(spacing: 20) {
                    Text("Ambient Intelligence")
                        .font(.system(size: 44, weight: .bold, design: .rounded))
                    if let origin = store.activeNonRealOrigin {
                        Label(origin == .fixture ? "Test data" : "Sample data", systemImage: "flask")
                            .font(.system(size: 20, weight: .bold))
                            .padding(.horizontal, 16)
                            .padding(.vertical, 8)
                            .background(Capsule().fill(Color.purple.opacity(0.32)))
                            .foregroundStyle(.purple)
                    }
                }

                LazyVGrid(columns: [GridItem(.flexible(), spacing: 28), GridItem(.flexible(), spacing: 28)], spacing: 28) {
                    VStack(alignment: .leading, spacing: 14) {
                        Text("QUOTA GUARDIAN").font(.system(size: 20, weight: .bold)).foregroundStyle(.secondary)
                        if alerts.isEmpty {
                            Text("All verified pools calm").font(.system(size: 28, weight: .bold)).foregroundStyle(.green)
                        } else {
                            ForEach(alerts.prefix(4)) { a in
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(a.headline).font(.system(size: 24, weight: .bold))
                                        .foregroundStyle(a.severity == .critical ? Color.red : (a.severity == .warning ? Color.orange : Color.primary))
                                    Text(a.detail).font(.system(size: 19)).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                    .padding(30).frame(maxWidth: .infinity, minHeight: 280, alignment: .topLeading).tvGlassCard()

                    VStack(alignment: .leading, spacing: 14) {
                        Text("USAGE FORECAST").font(.system(size: 20, weight: .bold)).foregroundStyle(.secondary)
                        ForEach(forecasts.prefix(4)) { item in
                            HStack {
                                RoomVendorMark(id: item.providerID, size: 22)
                                Text("\(item.providerName) · \(item.windowLabel)").font(.system(size: 22, weight: .semibold)).lineLimit(1)
                                Spacer()
                                Text(item.paceSummary).font(.system(size: 20).monospacedDigit()).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .padding(30).frame(maxWidth: .infinity, minHeight: 280, alignment: .topLeading).tvGlassCard()

                    VStack(alignment: .leading, spacing: 14) {
                        Text("SUBSCRIPTION PULSE").font(.system(size: 20, weight: .bold)).foregroundStyle(.secondary)
                        HStack(spacing: 32) {
                            VStack(alignment: .leading) {
                                Text(UsageCost.formatWholeUSD(subs.knownMonthlySpendUSD) + "/mo")
                                    .font(.system(size: 40, weight: .bold, design: .rounded).monospacedDigit())
                                Text("Known plans (excl. est.)").font(.system(size: 18)).foregroundStyle(.secondary)
                            }
                            VStack(alignment: .leading) {
                                Text(UsageCost.formatWholeUSD(subs.estimatedMonthlyValueUSD) + "/mo")
                                    .font(.system(size: 40, weight: .bold, design: .rounded).monospacedDigit())
                                    .foregroundStyle(.green)
                                Text("Estimated value").font(.system(size: 18)).foregroundStyle(.secondary)
                            }
                        }
                        ForEach(subs.items.prefix(3)) { item in
                            HStack {
                                Text(item.providerName).font(.system(size: 22, weight: .semibold))
                                Text(item.planName).font(.system(size: 20)).foregroundStyle(.secondary)
                                Spacer()
                                Text(item.tier.rawValue).font(.system(size: 20, weight: .bold))
                                    .foregroundStyle(item.tier == .underused ? Color.orange : Color.green)
                            }
                        }
                    }
                    .padding(30).frame(maxWidth: .infinity, minHeight: 280, alignment: .topLeading).tvGlassCard()

                    VStack(alignment: .leading, spacing: 14) {
                        Text("MODEL AVAILABILITY").font(.system(size: 20, weight: .bold)).foregroundStyle(.secondary)
                        if models.isEmpty {
                            Text("No independently verifiable per-model buckets reported.").font(.system(size: 22)).foregroundStyle(.secondary)
                        } else {
                            ForEach(models.prefix(4)) { m in
                                HStack {
                                    RoomVendorMark(id: m.providerID, size: 22)
                                    Text("\(m.providerName) · \(m.modelLabel)").font(.system(size: 22, weight: .semibold)).lineLimit(1)
                                    Spacer()
                                    Text(m.confidence == .verified ? (m.remainingPercent.map { "\(QuotaFormat.percent($0)) left" } ?? "—") : m.confidence.label)
                                        .font(.system(size: 22, weight: .bold).monospacedDigit())
                                }
                            }
                        }
                    }
                    .padding(30).frame(maxWidth: .infinity, minHeight: 280, alignment: .topLeading).tvGlassCard()
                }
            }
            .padding(.horizontal, 64)
            .padding(.vertical, 44)
        }
    }

    // MARK: 3. Usage Value Board

    private var usageTab: some View {
        let macSilent = store.macIsSilent && store.snapshot.hasRealData
        let history = AmbientIntelligence.usageHistory(readings: store.intelligenceReadings, now: store.now, macSilent: macSilent)
        let total = usageRange == .week ? history.totalWeekUSD : history.totalTodayUSD

        return ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                HStack(alignment: .center) {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(alignment: .firstTextBaseline, spacing: 14) {
                            Text(UsageCost.formatWholeUSD(total))
                                .font(.system(size: 64, weight: .bold, design: .rounded).monospacedDigit())
                            Text("estimated")
                                .font(.system(size: 26))
                                .foregroundStyle(.secondary)
                            if let origin = store.activeNonRealOrigin {
                                Label(origin == .fixture ? "Test data" : "Sample data", systemImage: "flask")
                                    .font(.system(size: 18, weight: .bold))
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 6)
                                    .background(Capsule().fill(Color.purple.opacity(0.32)))
                                    .foregroundStyle(.purple)
                            }
                        }
                        Text(usageRange == .week ? "Last 7 days · all tracked providers" : "Today · all tracked providers")
                            .font(.system(size: 22)).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Picker("Range", selection: $usageRange) {
                        Text("Today").tag(UsageRange.today)
                        Text("7 days").tag(UsageRange.week)
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 420)
                }
                .padding(32)
                .tvGlassCard()

                LazyVGrid(columns: [GridItem(.flexible(), spacing: 24), GridItem(.flexible(), spacing: 24)], spacing: 24) {
                    ForEach(history.items) { item in
                        HStack(spacing: 18) {
                            RoomVendorMark(id: item.id, size: 36)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(item.providerName).font(.system(size: 28, weight: .bold))
                                if let tok = usageRange == .week ? item.weekTokens : item.todayTokens {
                                    Text("\(UsageCost.compactTokenCount(tok)) tokens").font(.system(size: 20)).foregroundStyle(.secondary)
                                } else {
                                    Text(item.confidence.label).font(.system(size: 20)).foregroundStyle(item.confidence.tint)
                                }
                            }
                            Spacer()
                            let usd = usageRange == .week ? item.weekUSD : item.todayUSD
                            Text(usd.map(UsageCost.formatWholeUSD) ?? "—")
                                .font(.system(size: 40, weight: .bold, design: .rounded).monospacedDigit())
                        }
                        .padding(26)
                        .tvGlassCard()
                    }
                }
            }
            .padding(.horizontal, 64)
            .padding(.vertical, 44)
        }
    }

    // MARK: 4. Providers & Settings

    private var providersTab: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    HStack(spacing: 20) {
                        Text("Providers & Settings")
                            .font(.system(size: 44, weight: .bold, design: .rounded))
                        if let origin = store.activeNonRealOrigin {
                            Label(origin == .fixture ? "Test data" : "Sample data", systemImage: "flask")
                                .font(.system(size: 20, weight: .bold))
                                .padding(.horizontal, 16)
                                .padding(.vertical, 8)
                                .background(Capsule().fill(Color.purple.opacity(0.32)))
                                .foregroundStyle(.purple)
                        }
                    }

                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 24), GridItem(.flexible(), spacing: 24)], spacing: 24) {
                        ForEach(store.readings) { r in
                            let on = store.tracked.contains(r.id)
                            let stale = r.quota.hasReading && r.freshness(now: store.now) >= .stale
                            Button {
                                if store.toggleTracked(r.id) == .limitReached { limitAlert = true }
                            } label: {
                                HStack(spacing: 16) {
                                    RoomVendorMark(id: r.id, size: 30)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(r.quota.name).font(.system(size: 26, weight: .bold))
                                        if stale {
                                            Text("Stale · recheck").font(.system(size: 16, weight: .semibold)).foregroundStyle(.orange)
                                        }
                                    }
                                    Spacer()
                                    Image(systemName: stale ? "clock.badge.exclamationmark" : (on ? "checkmark.circle.fill" : "circle"))
                                        .font(.system(size: 28))
                                        .foregroundStyle(stale ? Color.orange : (on ? Color.green : Color.secondary))
                                }
                                .padding(24)
                            }
                            .buttonStyle(.card)
                        }
                    }

                    HStack(spacing: 24) {
                        Button {
                            Task { await store.sync(reason: "tv-settings") }
                        } label: {
                            Label(store.syncing ? "Syncing…" : "Sync Now", systemImage: "arrow.triangle.2.circlepath")
                                .font(.system(size: 22, weight: .semibold))
                        }

                        if store.activeNonRealOrigin != .fixture {
                            Button {
                                store.setShowSampleData(!store.settings.showSampleData)
                            } label: {
                                Label(store.settings.showSampleData ? "Hide Sample Data" : "Show Sample Data", systemImage: "flask")
                                    .font(.system(size: 22, weight: .semibold))
                            }
                        }

                        if !pro.isPro && !LocalEntitlements.isInternalTestBuild {
                            Button("Get More Roomies") { showPaywall = true }
                                .font(.system(size: 22, weight: .semibold))
                        }

                        NavigationLink("Acknowledgements") {
                            AcknowledgementsView()
                        }
                        .font(.system(size: 22, weight: .semibold))
                    }

                    if let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String {
                        Text("Roomies V\(build) · \(store.diagnosticReceipt.headline)")
                            .font(.system(size: 20))
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 64)
                .padding(.vertical, 44)
            }
        }
    }
}

struct TVProviderDetailModal: View {
    @EnvironmentObject private var store: CompanionStore
    @Environment(\.dismiss) private var dismiss
    var reading: ProviderReading

    var body: some View {
        let q = reading.quota
        let f = reading.freshness(now: store.now)
        ZStack {
            TVBackdropView()
            VStack(spacing: 32) {
                HStack(spacing: 18) {
                    RoomVendorMark(id: reading.id, size: 42)
                    VStack(alignment: .leading) {
                        Text(q.name).font(.system(size: 46, weight: .bold))
                        if let plan = q.plan ?? q.product {
                            Text(plan).font(.system(size: 24)).foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    FreshnessBadge(freshness: f, measuredAt: q.measuredAt, now: store.now)
                        .scaleEffect(1.4)
                    Button("Close") { dismiss() }
                }

                HStack(spacing: 48) {
                    if let h = q.headline {
                        QuotaRing(used: h.usedPercent, freshness: f, resetPassed: h.resetPassed(at: store.now), lineWidth: 20)
                            .frame(width: 240, height: 240)
                    }
                    VStack(alignment: .leading, spacing: 18) {
                        ForEach(q.windows) { w in
                            let passed = w.resetPassed(at: store.now)
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Text(w.label).font(.system(size: 28, weight: .semibold))
                                    Spacer()
                                    Text(passed ? "—" : QuotaFormat.percent(w.usedPercent))
                                        .font(.system(size: 28, weight: .bold).monospacedDigit())
                                }
                                RoomQuotaTrack(fraction: passed ? 0 : (w.usedPercent ?? 0) / 100.0, providerID: reading.id, hot: !passed && (w.usedPercent ?? 0) >= 90, height: 12, dimmed: f >= .stale)
                                if let r = QuotaFormat.reset(w, now: store.now) {
                                    Text(r).font(.system(size: 22)).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
                Spacer()
            }
            .padding(64)
        }
    }
}

private struct TVBackdropView: View {
    var body: some View {
        ZStack {
            LinearGradient(
                colors: [
                    Color(red: 0.04, green: 0.05, blue: 0.11),
                    Color(red: 0.08, green: 0.10, blue: 0.18),
                    Color(red: 0.03, green: 0.04, blue: 0.08),
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            RadialGradient(
                colors: [Color.roomClaude.opacity(0.24), Color.clear],
                center: .topLeading,
                startRadius: 60,
                endRadius: 820
            )
            RadialGradient(
                colors: [Color.roomCodex.opacity(0.18), Color.clear],
                center: .bottomTrailing,
                startRadius: 60,
                endRadius: 860
            )
        }
        .ignoresSafeArea()
    }
}

private extension View {
    func tvGlassCard() -> some View {
        background(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(Color.white.opacity(0.08))
                .overlay(
                    RoundedRectangle(cornerRadius: 24, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.16), lineWidth: 1)
                )
        )
    }
}
