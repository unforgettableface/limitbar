#if os(iOS)
import LimitBarKit
import SwiftUI

// MARK: - iPhone Duo Folded Cover Workspace (466 × 678 pt)

struct DuoCoverWorkspaceView: View {
    @EnvironmentObject private var store: CompanionStore
    @StateObject private var tracking = RoomTracking.shared
    @StateObject private var appearance = PhoneAppearanceStore.shared

    var onEnterTent: () -> Void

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
    @State private var showSettings = false
    @State private var showBanked = false
    @State private var showPaywall = false
    @State private var limitAlert = false
    @State private var quickAddProvider: String?
    @State private var notifyFor: ProviderReading?
    @State private var colorFor: ProviderReading?
    @AppStorage("dashboard.sort") private var sort = ProviderSort.standard
    @AppStorage("dashboard.bankedResets.v1") private var resetsData = Data()

    private var resets: [BankedReset] { (try? JSONDecoder().decode([BankedReset].self, from: resetsData)) ?? [] }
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

    var body: some View {
        let macSilent = store.macIsSilent && store.snapshot.hasRealData
        let available = AmbientIntelligence.availableNow(readings: store.intelligenceReadings, now: store.now, macSilent: macSilent)
        let nextEvent = AmbientIntelligence.lifecycleEvents(readings: store.intelligenceReadings, banked: allResets, now: store.now, macSilent: macSilent).first

        NavigationStack {
            ZStack {
                PhoneBackdropView()
                VStack(spacing: 6) {
                    // Slim Cover Glance Bar optimized for 466×678 pt outer screen
                    HStack(spacing: 8) {
                        if let rec = available.recommended, let rem = rec.bindingRemainingPercent {
                            RoomVendorMark(id: rec.id, size: 15)
                            Text("\(rec.reading.quota.name) \(QuotaFormat.percent(rem)) left")
                                .font(.caption.weight(.bold).monospacedDigit())
                                .foregroundStyle(rec.capacityState == .verifiedLow ? Color.orange : Color.green)
                        } else {
                            Text(available.staleUnverified.isEmpty ? "No verified AI" : "Stale data")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(available.staleUnverified.isEmpty ? Color.secondary : Color.orange)
                        }
                        if let origin = store.activeNonRealOrigin {
                            SampleDataBadge(origin: origin)
                        }
                        Spacer(minLength: 4)
                        if let next = nextEvent {
                            Text("Next \(next.countdown(at: store.now))")
                                .font(.caption2.monospacedDigit().weight(.medium))
                                .foregroundStyle(next.kind == .promoCreditExpiry ? Color.orange : Color.secondary)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .phoneGlassCard(cornerRadius: 12)
                    .padding(.horizontal, 12)
                    .padding(.top, 4)

                    PhoneSegmented(
                        items: DashboardView.Page.segments,
                        selection: $page,
                        height: 30,
                        font: 11.5
                    )
                    .padding(.horizontal, 12)

                    Group {
                        switch page {
                        case .limits:
                            coverLimitsList
                        case .pulse:
                            AmbientPulseView(bankedResets: allResets)
                        case .usage:
                            UsageTabView()
                        case .providers:
                            coverProvidersList
                        case .models:
                            ModelIntelligenceView()
                                .padding(.bottom, 36)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            .overlay(alignment: .bottomTrailing) {
                HStack(spacing: 8) {
                    if page == .limits {
                        Menu {
                            Picker("Sort", selection: $sort) {
                                ForEach(ProviderSort.allCases, id: \.self) { Text($0.title).tag($0) }
                            }
                        } label: {
                            Image(systemName: "arrow.up.arrow.down").frame(width: 34, height: 34)
                        }
                        .accessibilityLabel("Sort")
                    }
                    Button { onEnterTent() } label: {
                        Image(systemName: "laptopcomputer").frame(width: 34, height: 34)
                    }
                    .accessibilityLabel("Desk Stand mode")
                    Button { showSettings = true } label: {
                        Image(systemName: "gearshape").frame(width: 34, height: 34)
                    }
                    .accessibilityLabel("Settings")
                }
                .font(.footnote.weight(.medium))
                .foregroundStyle(.primary)
                .padding(.horizontal, 6)
                .background(Capsule().fill(.ultraThinMaterial))
                .overlay(Capsule().strokeBorder(Color.white.opacity(0.32), lineWidth: 0.7))
                .padding(.trailing, 12)
                .padding(.bottom, 8)
            }
            .sheet(isPresented: $showSettings) { SettingsView().environmentObject(store) }
            .sheet(isPresented: $showBanked) { BankedResetsView(resets: resetBinding, reported: store.reportedResets, now: store.now) }
            .sheet(isPresented: $showPaywall) { PaywallView() }
            .sheet(item: Binding(get: { quickAddProvider.map(DuoQuickAddTarget.init(name:)) }, set: { quickAddProvider = $0?.name })) { target in
                let names = store.readings.map(\.quota.name)
                QuickAddResetSheet(initialProvider: target.name, providerOptions: names.isEmpty ? ["Claude", "Codex"] : names) { added in
                    resetBinding.wrappedValue = BankedReset.merging([added], into: resets)
                }
            }
            .sheet(item: $notifyFor) { r in NotifySheet(reading: r).presentationDetents([.large]) }
            .sheet(item: $colorFor) { r in RingColorSheet(reading: r).presentationDetents([.medium, .large]) }
            .alert("Free limit reached", isPresented: $limitAlert) {
                Button("Get More Roomies") { showPaywall = true }
                Button("OK", role: .cancel) {}
            } message: { Text("Untrack a provider first, or tap Get More Roomies to track them all.") }
        }
    }

    private var coverLimitsList: some View {
        let rows = ResetDashboardRow.ordered(store.trackedReadings, banked: allResets, sort: sort, now: store.now)
        return List {
            ForEach(rows) { row in
                switch row {
                case .banked(let reset):
                    HStack(spacing: 6) {
                        RoomReadinessDot(readiness: reset.readiness(at: store.now))
                        Text("\(reset.provider) \(reset.count == 1 ? "reset" : "×\(reset.count)")")
                            .font(.caption.weight(.semibold))
                        PhoneRemindMeClockButton(reset: reset)
                        Spacer()
                        if let left = BankedResetRow.timeLeft(reset, at: store.now) {
                            Text(left).font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .phoneGlassCard(cornerRadius: 13)
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets(top: 3, leading: 12, bottom: 3, trailing: 12))
                case .provider(let r):
                    ZStack {
                        NavigationLink(value: r.id) { EmptyView() }.opacity(0)
                        DuoCompactProviderCard(
                            reading: r,
                            now: store.now,
                            live: tracking.isLive(r.id),
                            addReset: appearance.givesResets(r.id) ? { quickAddProvider = r.quota.name } : nil
                        )
                    }
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        Button { tracking.toggleLive(r.id) } label: {
                            Label(tracking.isLive(r.id) ? "Stop live" : "Live", systemImage: "smallcircle.filled.circle")
                        }.tint(tracking.isLive(r.id) ? .gray : .green)
                        Button { notifyFor = r } label: { Label("Notify", systemImage: "bell") }.tint(.orange)
                    }
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets(top: 3, leading: 12, bottom: 3, trailing: 12))
                }
            }
            Color.clear.frame(height: 82)
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .navigationDestination(for: ProviderID.self) { id in ProviderDetailView(id: id) }
    }

    private var coverProvidersList: some View {
        ScrollView {
            VStack(spacing: 10) {
                ForEach(store.readings) { r in
                    let on = store.tracked.contains(r.id)
                    HStack(spacing: 10) {
                        RoomVendorMark(id: r.id, size: 18)
                        Text(r.quota.name).font(.subheadline.weight(.semibold))
                        Spacer()
                        PhoneLiquidGlassSwitch(
                            isOn: Binding(get: { on }, set: { _ in if store.toggleTracked(r.id) == .limitReached { limitAlert = true } }),
                            label: r.quota.name
                        )
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .phoneGlassCard(cornerRadius: 14)
                }
                if !store.availableCatalogProviders.isEmpty {
                    ForEach(store.availableCatalogProviders) { entry in
                        let pending = store.pendingProviderActions[entry.id]
                        HStack(spacing: 10) {
                            RoomVendorMark(id: entry.id, size: 18)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(entry.name).font(.subheadline.weight(.semibold))
                                Text(pending == .enable ? "Queued for Mac…" : entry.product)
                                    .font(.caption2).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button(pending == .enable ? "Queued" : "Enable") {
                                Task { await store.requestProviderAction(entry.id, action: .enable) }
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.mini)
                            .disabled(pending == .enable)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .phoneGlassCard(cornerRadius: 14)
                    }
                }
                Button("Banked resets", systemImage: "clock.arrow.circlepath") { showBanked = true }
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .phoneGlassCard(cornerRadius: 14)
                Color.clear.frame(height: 52)
            }
            .padding(.horizontal, 12)
            .padding(.top, 4)
        }
    }
}

private struct DuoCompactProviderCard: View {
    var reading: ProviderReading
    var now: Date
    var live: Bool
    var addReset: (() -> Void)?

    var body: some View {
        let q = reading.quota
        let f = reading.freshness(now: now)
        let windows = Array(q.windows.prefix(2))
        let showGeminiGroups = reading.id == .gemini && AntigravityWindowDisplay.showsModelGroups(labels: windows.map(\.label))

        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 7) {
                RoomVendorMark(id: reading.id, size: 17)
                Text(q.name).font(.subheadline.weight(.bold)).lineLimit(1)
                if let addReset { PhoneGlassPlusButton(providerName: q.name, action: addReset) }
                Spacer(minLength: 4)
                if live {
                    Image(systemName: "smallcircle.filled.circle").font(.caption2)
                        .foregroundStyle(RoomTracking.shared.color(reading.id).color)
                }
                if let m = q.measuredAt {
                    Text(f == .fresh ? QuotaFormat.age(m, now: now) : "\(f.label) · \(QuotaFormat.age(m, now: now))")
                        .font(.caption2)
                        .foregroundStyle(f == .stale ? Color.orange : Color.secondary)
                        .lineLimit(1)
                }
            }
            if q.hasReading {
                ForEach(windows) { w in
                    let passed = w.resetPassed(at: now)
                    let hot = !passed && (w.usedPercent ?? 0) >= 90
                    let title = reading.id == .gemini
                        ? AntigravityWindowDisplay.rowTitle(label: w.label, short: w.shortLabel, showGroups: showGeminiGroups)
                        : w.label
                    VStack(alignment: .leading, spacing: 2.5) {
                        HStack(spacing: 4) {
                            Text(title).font(.caption.weight(.medium)).lineLimit(1)
                            if let r = QuotaFormat.reset(w, now: now) {
                                Text("· \(r)").font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                            }
                            Spacer(minLength: 4)
                            Text(passed ? "—" : QuotaFormat.percent(w.usedPercent))
                                .font(.caption.monospacedDigit().weight(.bold))
                                .foregroundStyle(hot ? Color.roomHot : Color.primary)
                        }
                        RoomQuotaTrack(fraction: passed ? 0 : (w.usedPercent ?? 0) / 100.0, providerID: reading.id, hot: hot, height: 4.5, dimmed: f >= .stale)
                    }
                }
            } else {
                Text(QuotaFormat.status(q)).font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .phoneGlassCard(cornerRadius: 16)
    }
}

// MARK: - iPhone Duo Unfolded Book Spread (951 × 669 pt, Crease-Safe Two-Leaf Architecture)

struct DuoBookWorkspaceView: View {
    enum RightLeafMode: String, CaseIterable, Hashable { case inspector, pulse }

    @EnvironmentObject private var store: CompanionStore
    @StateObject private var tracking = RoomTracking.shared
    @StateObject private var appearance = PhoneAppearanceStore.shared

    var containerSize: CGSize
    var divisionRect: CGRect?
    var onEnterTent: () -> Void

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
    @State private var selectedModelID: String? = nil
    @State private var rightMode: RightLeafMode = .inspector
    @State private var showSettings = false
    @State private var showBanked = false
    @State private var showPaywall = false
    @State private var limitAlert = false
    @State private var quickAddProvider: String?
    @State private var notifyFor: ProviderReading?
    @State private var colorFor: ProviderReading?
    @AppStorage("dashboard.sort") private var sort = ProviderSort.standard
    @AppStorage("dashboard.bankedResets.v1") private var resetsData = Data()

    private var resets: [BankedReset] { (try? JSONDecoder().decode([BankedReset].self, from: resetsData)) ?? [] }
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
        let layout = DuoBookLayout.splitRects(container: containerSize, divisionRect: divisionRect, defaultSpineWidth: 20)

        ZStack(alignment: .topLeading) {
            PhoneBackdropView()

            // Left Leaf
            leftLeaf
                .frame(width: layout.leftLeaf.width, height: layout.leftLeaf.height)
                .position(x: layout.leftLeaf.midX, y: layout.leftLeaf.midY)

            // Center Crease / Hinge Spine Divider
            Rectangle()
                .fill(
                    LinearGradient(
                        colors: [Color.clear, Color.black.opacity(layout.hasPhysicalCrease ? 0.25 : 0.14), Color.clear],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                )
                .frame(width: layout.spineFrame.width, height: layout.spineFrame.height)
                .position(x: layout.spineFrame.midX, y: layout.spineFrame.midY)
                .overlay(alignment: .center) {
                    Capsule()
                        .fill(Color.white.opacity(0.22))
                        .frame(width: 2, height: 84)
                        .position(x: layout.spineFrame.midX, y: layout.spineFrame.midY)
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)

            // Right Companion Leaf
            rightLeaf
                .frame(width: layout.rightLeaf.width, height: layout.rightLeaf.height)
                .position(x: layout.rightLeaf.midX, y: layout.rightLeaf.midY)
        }
        .sheet(isPresented: $showSettings) { SettingsView().environmentObject(store) }
        .sheet(isPresented: $showBanked) { BankedResetsView(resets: resetBinding, reported: store.reportedResets, now: store.now) }
        .sheet(isPresented: $showPaywall) { PaywallView() }
        .sheet(item: Binding(get: { quickAddProvider.map(DuoQuickAddTarget.init(name:)) }, set: { quickAddProvider = $0?.name })) { target in
            let names = store.readings.map(\.quota.name)
            QuickAddResetSheet(initialProvider: target.name, providerOptions: names.isEmpty ? ["Claude", "Codex"] : names) { added in
                resetBinding.wrappedValue = BankedReset.merging([added], into: resets)
            }
        }
        .sheet(item: $notifyFor) { r in NotifySheet(reading: r).presentationDetents([.large]) }
        .sheet(item: $colorFor) { r in RingColorSheet(reading: r).presentationDetents([.medium, .large]) }
        .alert("Free limit reached", isPresented: $limitAlert) {
            Button("Get More Roomies") { showPaywall = true }
            Button("OK", role: .cancel) {}
        } message: { Text("Untrack a provider first, or tap Get More Roomies to track them all.") }
        .onAppear {
            if selectedProviderID == nil { selectedProviderID = store.trackedReadings.first?.id }
        }
    }

    private var leftLeaf: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                PhoneSegmented(
                    items: DashboardView.Page.segments,
                    selection: $page,
                    height: 32,
                    font: 11.5
                )
            }
            .padding(.horizontal, 14)
            .padding(.top, 12)

            if let origin = store.activeNonRealOrigin {
                HStack(spacing: 6) {
                    SampleDataBadge(origin: origin)
                    Text("Fixture data — not live verification.")
                        .font(.caption2).foregroundStyle(.secondary)
                    Spacer()
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .phoneGlassCard(cornerRadius: 12)
                .padding(.horizontal, 14)
            }

            Group {
                switch page {
                case .limits:
                    bookLimitsLeft
                case .pulse:
                    bookPulseCoreLeft
                case .usage:
                    UsageTabView()
                case .providers:
                    bookProvidersLeft
                case .models:
                    ModelIntelligenceView(layoutMode: .compact, externalSelectedModelID: $selectedModelID)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            HStack(spacing: 10) {
                Menu {
                    Picker("Sort", selection: $sort) {
                        ForEach(ProviderSort.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                } label: {
                    Label(sort.title, systemImage: "arrow.up.arrow.down")
                        .font(.caption.weight(.medium))
                }
                .buttonStyle(.bordered)

                Button { onEnterTent() } label: {
                    Label("Desk Stand", systemImage: "laptopcomputer")
                        .font(.caption.weight(.medium))
                }
                .buttonStyle(.bordered)

                Spacer()

                Button { showSettings = true } label: {
                    Image(systemName: "gearshape")
                }
                .buttonStyle(.bordered)
                .accessibilityLabel("Settings")
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 12)
        }
    }

    private var rightLeaf: some View {
        VStack(spacing: 10) {
            switch page {
            case .limits:
                HStack {
                    PhoneSegmented(
                        items: [
                            (RightLeafMode.inspector, "Inspector", "sidebar.right"),
                            (RightLeafMode.pulse, "Live Pulse", "sparkles"),
                        ],
                        selection: $rightMode,
                        height: 30,
                        font: 11.5
                    )
                }
                .padding(.horizontal, 14)
                .padding(.top, 12)

                if rightMode == .inspector, let id = activeProviderID {
                    RoomiesProviderInspector(
                        providerID: id,
                        onNotify: { notifyFor = $0 },
                        onColor: { colorFor = $0 },
                        onAddReset: { quickAddProvider = $0 }
                    )
                    .padding(.horizontal, 14)
                } else {
                    bookRightLivePulse
                }
            case .pulse:
                bookPulseIntelligenceRight
            case .usage:
                bookUsageRight
            case .models:
                #if DEBUG || ROOMIES_INTERNAL_TEST
                DuoBookModelsRightLeaf(selectedModelID: $selectedModelID)
                #else
                EmptyView()
                #endif
            case .providers:
                bookProvidersRight
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var bookLimitsLeft: some View {
        let rows = ResetDashboardRow.ordered(store.trackedReadings, banked: allResets, sort: sort, now: store.now)
        return ScrollView {
            LazyVStack(spacing: 10) {
                ForEach(rows) { row in
                    switch row {
                    case .banked(let reset):
                        HStack(spacing: 8) {
                            RoomReadinessDot(readiness: reset.readiness(at: store.now))
                            Text("\(reset.provider) \(reset.count == 1 ? "reset" : "×\(reset.count)")")
                                .font(.subheadline.weight(.semibold))
                            PhoneRemindMeClockButton(reset: reset)
                            Spacer()
                            if let left = BankedResetRow.timeLeft(reset, at: store.now) {
                                Text(left).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                            }
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 9)
                        .phoneGlassCard(cornerRadius: 14)
                    case .provider(let r):
                        let selected = activeProviderID == r.id
                        Button {
                            selectedProviderID = r.id
                            rightMode = .inspector
                        } label: {
                            DuoCompactProviderCard(
                                reading: r,
                                now: store.now,
                                live: tracking.isLive(r.id),
                                addReset: appearance.givesResets(r.id) ? { quickAddProvider = r.quota.name } : nil
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 16, style: .continuous)
                                    .strokeBorder(selected ? Color.accentColor.opacity(0.85) : Color.clear, lineWidth: 1.6)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 10)
        }
    }

    private var bookRightLivePulse: some View {
        let macSilent = store.macIsSilent && store.snapshot.hasRealData
        let readings = store.intelligenceReadings
        let available = AmbientIntelligence.availableNow(readings: readings, now: store.now, macSilent: macSilent)
        let events = AmbientIntelligence.lifecycleEvents(readings: readings, banked: allResets, now: store.now, macSilent: macSilent)
        let alerts = AmbientIntelligence.quotaGuardian(readings: readings, banked: allResets, history: store.quotaHistory, now: store.now, macSilent: macSilent)

        return ScrollView {
            VStack(spacing: 12) {
                AvailableNowSurface(report: available, family: .systemMedium, now: store.now)
                    .padding(14)
                    .frame(maxWidth: .infinity, minHeight: 150, alignment: .topLeading)
                    .phoneGlassCard(cornerRadius: 20)
                NextResetSurface(events: events, family: .systemMedium, now: store.now)
                    .padding(14)
                    .frame(maxWidth: .infinity, minHeight: 154, alignment: .topLeading)
                    .phoneGlassCard(cornerRadius: 20)
                QuotaGuardianSurface(alerts: alerts, family: .systemMedium)
                    .padding(14)
                    .frame(maxWidth: .infinity, minHeight: 148, alignment: .topLeading)
                    .phoneGlassCard(cornerRadius: 20)
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 14)
        }
    }

    private var bookPulseCoreLeft: some View {
        let macSilent = store.macIsSilent && store.snapshot.hasRealData
        let readings = store.intelligenceReadings
        let available = AmbientIntelligence.availableNow(readings: readings, now: store.now, macSilent: macSilent)
        let events = AmbientIntelligence.lifecycleEvents(readings: readings, banked: allResets, now: store.now, macSilent: macSilent)
        let fleet = AmbientIntelligence.fleetHealth(readings: readings, now: store.now, macSilent: macSilent)
        return ScrollView {
            VStack(spacing: 12) {
                Text("Core Widgets")
                    .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                AvailableNowSurface(report: available, family: .systemMedium, now: store.now)
                    .padding(14).frame(maxWidth: .infinity, minHeight: 148, alignment: .topLeading)
                    .phoneGlassCard(cornerRadius: 20)
                NextResetSurface(events: events, family: .systemMedium, now: store.now)
                    .padding(14).frame(maxWidth: .infinity, minHeight: 152, alignment: .topLeading)
                    .phoneGlassCard(cornerRadius: 20)
                AIFleetSurface(fleet: fleet, family: .systemMedium, now: store.now)
                    .padding(14).frame(maxWidth: .infinity, minHeight: 152, alignment: .topLeading)
                    .phoneGlassCard(cornerRadius: 20)
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 10)
        }
    }

    private var bookPulseIntelligenceRight: some View {
        let macSilent = store.macIsSilent && store.snapshot.hasRealData
        let readings = store.intelligenceReadings
        let alerts = AmbientIntelligence.quotaGuardian(readings: readings, banked: allResets, history: store.quotaHistory, now: store.now, macSilent: macSilent)
        let forecasts = AmbientIntelligence.usageForecast(readings: readings, history: store.quotaHistory, now: store.now, macSilent: macSilent)
        let subs = AmbientIntelligence.subscriptionIntelligence(readings: readings, banked: allResets, now: store.now, macSilent: macSilent)
        let history = AmbientIntelligence.usageHistory(readings: readings, now: store.now, macSilent: macSilent)
        let models = AmbientIntelligence.modelAvailability(readings: readings, now: store.now, macSilent: macSilent)
        return ScrollView {
            VStack(spacing: 12) {
                Text("Ambient Intelligence")
                    .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 14)
                QuotaGuardianSurface(alerts: alerts, family: .systemMedium)
                    .padding(14).frame(maxWidth: .infinity, minHeight: 138, alignment: .topLeading)
                    .phoneGlassCard(cornerRadius: 20)
                UsageForecastSurface(items: forecasts, family: .systemMedium, now: store.now)
                    .padding(14).frame(maxWidth: .infinity, minHeight: 134, alignment: .topLeading)
                    .phoneGlassCard(cornerRadius: 20)
                SubscriptionPulseSurface(report: subs, family: .systemMedium, now: store.now)
                    .padding(14).frame(maxWidth: .infinity, minHeight: 152, alignment: .topLeading)
                    .phoneGlassCard(cornerRadius: 20)
                UsageHistorySurface(report: history, family: .systemMedium)
                    .padding(14).frame(maxWidth: .infinity, minHeight: 138, alignment: .topLeading)
                    .phoneGlassCard(cornerRadius: 20)
                if !models.isEmpty {
                    ModelAvailabilitySurface(items: models, family: .systemMedium, now: store.now, origin: store.activeNonRealOrigin)
                        .padding(14).frame(maxWidth: .infinity, minHeight: 134, alignment: .topLeading)
                        .phoneGlassCard(cornerRadius: 20)
                }
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 14)
        }
    }

    private var bookUsageRight: some View {
        let macSilent = store.macIsSilent && store.snapshot.hasRealData
        let subs = AmbientIntelligence.subscriptionIntelligence(readings: store.intelligenceReadings, banked: allResets, now: store.now, macSilent: macSilent)
        let history = AmbientIntelligence.usageHistory(readings: store.intelligenceReadings, now: store.now, macSilent: macSilent)
        return ScrollView {
            VStack(spacing: 12) {
                Text("Plan Efficiency & Audit")
                    .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 14)
                SubscriptionPulseSurface(report: subs, family: .systemLarge, now: store.now)
                    .padding(14).phoneGlassCard(cornerRadius: 20)
                UsageHistorySurface(report: history, family: .systemMedium)
                    .padding(14).phoneGlassCard(cornerRadius: 20)
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 14)
        }
    }

    private var bookProvidersLeft: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(store.readings.enumerated()), id: \.element.id) { idx, r in
                    if idx > 0 { Divider().opacity(0.4).padding(.leading, 44) }
                    let on = store.tracked.contains(r.id)
                    HStack(spacing: 10) {
                        RoomVendorMark(id: r.id, size: 18)
                        Text(r.quota.name).font(.subheadline.weight(.semibold))
                        Spacer()
                        PhoneLiquidGlassSwitch(
                            isOn: Binding(get: { on }, set: { _ in if store.toggleTracked(r.id) == .limitReached { limitAlert = true } }),
                            label: r.quota.name
                        )
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                }
                if !store.availableCatalogProviders.isEmpty {
                    Divider().opacity(0.4).padding(.vertical, 4)
                    ForEach(store.availableCatalogProviders) { entry in
                        let pending = store.pendingProviderActions[entry.id]
                        HStack(spacing: 10) {
                            RoomVendorMark(id: entry.id, size: 18)
                            Text(entry.name).font(.subheadline.weight(.semibold))
                            Spacer()
                            Button(pending == .enable ? "Queued" : "Enable") {
                                Task { await store.requestProviderAction(entry.id, action: .enable) }
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.mini)
                            .disabled(pending == .enable)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                    }
                }
            }
            .phoneGlassCard(cornerRadius: 18)
            .padding(.horizontal, 14)
            .padding(.bottom, 10)
        }
    }

    private var bookProvidersRight: some View {
        ScrollView {
            VStack(spacing: 12) {
                HomeScreenOverlayControls()
                    .padding(14)
                    .phoneGlassCard(cornerRadius: 18)
                    .padding(.top, 14)
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Banked Resets").font(.subheadline.weight(.bold))
                        Spacer()
                        Button("Manage") { showBanked = true }.font(.caption.weight(.semibold))
                    }
                    ForEach(BankedReset.active(allResets, at: store.now).prefix(4)) { b in
                        BankedResetRow(reset: b, now: store.now)
                    }
                    Button("Quick Add Reset", systemImage: "plus.circle.fill") {
                        quickAddProvider = store.readings.first?.quota.name ?? "Claude"
                    }
                    .font(.caption.weight(.semibold))
                }
                .padding(14)
                .phoneGlassCard(cornerRadius: 18)
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 14)
        }
    }
}

// MARK: - iPhone Duo Partially-Open Desk Stand / Tent HUD

struct DuoTentWorkspaceView: View {
    @EnvironmentObject private var store: CompanionStore
    @StateObject private var tracking = RoomTracking.shared

    var hingeAngleRadians: CGFloat?
    var onExitTent: () -> Void

    @State private var showSettings = false
    @State private var showBanked = false
    @State private var quickAddProvider: String?
    @AppStorage("dashboard.bankedResets.v1") private var resetsData = Data()

    private var resets: [BankedReset] { (try? JSONDecoder().decode([BankedReset].self, from: resetsData)) ?? [] }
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

    var body: some View {
        let macSilent = store.macIsSilent && store.snapshot.hasRealData
        let available = AmbientIntelligence.availableNow(readings: store.intelligenceReadings, now: store.now, macSilent: macSilent)
        let nextEvent = AmbientIntelligence.lifecycleEvents(readings: store.intelligenceReadings, banked: allResets, now: store.now, macSilent: macSilent).first
        let orderedReadings: [ProviderReading] = {
            let base = store.trackedReadings
            if let recID = available.recommended?.id, let idx = base.firstIndex(where: { $0.id == recID }), idx > 0 {
                var copy = base
                let rec = copy.remove(at: idx)
                copy.insert(rec, at: 0)
                return copy
            }
            return base
        }()
        let topRings = Array(orderedReadings.prefix(4))

        ZStack {
            PhoneBackdropView()
            VStack(spacing: 14) {
                // Top Half — Arm's-Length Desk HUD
                VStack(spacing: 14) {
                    HStack {
                        Label("Desk Stand", systemImage: "laptopcomputer")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.secondary)
                        if let origin = store.activeNonRealOrigin {
                            SampleDataBadge(origin: origin)
                        }
                        Spacer()
                        if let rec = available.recommended, let rem = rec.bindingRemainingPercent {
                            HStack(spacing: 6) {
                                RoomVendorMark(id: rec.id, size: 18)
                                Text("Use \(rec.reading.quota.name) · \(QuotaFormat.percent(rem)) left")
                                    .font(.subheadline.weight(.bold).monospacedDigit())
                                    .foregroundStyle(.green)
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(Capsule().fill(Color.green.opacity(0.16)))
                        }
                    }

                    Spacer(minLength: 0)

                    HStack(spacing: 18) {
                        ForEach(topRings) { r in
                            let h = r.quota.headline ?? r.quota.windows.first
                            let f = r.freshness(now: store.now)
                            let passed = h?.resetPassed(at: store.now) ?? false
                            VStack(spacing: 8) {
                                QuotaRing(used: h?.usedPercent, freshness: f, resetPassed: passed, lineWidth: 11, showsText: true)
                                    .frame(width: 116, height: 116)
                                HStack(spacing: 5) {
                                    RoomVendorMark(id: r.id, size: 16)
                                    Text(r.quota.name).font(.subheadline.weight(.bold)).lineLimit(1)
                                }
                                let subParts: [String] = [
                                    passed ? nil : h?.remainingPercent.map { "\(QuotaFormat.percent($0)) left" },
                                    h.flatMap { QuotaFormat.reset($0, now: store.now) },
                                ].compactMap { $0 }
                                if !subParts.isEmpty {
                                    Text(subParts.joined(separator: " · "))
                                        .font(.caption.monospacedDigit())
                                        .foregroundStyle(f == .stale ? Color.orange : Color.secondary)
                                        .lineLimit(1)
                                        .minimumScaleFactor(0.8)
                                }
                            }
                            .frame(maxWidth: .infinity)
                        }
                    }

                    Spacer(minLength: 0)

                    if let nextEvent {
                        HStack(spacing: 8) {
                            WidgetEventKindPill(kind: nextEvent.kind)
                            Text("\(nextEvent.title) in \(nextEvent.countdown(at: store.now))")
                                .font(.subheadline.monospacedDigit().weight(.medium))
                                .foregroundStyle(nextEvent.kind == .promoCreditExpiry ? Color.orange : Color.primary)
                        }
                    }
                }
                .padding(20)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .phoneGlassCard(cornerRadius: 24)

                // Fold Hinge Separation Indicator
                Capsule()
                    .fill(Color.white.opacity(0.24))
                    .frame(width: 96, height: 3)

                // Bottom Half — Tabletop Control Deck
                HStack(spacing: 12) {
                    deskButton(title: store.syncing ? "Syncing…" : "Sync Now", symbol: "arrow.triangle.2.circlepath") {
                        Task { await store.sync(reason: "duo-tent") }
                    }
                    deskButton(title: "Add Reset", symbol: "plus.circle.fill") {
                        quickAddProvider = store.readings.first?.quota.name ?? "Claude"
                    }
                    deskButton(title: "Banked", symbol: "clock.arrow.circlepath") {
                        showBanked = true
                    }
                    deskButton(title: "Settings", symbol: "gearshape") {
                        showSettings = true
                    }
                    deskButton(title: "Book View", symbol: "book.pages") {
                        onExitTent()
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity)
                .phoneGlassCard(cornerRadius: 22)
            }
            .padding(18)
        }
        .sheet(isPresented: $showSettings) { SettingsView().environmentObject(store) }
        .sheet(isPresented: $showBanked) { BankedResetsView(resets: resetBinding, reported: store.reportedResets, now: store.now) }
        .sheet(item: Binding(get: { quickAddProvider.map(DuoQuickAddTarget.init(name:)) }, set: { quickAddProvider = $0?.name })) { target in
            let names = store.readings.map(\.quota.name)
            QuickAddResetSheet(initialProvider: target.name, providerOptions: names.isEmpty ? ["Claude", "Codex"] : names) { added in
                resetBinding.wrappedValue = BankedReset.merging([added], into: resets)
            }
        }
    }

    private func deskButton(title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 8) {
                Image(systemName: symbol)
                    .font(.title2.weight(.semibold))
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(.primary)
            .frame(maxWidth: .infinity, minHeight: 92)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color.primary.opacity(0.06)))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Color.white.opacity(0.20), lineWidth: 0.7))
        }
        .buttonStyle(.plain)
    }
}

private struct DuoQuickAddTarget: Identifiable {
    let name: String
    var id: String { name }
}

#if DEBUG || ROOMIES_INTERNAL_TEST
/// Right leaf for unfolded iPhone Duo Book when Model Intelligence is open on the left leaf:
/// shows live interactive charts and the baseline comparison inspector across the crease-safe spine.
struct DuoBookModelsRightLeaf: View {
    @Binding var selectedModelID: String?
    @ObservedObject private var modelStore = ModelIntelligenceStore.shared
    @EnvironmentObject private var store: CompanionStore
    @State private var chartMode: ModelChartMode = .valueFrontier
    @State private var showCouncilSheet = false

    private var catalogModels: [AAModel] { modelStore.catalog?.models ?? [] }
    private var rosterModels: [AAModel] {
        catalogModels.filter { modelStore.preferences.roster.contains($0.id) }
    }
    private var baselineModel: AAModel? {
        modelStore.preferences.effectiveBaselineID(in: modelStore.catalog).flatMap { modelStore.catalog?.model(id: $0) }
    }
    private var prioritized: [BenchmarkDescriptor] { modelStore.preferences.visiblePrioritizedBenchmarks }
    private var primaryQuality: BenchmarkDescriptor {
        prioritized.first(where: { $0.category == .quality }) ?? .canonical(.intelligence)
    }
    private var activeModel: AAModel? {
        if let id = selectedModelID, let m = modelStore.catalog?.model(id: id) { return m }
        return baselineModel ?? rosterModels.first ?? catalogModels.first
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                if modelStore.catalog != nil {
                    ModelIntelligenceChartDeck(
                        models: rosterModels.isEmpty ? Array(catalogModels.prefix(8)) : rosterModels,
                        baselineModel: baselineModel,
                        workload: modelStore.preferences.activeWorkload,
                        primaryBenchmark: primaryQuality,
                        prioritizedBenchmarks: prioritized,
                        mode: $chartMode,
                        viewports: $modelStore.preferences.chartViewports,
                        selectedModelID: $selectedModelID,
                        onInspect: { selectedModelID = $0.id }
                    )
                    if let active = activeModel {
                        ModelDetailInspectorView(
                            model: active,
                            modelStore: modelStore,
                            showsDismiss: false,
                            onRequestCouncilLink: { _ in showCouncilSheet = true }
                        )
                    }
                } else {
                    VStack(spacing: 12) {
                        Image(systemName: "chart.xyaxis.line")
                            .font(.largeTitle)
                            .foregroundStyle(Color.accentColor)
                        Text("Two-Leaf Model Intelligence")
                            .font(.headline)
                        Text("Connect your free Artificial Analysis key on the left leaf (or preview the demo catalog) to see interactive Pareto frontiers, diminishing-returns reasoning curves, and your personal baseline inspector here.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .padding(24)
                    .frame(maxWidth: .infinity)
                    .phoneGlassCard(cornerRadius: 20)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
        }
        .onAppear { chartMode = modelStore.preferences.defaultChartMode }
        .onChange(of: chartMode) { _, new in modelStore.preferences.defaultChartMode = new }
        .sheet(isPresented: $showCouncilSheet) { CouncilSyncSheet(modelStore: modelStore) }
    }
}
#endif
#endif
