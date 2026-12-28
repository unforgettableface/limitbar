import Charts
import LimitBarKit
import RealityKit
import StoreKit
import SwiftUI

// MARK: - Primary Spatial Command Deck

struct VisionCommandDeckView: View {
    enum Tab: String, Hashable {
        case limits, pulse, usage, providers
        #if DEBUG || ROOMIES_INTERNAL_TEST
        case models
        #endif
    }

    @EnvironmentObject private var store: CompanionStore
    @ObservedObject private var pro = ProStore.shared
    @Environment(\.openWindow) private var openWindow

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
    @State private var selectedProviderID: ProviderID?
    @State private var usageRange: UsageRange = .week
    @State private var showPaywall = false
    @State private var limitAlert = false
    @State private var quickResetText = ""
    @State private var quickResetProvider = "Codex"
    @AppStorage("dashboard.bankedResets.v1") private var resetsData = Data()

    enum UsageRange: Hashable { case today, week }

    private var manualResets: [BankedReset] {
        (try? JSONDecoder().decode([BankedReset].self, from: resetsData)) ?? []
    }
    private var allResets: [BankedReset] {
        let live = BankedResetUpkeep.all(manual: manualResets, readings: store.snapshot.readings)
        return live.isEmpty ? store.fixtureBankedResetsIfEnabled() : live
    }
    private var activeProviderID: ProviderID? {
        selectedProviderID ?? store.trackedReadings.first?.id ?? store.readings.first?.id
    }

    var body: some View {
        TabView(selection: $tab) {
            fleetTab
                .tabItem { Label("Fleet", systemImage: "gauge.medium") }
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

            #if DEBUG || ROOMIES_INTERNAL_TEST
            VisionModelsTabView()
                .tabItem { Label("Models", systemImage: "chart.bar.xaxis") }
                .tag(Tab.models)
            #endif
        }
        .glassBackgroundEffect()
        .sheet(isPresented: $showPaywall) {
            NavigationStack {
                SubscriptionStoreView(productIDs: ProConfig.productIDs) {
                    VStack(spacing: 10) {
                        Image(systemName: "rectangle.stack.badge.plus").font(.largeTitle)
                        Text("Roomies Pro").font(.title.bold())
                        Text("Track every provider across Vision Pro, iPhone, iPad, Watch, and Apple TV.")
                            .foregroundStyle(.secondary)
                    }
                    .padding()
                }
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { showPaywall = false } } }
            }
        }
        .alert("Free limit reached", isPresented: $limitAlert) {
            Button("Get More Roomies") { showPaywall = true }
            Button("OK", role: .cancel) {}
        } message: { Text("Untrack a provider first, or upgrade to track them all.") }
        .onAppear {
            if selectedProviderID == nil { selectedProviderID = store.trackedReadings.first?.id }
        }
    }

    // MARK: 1. Fleet Spatial Split View

    private var fleetTab: some View {
        let macSilent = store.macIsSilent && store.snapshot.hasRealData
        let available = AmbientIntelligence.availableNow(readings: store.intelligenceReadings, now: store.now, macSilent: macSilent)
        let fleet = AmbientIntelligence.fleetHealth(readings: store.intelligenceReadings, now: store.now, macSilent: macSilent)

        return VStack(spacing: 16) {
            // Spatial Ornament Header Bar
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 8) {
                        Text("Roomies").font(.title.bold())
                        if let origin = store.activeNonRealOrigin {
                            SampleDataBadge(origin: origin)
                        }
                    }
                    Text(fleet.headlineSummary + (store.snapshot.latestGeneratedAt.map { " · Mac \(QuotaFormat.age($0, now: store.now))" } ?? ""))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }

                if let rec = available.recommended, let rem = rec.bindingRemainingPercent {
                    HStack(spacing: 8) {
                        RoomVendorMark(id: rec.id, size: 20)
                        Text("\(rec.reading.quota.name) · \(QuotaFormat.percent(rem)) left")
                            .font(.headline.monospacedDigit())
                            .foregroundStyle(.green)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(Capsule().fill(Color.green.opacity(0.18)))
                }

                Spacer()

                Button {
                    Task { await store.sync(reason: "vision-manual") }
                } label: {
                    Label(store.syncing ? "Syncing…" : "Sync", systemImage: "arrow.triangle.2.circlepath")
                }
                .disabled(store.syncing)

                Button {
                    openWindow(id: "ambient-hud")
                } label: {
                    Label("Pin Mac HUD", systemImage: "macwindow.badge.plus")
                }

                Button {
                    openWindow(id: "capacity-volume")
                } label: {
                    Label("3D Orb", systemImage: "cube.transparent.fill")
                }
                .buttonStyle(.borderedProminent)
            }
            .padding(18)
            .glassBackgroundEffect()

            // Main Split: 2-Column Provider Cards + Pinned Inspector
            HStack(alignment: .top, spacing: 18) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        LazyVGrid(columns: [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)], spacing: 14) {
                            ForEach(store.trackedReadings) { r in
                                let selected = activeProviderID == r.id
                                Button {
                                    selectedProviderID = r.id
                                } label: {
                                    visionProviderCard(r, selected: selected)
                                }
                                .buttonStyle(.plain)
                                .hoverEffect()
                            }
                        }

                        if !BankedReset.active(allResets, at: store.now).isEmpty {
                            VStack(alignment: .leading, spacing: 8) {
                                Text("Banked Resets")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(.secondary)
                                HStack(spacing: 12) {
                                    ForEach(BankedReset.active(allResets, at: store.now).prefix(4)) { reset in
                                        HStack(spacing: 8) {
                                            RoomReadinessDot(readiness: reset.readiness(at: store.now))
                                            Text("\(reset.provider) \(reset.count == 1 ? "reset" : "×\(reset.count)")")
                                                .font(.subheadline.weight(.semibold))
                                            if let left = reset.countdown(at: store.now) {
                                                Text("Expires \(left)")
                                                    .font(.caption.monospacedDigit())
                                                    .foregroundStyle(.secondary)
                                            }
                                        }
                                        .padding(.horizontal, 14)
                                        .padding(.vertical, 9)
                                        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.thinMaterial))
                                    }
                                }
                            }
                        }
                    }
                    .padding(.bottom, 12)
                }
                .frame(maxWidth: .infinity)

                if let id = activeProviderID,
                   let r = store.readings.first(where: { $0.id == id }) {
                    visionInspector(r)
                        .frame(width: 340)
                }
            }
        }
        .padding(24)
    }

    private func visionProviderCard(_ r: ProviderReading, selected: Bool) -> some View {
        let q = r.quota
        let f = r.freshness(now: store.now)
        let showGeminiGroups = r.id == .gemini && AntigravityWindowDisplay.showsModelGroups(labels: q.windows.map(\.label))
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                RoomVendorMark(id: r.id, size: 22)
                Text(q.name).font(.headline).lineLimit(1)
                Spacer()
                if let m = q.measuredAt {
                    Text(f == .fresh ? QuotaFormat.age(m, now: store.now) : "\(f.label) · \(QuotaFormat.age(m, now: store.now))")
                        .font(.caption2)
                        .foregroundStyle(f == .stale ? Color.orange : Color.secondary)
                }
            }
            if q.hasReading {
                ForEach(Array(q.windows.prefix(2))) { w in
                    let passed = w.resetPassed(at: store.now)
                    let hot = !passed && (w.usedPercent ?? 0) >= 85
                    let title = r.id == .gemini
                        ? AntigravityWindowDisplay.rowTitle(label: w.label, short: w.shortLabel, showGroups: showGeminiGroups)
                        : w.label
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(title).font(.subheadline.weight(.medium)).lineLimit(1)
                            if let reset = QuotaFormat.reset(w, now: store.now) {
                                Text("· \(reset)").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                            Spacer()
                            Text(passed ? "—" : (w.remainingPercent.map { "\(QuotaFormat.percent($0)) left" } ?? "—"))
                                .font(.subheadline.monospacedDigit().weight(.bold))
                                .foregroundStyle(f >= .stale ? Color.orange : (hot ? Color(red: 1.0, green: 0.45, blue: 0.40) : Color.primary))
                                .lineLimit(1)
                                .fixedSize()
                        }
                        RoomQuotaTrack(fraction: passed ? 0 : (w.remainingPercent ?? 0) / 100.0, providerID: r.id, hot: hot, height: 6, dimmed: f >= .stale)
                    }
                }
            } else {
                Text(QuotaFormat.status(q))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(.thinMaterial))
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(selected ? Color.accentColor.opacity(0.9) : Color.white.opacity(0.22), lineWidth: selected ? 2.0 : 0.8)
        )
    }

    private func visionInspector(_ r: ProviderReading) -> some View {
        let q = r.quota
        let f = r.freshness(now: store.now)
        let visibleBalances = q.balances.filter {
            !SyncedUsageSummary.isInternalBalance($0)
            && (store.now < ClaudeDuetMerge.promoCutoff || !ClaudeDuetMerge.isDuetPromoBalance($0))
        }
        return ScrollView {
            VStack(spacing: 14) {
                HStack(spacing: 10) {
                    RoomVendorMark(id: r.id, size: 28)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(q.name).font(.title3.bold())
                        if let plan = q.plan ?? q.product {
                            Text(plan).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    if let origin = store.activeNonRealOrigin {
                        SampleDataBadge(origin: origin)
                    } else {
                        FreshnessBadge(freshness: f, measuredAt: q.measuredAt, now: store.now)
                    }
                }

                if let h = q.headline {
                    QuotaRing(used: h.usedPercent, freshness: f, resetPassed: h.resetPassed(at: store.now), lineWidth: 16)
                        .frame(width: 164, height: 164)
                }

                VStack(alignment: .leading, spacing: 8) {
                    Text("Limits").font(.caption.bold()).foregroundStyle(.secondary)
                    ForEach(q.windows) { w in
                        let passed = w.resetPassed(at: store.now)
                        VStack(alignment: .leading, spacing: 3) {
                            HStack {
                                Text(w.label).font(.subheadline)
                                Spacer()
                                Text(passed ? "—" : QuotaFormat.percent(w.usedPercent))
                                    .font(.subheadline.monospacedDigit().bold())
                            }
                            RoomQuotaTrack(fraction: passed ? 0 : (w.usedPercent ?? 0) / 100.0, providerID: r.id, hot: !passed && (w.usedPercent ?? 0) >= 90, height: 5, dimmed: f >= .stale)
                            if let reset = QuotaFormat.reset(w, now: store.now) {
                                Text(reset).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                if !visibleBalances.isEmpty {
                    Divider()
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Balances").font(.caption.bold()).foregroundStyle(.secondary)
                        ForEach(visibleBalances, id: \.label) { b in
                            HStack {
                                Text(b.label).font(.caption)
                                Spacer()
                                Text(b.value).font(.caption.bold().monospacedDigit())
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                if let renewal = q.subscriptionRenewalAt {
                    LabeledContent("Renewal", value: renewal.formatted(date: .abbreviated, time: .omitted))
                        .font(.caption)
                }
                if let promo = q.promoExpiresAt {
                    LabeledContent("Promo expires", value: promo.formatted(date: .abbreviated, time: .shortened))
                        .font(.caption)
                }
            }
            .padding(20)
            .glassBackgroundEffect()
        }
    }

    // MARK: 2. Spatial Pulse Bento Grid

    private var pulseTab: some View {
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
            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    Text("Spatial Ambient Pulse").font(.title.bold())
                    if let origin = store.activeNonRealOrigin { SampleDataBadge(origin: origin) }
                    Spacer()
                }
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 16), GridItem(.flexible(), spacing: 16), GridItem(.flexible(), spacing: 16)], spacing: 16) {
                    AvailableNowSurface(report: available, family: .systemMedium, now: store.now)
                        .padding(18).frame(maxWidth: .infinity, minHeight: 176, alignment: .topLeading).glassBackgroundEffect()
                    NextResetSurface(events: events, family: .systemMedium, now: store.now)
                        .padding(18).frame(maxWidth: .infinity, minHeight: 176, alignment: .topLeading).glassBackgroundEffect()
                    AIFleetSurface(fleet: fleet, family: .systemMedium, now: store.now)
                        .padding(18).frame(maxWidth: .infinity, minHeight: 176, alignment: .topLeading).glassBackgroundEffect()
                    QuotaGuardianSurface(alerts: alerts, family: .systemMedium)
                        .padding(18).frame(maxWidth: .infinity, minHeight: 176, alignment: .topLeading).glassBackgroundEffect()
                    UsageForecastSurface(items: forecasts, family: .systemMedium, now: store.now)
                        .padding(18).frame(maxWidth: .infinity, minHeight: 176, alignment: .topLeading).glassBackgroundEffect()
                    SubscriptionPulseSurface(report: subs, family: .systemMedium, now: store.now)
                        .padding(18).frame(maxWidth: .infinity, minHeight: 176, alignment: .topLeading).glassBackgroundEffect()
                    UsageHistorySurface(report: history, family: .systemMedium)
                        .padding(18).frame(maxWidth: .infinity, minHeight: 176, alignment: .topLeading).glassBackgroundEffect()
                    if !models.isEmpty {
                        ModelAvailabilitySurface(items: models, family: .systemMedium, now: store.now, origin: store.activeNonRealOrigin)
                            .padding(18).frame(maxWidth: .infinity, minHeight: 176, alignment: .topLeading).glassBackgroundEffect()
                    }
                }
            }
            .padding(24)
        }
    }

    // MARK: 3. Usage & API Value

    private var usageTab: some View {
        let macSilent = store.macIsSilent && store.snapshot.hasRealData
        let history = AmbientIntelligence.usageHistory(readings: store.intelligenceReadings, now: store.now, macSilent: macSilent)
        let total = usageRange == .week ? history.totalWeekUSD : history.totalTodayUSD

        return ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(UsageCost.formatWholeUSD(total))
                                .font(.system(size: 40, weight: .bold, design: .rounded).monospacedDigit())
                            Text("estimated").font(.headline).foregroundStyle(.secondary)
                        }
                        Text(usageRange == .week ? "Last 7 days · all tracked providers" : "Today · all tracked providers")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Picker("Range", selection: $usageRange) {
                        Text("Today").tag(UsageRange.today)
                        Text("7 days").tag(UsageRange.week)
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 240)
                }
                .padding(20)
                .glassBackgroundEffect()

                LazyVGrid(columns: [GridItem(.flexible(), spacing: 16), GridItem(.flexible(), spacing: 16)], spacing: 16) {
                    ForEach(history.items) { item in
                        HStack(spacing: 12) {
                            RoomVendorMark(id: item.id, size: 28)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.providerName).font(.headline)
                                if let tok = usageRange == .week ? item.weekTokens : item.todayTokens {
                                    Text("\(UsageCost.compactTokenCount(tok)) tokens").font(.caption).foregroundStyle(.secondary)
                                } else {
                                    Text(item.confidence.label).font(.caption).foregroundStyle(item.confidence.tint)
                                }
                            }
                            Spacer()
                            let usd = usageRange == .week ? item.weekUSD : item.todayUSD
                            Text(usd.map(UsageCost.formatWholeUSD) ?? "—")
                                .font(.title2.bold().monospacedDigit())
                        }
                        .padding(18)
                        .glassBackgroundEffect()
                    }
                }
            }
            .padding(24)
        }
    }

    // MARK: 4. Providers, Banked Resets, Pro & Acknowledgements

    private var providersTab: some View {
        NavigationStack {
            HStack(alignment: .top, spacing: 18) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Tracked Providers").font(.title3.bold())
                        ForEach(store.readings) { r in
                            let on = store.tracked.contains(r.id)
                            Toggle(isOn: Binding(
                                get: { on },
                                set: { _ in if store.toggleTracked(r.id) == .limitReached { limitAlert = true } }
                            )) {
                                HStack(spacing: 10) {
                                    RoomVendorMark(id: r.id, size: 22)
                                    Text(r.quota.name).font(.headline)
                                }
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.thinMaterial))
                        }
                    }
                    .padding(20)
                    .glassBackgroundEffect()
                }
                .frame(maxWidth: .infinity)

                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Quick Add Banked Reset").font(.headline)
                            TextField("tomorrow at 5pm, 2 resets", text: $quickResetText)
                                .textFieldStyle(.roundedBorder)
                            Button("Add Reset") {
                                if let p = try? ResetPhrase.parse(quickResetText).get() {
                                    var updated = manualResets
                                    updated.append(BankedReset(provider: quickResetProvider, count: p.count, date: p.date, includesTime: true, timeZone: .current))
                                    if let data = try? JSONEncoder().encode(updated) {
                                        resetsData = data
                                        BankedResetUpkeep.run(store.snapshot.readings)
                                    }
                                    quickResetText = ""
                                }
                            }
                            .disabled((try? ResetPhrase.parse(quickResetText).get()) == nil)
                        }
                        .padding(18)
                        .glassBackgroundEffect()

                        VStack(alignment: .leading, spacing: 10) {
                            Text("Roomies Pro").font(.headline)
                            if LocalEntitlements.isInternalTestBuild {
                                Text("Developer testing build — all providers unlocked.").font(.caption).foregroundStyle(.secondary)
                            } else if pro.isPro {
                                Text(pro.activeProductName ?? "Active").font(.subheadline).foregroundStyle(.green)
                            } else {
                                Button("Get More Roomies") { showPaywall = true }.buttonStyle(.borderedProminent)
                            }
                            Button("Restore Purchases") { Task { _ = await pro.restore() } }
                            Divider()
                            NavigationLink("Acknowledgements") { AcknowledgementsView() }
                            if let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String {
                                Text("Roomies V\(build) · \(store.diagnosticReceipt.headline)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(18)
                        .glassBackgroundEffect()
                    }
                }
                .frame(width: 360)
            }
            .padding(24)
        }
    }
}

// MARK: - Pin-Beside-Mac Compact Glass HUD

struct VisionCompactHUDView: View {
    @EnvironmentObject private var store: CompanionStore

    var body: some View {
        let macSilent = store.macIsSilent && store.snapshot.hasRealData
        let available = AmbientIntelligence.availableNow(readings: store.intelligenceReadings, now: store.now, macSilent: macSilent)
        let events = AmbientIntelligence.lifecycleEvents(readings: store.intelligenceReadings, banked: store.fixtureBankedResetsIfEnabled(), now: store.now, macSilent: macSilent)

        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("Roomies HUD", systemImage: "macwindow")
                    .font(.headline)
                Spacer()
                if let origin = store.activeNonRealOrigin {
                    SampleDataBadge(origin: origin)
                }
                Button {
                    Task { await store.sync(reason: "vision-hud") }
                } label: {
                    Image(systemName: "arrow.triangle.2.circlepath")
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Sync now")
            }

            if let rec = available.recommended, let rem = rec.bindingRemainingPercent {
                HStack(spacing: 10) {
                    RoomVendorMark(id: rec.id, size: 28)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("AVAILABLE NOW").font(.system(size: 10, weight: .bold)).foregroundStyle(.secondary)
                        Text("\(rec.reading.quota.name) · \(QuotaFormat.percent(rem)) left")
                            .font(.title3.bold().monospacedDigit())
                            .foregroundStyle(.green)
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.green.opacity(0.14)))
            }

            ForEach(store.trackedReadings.prefix(6)) { r in
                let h = r.quota.headline ?? r.quota.windows.first
                let f = r.freshness(now: store.now)
                let passed = h?.resetPassed(at: store.now) ?? false
                let hot = !passed && (h?.usedPercent ?? 0) >= 85
                HStack(spacing: 10) {
                    RoomVendorMark(id: r.id, size: 20)
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(r.quota.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                            if f >= .stale {
                                Text(f.label)
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(.orange)
                            } else if let h, let reset = QuotaFormat.reset(h, now: store.now) {
                                Text(reset)
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 4)
                            Text(passed ? "—" : (h?.remainingPercent.map { "\(QuotaFormat.percent($0)) left" } ?? "—"))
                                .font(.caption.monospacedDigit().bold())
                                .foregroundStyle(f >= .stale ? Color.orange : (hot ? Color(red: 1.0, green: 0.45, blue: 0.40) : Color.primary))
                                .lineLimit(1)
                                .fixedSize()
                        }
                        RoomQuotaTrack(fraction: passed ? 0 : (h?.remainingPercent ?? 0) / 100.0, providerID: r.id, hot: hot, height: 5, dimmed: f >= .stale)
                    }
                }
            }

            Spacer(minLength: 0)

            if let next = events.first {
                HStack {
                    WidgetEventKindPill(kind: next.kind)
                    Text("\(next.title) in \(next.countdown(at: store.now))")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .glassBackgroundEffect()
    }
}

// MARK: - 3D Volumetric Quota Orb (RealityKit)

struct VisionQuotaVolumeView: View {
    @EnvironmentObject private var store: CompanionStore

    var body: some View {
        let top = Array(store.trackedReadings.prefix(4))

        ZStack {
            RealityView { content, attachments in
                // Central frosted core sphere
                let coreMesh = MeshResource.generateSphere(radius: 0.042)
                var coreMat = PhysicallyBasedMaterial()
                coreMat.baseColor = .init(tint: .white.withAlphaComponent(0.35))
                coreMat.roughness = 0.25
                coreMat.metallic = 0.6
                let core = ModelEntity(mesh: coreMesh, materials: [coreMat])
                core.position = [0, 0.01, 0]
                content.add(core)

                // Concentric 3D beaded quota rings showing REMAINING capacity for up to 4 tracked providers
                let radii: [Float] = [0.088, 0.118, 0.148, 0.178]
                let tilts: [Float] = [0.18, -0.22, 0.30, -0.14]
                let palette: [PlatformColor] = [
                    PlatformColor(red: 0.85, green: 0.47, blue: 0.34, alpha: 1.0),
                    PlatformColor(red: 0.27, green: 0.66, blue: 0.51, alpha: 1.0),
                    PlatformColor(red: 0.24, green: 0.55, blue: 1.00, alpha: 1.0),
                    PlatformColor(red: 0.49, green: 0.23, blue: 0.93, alpha: 1.0),
                ]

                let dotMesh = MeshResource.generateSphere(radius: 0.0042)
                let trackMat = UnlitMaterial(color: .white.withAlphaComponent(0.16))

                for (idx, reading) in top.enumerated() {
                    let radius = radii[idx % radii.count]
                    let h = reading.quota.headline ?? reading.quota.windows.first
                    let stale = reading.freshness(now: store.now) >= .stale
                    let passed = h?.resetPassed(at: store.now) ?? false
                    let fraction = (!reading.quota.hasReading || passed) ? 0.0 : min(1.0, max(0.0, (h?.remainingPercent ?? 0) / 100.0))
                    let activeSteps = Int(fraction * 48.0)

                    let ringEntity = Entity()
                    ringEntity.orientation = simd_quatf(angle: tilts[idx % tilts.count], axis: [1, 0, 0.3])
                    let litColor = palette[idx % palette.count].withAlphaComponent(stale ? 0.42 : 0.95)
                    let litMat = UnlitMaterial(color: litColor)

                    for step in 0..<48 {
                        let angle = Float(step) / 48.0 * Float.pi * 2.0
                        let bead = ModelEntity(mesh: dotMesh, materials: [step < activeSteps ? litMat : trackMat])
                        bead.position = [cos(angle) * radius, 0, sin(angle) * radius]
                        ringEntity.addChild(bead)
                    }
                    content.add(ringEntity)

                    // Place attachment callouts cleanly above/below the ring plane and well inside volume bounds
                    let tagPositions: [SIMD3<Float>] = [
                        [0.135, 0.125, 0.06],
                        [-0.135, 0.125, 0.06],
                        [-0.135, -0.125, 0.06],
                        [0.135, -0.125, 0.06],
                    ]
                    if let tag = attachments.entity(for: idx) {
                        tag.position = tagPositions[idx % tagPositions.count]
                        content.add(tag)
                    }
                }
            } attachments: {
                ForEach(Array(top.enumerated()), id: \.offset) { idx, r in
                    Attachment(id: idx) {
                        let h = r.quota.headline ?? r.quota.windows.first
                        let f = r.freshness(now: store.now)
                        let passed = h?.resetPassed(at: store.now) ?? false
                        HStack(spacing: 6) {
                            RoomVendorMark(id: r.id, size: 16)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(r.quota.name).font(.caption.bold()).lineLimit(1)
                                Text(passed ? "—" : (h?.remainingPercent.map { "\(QuotaFormat.percent($0)) left" } ?? "Unavailable"))
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(f >= .stale ? Color.orange : Color.secondary)
                                    .lineLimit(1)
                                if let h, let reset = QuotaFormat.reset(h, now: store.now) {
                                    Text(reset)
                                        .font(.system(size: 9).monospacedDigit())
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .fixedSize()
                        .glassBackgroundEffect()
                    }
                }
            }
        }
        .overlay(alignment: .top) {
            HStack(spacing: 10) {
                if let origin = store.activeNonRealOrigin {
                    SampleDataBadge(origin: origin)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text("3D Quota Orb")
                        .font(.caption.bold())
                        .lineLimit(1)
                    Text("Beads = % remaining")
                        .font(.system(size: 9.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .fixedSize()
            .glassBackgroundEffect()
            .padding(.top, 10)
        }
    }
}

#if DEBUG || ROOMIES_INTERNAL_TEST
/// Spatial Model Intelligence tab for visionOS Command Deck (personal/internal builds only).
struct VisionModelsTabView: View {
    @StateObject private var modelStore = ModelIntelligenceStore.shared
    @EnvironmentObject private var store: CompanionStore
    @State private var chartMode: ModelChartMode = .valueFrontier
    @State private var showKey = false
    @State private var keyDraft = ""

    private var rosterModels: [AAModel] {
        (modelStore.catalog?.models ?? []).filter { modelStore.preferences.roster.contains($0.id) }
    }
    private var primaryQuality: BenchmarkDescriptor {
        modelStore.preferences.visiblePrioritizedBenchmarks.first(where: { $0.category == .quality }) ?? .canonical(.intelligence)
    }
    private struct SpatialChartPoint: Identifiable {
        var id: String { model.id }
        let model: AAModel
        let x: Double
        let y: Double
    }

    private var chartPoints: [SpatialChartPoint] {
        var out: [SpatialChartPoint] = []
        for m in rosterModels {
            let xVal: Double? = chartMode == .valueFrontier
                ? WorkloadCostEstimator.estimate(for: m, workload: modelStore.preferences.activeWorkload)?.monthlyUSD
                : m.value(.speed)
            guard let xv = xVal, let yv = m.value(for: primaryQuality.id) else { continue }
            out.append(SpatialChartPoint(model: m, x: xv, y: yv))
        }
        return out
    }

    private var baseline: AAModel? {
        modelStore.preferences.effectiveBaselineID(in: modelStore.catalog).flatMap { modelStore.catalog?.model(id: $0) }
    }

    var body: some View {
        let macSilent = store.macIsSilent && store.snapshot.hasRealData
        let bridge = RoomiesModelBridge(readings: store.intelligenceReadings, now: store.now, macSilent: macSilent)
        let ready = modelStore.catalog.flatMap { bridge.bestAvailableNow(in: $0, preferences: modelStore.preferences) }

        VStack(spacing: 16) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 8) {
                        Text("Model Intelligence").font(.title.bold())
                        if modelStore.isDemoCatalog {
                            Text("Test data")
                                .font(.caption.bold())
                                .foregroundStyle(.orange)
                                .padding(.horizontal, 8).padding(.vertical, 3)
                                .background(Capsule().fill(Color.orange.opacity(0.18)))
                        }
                    }
                    if let cat = modelStore.catalog {
                        Text("AA v\(cat.indexVersion.formatted()) · \(cat.fetchedAt.formatted(.relative(presentation: .named)))")
                            .font(.subheadline).foregroundStyle(.secondary)
                    } else {
                        Text("Personal workspace").font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if let ready {
                    HStack(spacing: 6) {
                        if let pid = ready.context.providerID { RoomVendorMark(id: pid, size: 18) }
                        Text("Ready: \(ready.model.name)").font(.subheadline.weight(.semibold))
                    }
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .background(Capsule().fill(Color.green.opacity(0.18)))
                }
                Button("API Key", systemImage: "key") { showKey = true }
                Button("Refresh", systemImage: "arrow.clockwise") { Task { await modelStore.refresh() } }
                    .disabled(modelStore.refreshing || (!modelStore.configured && !modelStore.isDemoCatalog))
            }
            .padding(18)
            .glassBackgroundEffect()

            if modelStore.catalog == nil {
                VStack(spacing: 14) {
                    Image(systemName: "chart.xyaxis.line").font(.system(size: 48)).foregroundStyle(.secondary)
                    Text("Connect your free Artificial Analysis key to compare roster models in space.")
                        .multilineTextAlignment(.center).foregroundStyle(.secondary)
                    HStack(spacing: 12) {
                        Button("Add API Key") { showKey = true }.buttonStyle(.borderedProminent)
                        #if DEBUG
                        Button("Preview Demo Catalog") { modelStore.activateDemoCatalog() }.buttonStyle(.bordered)
                        #endif
                    }
                }
                .padding(32)
                .glassBackgroundEffect()
            } else {
                HStack(alignment: .top, spacing: 18) {
                    // Spatial Chart Card
                    VStack(alignment: .leading, spacing: 12) {
                        Picker("Chart", selection: $chartMode) {
                            ForEach([ModelChartMode.valueFrontier, .speedVsIntelligence], id: \.self) { m in
                                Text(m.title).tag(m)
                            }
                        }
                        .pickerStyle(.segmented)
                        Chart(chartPoints) { item in
                            PointMark(
                                x: .value(chartMode == .valueFrontier ? "Monthly API $" : "tok/s", item.x),
                                y: .value(primaryQuality.shortTitle, item.y)
                            )
                            .symbol(baseline?.id == item.model.id ? .diamond : .circle)
                            .symbolSize(140)
                            .annotation(position: .top) {
                                Text(item.model.reasoningVariant.variantLabel.map { "\(item.model.reasoningVariant.familyTitle) (\($0))" } ?? item.model.name)
                                    .font(.caption2).lineLimit(1)
                            }
                        }
                        .frame(minHeight: 280)
                    }
                    .padding(20)
                    .frame(maxWidth: .infinity)
                    .glassBackgroundEffect()

                    // Spatial Roster Column
                    ScrollView {
                        VStack(spacing: 10) {
                            ForEach(rosterModels) { m in
                                let rCtx = bridge.context(for: m, preferences: modelStore.preferences)
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack {
                                        Text(m.name).font(.headline).lineLimit(1)
                                        Spacer()
                                        Text(m.value(for: primaryQuality.id).map { $0.formatted(.number.precision(.fractionLength(0...1))) } ?? "—")
                                            .font(.title3.monospacedDigit().bold())
                                    }
                                    HStack(spacing: 8) {
                                        Text(m.model_creator.name)
                                        if let rem = rCtx.bindingRemainingPercent {
                                            Text("· \(QuotaFormat.percent(rem)) left").foregroundStyle(.green)
                                        }
                                        Spacer()
                                        if let est = WorkloadCostEstimator.estimate(for: m, workload: modelStore.preferences.activeWorkload) {
                                            Text(String(format: "$%.1f/mo", est.monthlyUSD))
                                        }
                                    }
                                    .font(.caption).foregroundStyle(.secondary)
                                }
                                .padding(14)
                                .glassBackgroundEffect()
                            }
                        }
                    }
                    .frame(width: 360)
                }
            }
        }
        .padding(20)
        .sheet(isPresented: $showKey) {
            NavigationStack {
                Form {
                    SecureField("Artificial Analysis free API key", text: $keyDraft)
                    Button("Save Key") {
                        modelStore.assignKey(keyDraft); keyDraft = ""; showKey = false
                    }.disabled(keyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                .navigationTitle("API Key")
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Done") { showKey = false } } }
            }
        }
    }
}
#endif

#if canImport(UIKit)
private typealias PlatformColor = UIColor
#else
private typealias PlatformColor = NSColor
#endif
