import LimitBarKit
import StoreKit
import SwiftUI

struct WatchDashboardView: View {
    enum Tab: String, Hashable { case now, fleet, resets, settings }

    @EnvironmentObject private var store: CompanionStore
    @Environment(\.isLuminanceReduced) private var isLuminanceReduced
    @ObservedObject private var pro = ProStore.shared
    @State private var tab: Tab = {
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        if let idx = args.firstIndex(of: "-RoomiesWatchPage"), idx + 1 < args.count,
           let parsed = Tab(rawValue: args[idx + 1]) {
            return parsed
        }
        #endif
        return .now
    }()
    @State private var restoreMessage: String?

    private var allResets: [BankedReset] {
        let saved = (UserDefaults.standard.data(forKey: BankedResetUpkeep.storageKey))
            .flatMap { try? JSONDecoder().decode([BankedReset].self, from: $0) } ?? []
        let combined = BankedResetUpkeep.all(manual: saved, readings: store.snapshot.readings)
        return combined.isEmpty ? store.fixtureBankedResetsIfEnabled() : combined
    }

    var body: some View {
        NavigationStack {
            TabView(selection: $tab) {
                nowPage.tag(Tab.now)
                fleetPage.tag(Tab.fleet)
                resetsPage.tag(Tab.resets)
                settingsPage.tag(Tab.settings)
            }
            .tabViewStyle(.verticalPage)
            .navigationTitle("Roomies")
        }
    }

    // MARK: 1. Wrist Hero ("Available Now")

    private var nowPage: some View {
        let macSilent = store.macIsSilent && store.snapshot.hasRealData
        let report = AmbientIntelligence.availableNow(readings: store.intelligenceReadings, now: store.now, macSilent: macSilent)
        let alerts = AmbientIntelligence.quotaGuardian(readings: store.intelligenceReadings, banked: allResets, history: store.quotaHistory, now: store.now, macSilent: macSilent)

        return ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 4) {
                    Text("AVAILABLE NOW")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    if let origin = store.activeNonRealOrigin {
                        Text(origin == .fixture ? "Test data" : "Sample")
                            .font(.system(size: 9.5, weight: .semibold))
                            .lineLimit(1)
                            .fixedSize()
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(Color.purple.opacity(0.24)))
                            .foregroundStyle(.purple)
                    } else {
                        let conf: TelemetryConfidence = report.recommended != nil ? .verified : (report.staleUnverified.isEmpty ? .unavailable : .stale)
                        Text(conf.label)
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(conf.tint)
                    }
                }

                if let rec = report.recommended, let rem = rec.bindingRemainingPercent {
                    HStack(spacing: 8) {
                        RoomVendorMark(id: rec.id, size: 22)
                        Text(rec.reading.quota.name)
                            .font(.headline.weight(.bold))
                            .lineLimit(1)
                    }
                    Text("\(QuotaFormat.percent(rem)) left")
                        .font(.system(size: 32, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(rec.capacityState == .verifiedLow ? Color.orange : Color.green)
                        .minimumScaleFactor(0.7)
                        .lineLimit(1)
                    RoomQuotaTrack(
                        fraction: rem / 100.0,
                        providerID: rec.id,
                        hot: rec.capacityState == .verifiedLow,
                        height: 6,
                        dimmed: isLuminanceReduced
                    )
                    if let win = rec.bindingWindow {
                        Text([win.label, QuotaFormat.reset(win, now: store.now)].compactMap { $0 }.joined(separator: " · "))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                } else {
                    Image(systemName: report.staleUnverified.isEmpty ? "questionmark.circle" : "clock.badge.exclamationmark")
                        .font(.title3)
                        .foregroundStyle(report.staleUnverified.isEmpty ? Color.secondary : Color.orange)
                    Text(report.staleUnverified.isEmpty ? "No verified capacity" : "Telemetry stale")
                        .font(.headline)
                    Text(report.staleUnverified.isEmpty ? "Open Roomies on iPhone or sync Mac" : "Last known only — recheck")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                if !isLuminanceReduced, let topAlert = alerts.first(where: { $0.severity == .critical || $0.severity == .warning }) {
                    HStack(alignment: .top, spacing: 5) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.caption2)
                            .foregroundStyle(topAlert.severity == .critical ? Color.red : Color.orange)
                        Text(topAlert.headline)
                            .font(.caption2.weight(.semibold))
                            .lineLimit(2)
                    }
                    .padding(6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.orange.opacity(0.18)))
                }
            }
            .padding(.leading, 4)
            .padding(.trailing, 10)
        }
        .containerBackground(
            .radialGradient(
                colors: [
                    Color.roomClaude.opacity(isLuminanceReduced ? 0.0 : 0.34),
                    Color.black,
                ],
                center: .topLeading,
                startRadius: 0,
                endRadius: 180
            ),
            for: .navigation
        )
    }

    // MARK: 2. Tracked Provider Fleet

    private var fleetPage: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Providers").font(.caption.weight(.bold)).foregroundStyle(.secondary)
                    Spacer()
                    if let origin = store.activeNonRealOrigin {
                        Text(origin == .fixture ? "Test data" : "Sample")
                            .font(.system(size: 9.5, weight: .semibold))
                            .lineLimit(1)
                            .fixedSize()
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(Color.purple.opacity(0.24)))
                            .foregroundStyle(.purple)
                    }
                }
                if store.trackedReadings.isEmpty {
                    Text("No providers synced yet.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(store.trackedReadings) { r in
                        NavigationLink {
                            WatchProviderDetailView(reading: r)
                        } label: {
                            watchProviderCard(r)
                        }
                        .buttonStyle(.plain)
                    }
                }
                if !store.lockedReadings.isEmpty {
                    Text("+\(store.lockedReadings.count) more on Mac (Pro)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .padding(.top, 2)
                }
            }
            .padding(.leading, 2)
            .padding(.trailing, 10)
        }
        .containerBackground(Color.black, for: .navigation)
    }

    private func watchProviderCard(_ r: ProviderReading) -> some View {
        let q = r.quota
        let f = r.freshness(now: store.now)
        let h = q.headline ?? q.windows.first
        let passed = h?.resetPassed(at: store.now) ?? false
        let hot = !passed && (h?.usedPercent ?? 0) >= 90

        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 5) {
                RoomVendorMark(id: r.id, size: 15)
                Text(q.name)
                    .font(.caption.weight(.bold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                Spacer(minLength: 2)
                if q.hasReading {
                    Text(passed ? "—" : (h?.remainingPercent.map { "\(QuotaFormat.percent($0)) left" } ?? "—"))
                        .font(.system(size: 11.5, weight: .bold, design: .rounded).monospacedDigit())
                        .lineLimit(1)
                        .fixedSize()
                        .foregroundStyle(f >= .stale ? Color.orange : (hot ? Color.roomHot : Color.primary))
                } else {
                    Text("—").font(.caption2).foregroundStyle(.secondary)
                }
            }
            if q.hasReading {
                let remainingFraction = passed ? 0 : (h?.remainingPercent ?? 0) / 100.0
                RoomQuotaTrack(
                    fraction: remainingFraction,
                    providerID: r.id,
                    hot: hot,
                    height: 5,
                    dimmed: f >= .stale
                )
                HStack(spacing: 4) {
                    Text(h?.label ?? "")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer()
                    if f >= .stale {
                        Text(f.label)
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.orange)
                    } else if let h, let reset = QuotaFormat.reset(h, now: store.now) {
                        Text(reset)
                            .font(.system(size: 10).monospacedDigit())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
            } else {
                Text(QuotaFormat.status(q))
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(0.09)))
    }

    // MARK: 3. Upcoming Resets & Banked Expiries

    private var resetsPage: some View {
        let macSilent = store.macIsSilent && store.snapshot.hasRealData
        let events = AmbientIntelligence.lifecycleEvents(readings: store.intelligenceReadings, banked: allResets, now: store.now, macSilent: macSilent)
        let activeBanked = BankedReset.active(allResets, at: store.now)

        return ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                Text("Resets & Deadlines")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.secondary)

                if !activeBanked.isEmpty {
                    ForEach(activeBanked.prefix(4)) { reset in
                        HStack(spacing: 6) {
                            RoomReadinessDot(readiness: reset.readiness(at: store.now), size: 7)
                            VStack(alignment: .leading, spacing: 1) {
                                Text("\(reset.provider) \(reset.count == 1 ? "reset" : "×\(reset.count)")")
                                    .font(.caption.weight(.semibold))
                                    .lineLimit(1)
                                if let left = reset.countdown(at: store.now) {
                                    Text("Expires in \(left)")
                                        .font(.system(size: 10).monospacedDigit())
                                        .foregroundStyle(reset.readiness(at: store.now) == .useNow ? Color.roomHot : Color.secondary)
                                }
                            }
                            Spacer()
                        }
                        .padding(7)
                        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white.opacity(0.08)))
                    }
                }

                ForEach(events.prefix(6)) { ev in
                    HStack(spacing: 6) {
                        Circle().fill(ev.kind.tint).frame(width: 6, height: 6)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(ev.title).font(.caption2.weight(.semibold)).lineLimit(1)
                            Text(ev.kind.badgeLabel).font(.system(size: 9.5)).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(ev.countdown(at: store.now))
                            .font(.caption2.monospacedDigit().weight(.bold))
                            .foregroundStyle(ev.kind == .promoCreditExpiry ? Color.orange : Color.primary)
                    }
                    .padding(.vertical, 2)
                }

                if events.isEmpty && activeBanked.isEmpty {
                    Text("No upcoming resets yet.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 4)
        }
        .containerBackground(Color.black, for: .navigation)
    }

    // MARK: 4. Sync, Pro & About

    private var settingsPage: some View {
        let receipt = store.diagnosticReceipt
        return List {
            Section {
                Button {
                    Task { await store.sync(reason: "watch-manual") }
                } label: {
                    Label(store.syncing ? "Syncing…" : "Sync now", systemImage: "arrow.triangle.2.circlepath")
                }
                .disabled(store.syncing)

                VStack(alignment: .leading, spacing: 3) {
                    if let origin = store.activeNonRealOrigin {
                        Text(origin == .fixture ? "Test data" : "Sample data")
                            .font(.system(size: 9.5, weight: .semibold))
                            .lineLimit(1)
                            .fixedSize()
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(Color.purple.opacity(0.24)))
                            .foregroundStyle(.purple)
                    }
                    Text(receipt.headline).font(.caption.weight(.semibold))
                    if let last = store.snapshot.latestGeneratedAt {
                        Text("Mac \(QuotaFormat.age(last, now: store.now))")
                            .font(.caption2).foregroundStyle(.secondary)
                    } else {
                        Text("No Mac synced yet").font(.caption2).foregroundStyle(.secondary)
                    }
                }
            }

            Section {
                if store.activeNonRealOrigin == .fixture {
                    Label("Fixture active (Test data)", systemImage: "flask")
                        .font(.caption2)
                        .foregroundStyle(.purple)
                } else {
                    Toggle("Sample data", isOn: Binding(
                        get: { store.settings.showSampleData },
                        set: { store.setShowSampleData($0) }
                    ))
                }
            }

            Section("Roomies Pro") {
                if LocalEntitlements.isInternalTestBuild {
                    Text("Developer testing").font(.caption)
                } else if pro.isPro {
                    Text(pro.activeProductName ?? "Active").font(.caption)
                } else {
                    Text("Free · \(ProviderSelection.freeLimit) providers").font(.caption).foregroundStyle(.secondary)
                }
                Button("Restore purchases") {
                    Task { restoreMessage = await pro.restore() ?? "Purchases restored." }
                }
                if let restoreMessage {
                    Text(restoreMessage).font(.caption2).foregroundStyle(.secondary)
                }
            }

            Section("About") {
                if let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String {
                    Text("Roomies V\(build)").font(.caption)
                }
                NavigationLink("Acknowledgements") { AcknowledgementsView() }
            }
        }
        .containerBackground(Color.black, for: .navigation)
    }
}

struct WatchProviderDetailView: View {
    @EnvironmentObject private var store: CompanionStore
    var reading: ProviderReading

    var body: some View {
        let q = reading.quota
        let f = reading.freshness(now: store.now)
        let visibleBalances = q.balances.filter {
            !SyncedUsageSummary.isInternalBalance($0)
            && (store.now < ClaudeDuetMerge.promoCutoff || !ClaudeDuetMerge.isDuetPromoBalance($0))
        }

        ScrollView {
            VStack(spacing: 10) {
                HStack(spacing: 6) {
                    RoomVendorMark(id: reading.id, size: 18)
                    Text(q.name).font(.headline.weight(.bold))
                }
                FreshnessBadge(freshness: f, measuredAt: q.measuredAt, now: store.now)

                if let h = q.headline {
                    QuotaRing(used: h.usedPercent, freshness: f, resetPassed: h.resetPassed(at: store.now), lineWidth: 10)
                        .frame(width: 86, height: 86)
                }

                if let origin = store.activeNonRealOrigin ?? (reading.origin != .collector ? reading.origin : nil) {
                    SampleDataBadge(origin: origin)
                }

                ForEach(q.windows) { w in
                    let passed = w.resetPassed(at: store.now)
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Text(w.label).font(.caption2.weight(.semibold)).lineLimit(1)
                            Spacer()
                            Text(passed ? "—" : QuotaFormat.percent(w.usedPercent))
                                .font(.caption2.monospacedDigit().weight(.bold))
                        }
                        RoomQuotaTrack(fraction: passed ? 0 : (w.usedPercent ?? 0) / 100.0, providerID: reading.id, hot: !passed && (w.usedPercent ?? 0) >= 90, height: 4.5, dimmed: f >= .stale)
                        if let r = QuotaFormat.reset(w, now: store.now) {
                            Text(r).font(.system(size: 9.5)).foregroundStyle(.secondary)
                        }
                    }
                    .padding(6)
                    .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.white.opacity(0.08)))
                }

                ForEach(visibleBalances, id: \.label) { b in
                    VStack(alignment: .leading, spacing: 1) {
                        Text(b.label).font(.system(size: 10)).foregroundStyle(.secondary)
                        Text(b.value).font(.caption2.weight(.semibold).monospacedDigit())
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                if let renewal = q.subscriptionRenewalAt {
                    Text("Renews \(renewal.formatted(date: .abbreviated, time: .omitted))")
                        .font(.system(size: 10)).foregroundStyle(.secondary)
                }
                if let promoExp = q.promoExpiresAt {
                    Text("Promo expires \(promoExp.formatted(date: .abbreviated, time: .shortened))")
                        .font(.system(size: 10)).foregroundStyle(.orange)
                }
                Text("From \(reading.source.name)")
                    .font(.system(size: 9.5))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 4)
        }
        .navigationTitle(q.name)
    }
}
