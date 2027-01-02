import Foundation
import LimitBarKit

/// Publishes the menu bar's normalized readings for the iPhone companion, as a local "outbox" file:
/// ~/Library/Caches/limitbar/companion/outbox.v1.json (contract: LimitBarKit.QuotaEnvelope).
///
/// This app stays ad-hoc signed and never talks to iCloud itself. The separate, team-signed LimitBar Sync agent
/// (Companion/MacSync) reads the outbox and saves it to the user's private CloudKit database. Without that agent
/// the file is just a small local file: the menu bar is unaffected, and deleting it is harmless.
/// Off switch: `defaults write io.github.dancik.limitbar companion.outbox -bool NO`.
enum CompanionExport {
    static var enabled: Bool {
        UserDefaults.standard.object(forKey: "companion.outbox") == nil || UserDefaults.standard.bool(forKey: "companion.outbox")
    }
    static var directory: String {
        let d = "\(Paths.cache)/companion"
        try? FileManager.default.createDirectory(atPath: d, withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        return d
    }
    static var outboxPath: String { "\(directory)/outbox.v1.json" }
    /// Non-secret companion-to-Mac provider commands written by LimitBarSync from private CloudKit.
    static var commandsPath: String { "\(directory)/commands.v1.json" }

    /// A random id made once for this Mac (not a hardware id), so several Macs can publish side by side.
    static var sourceID: String {
        let defaults = UserDefaults.standard
        let key = "companion.sourceID.v1"
        if let stored = defaults.string(forKey: key), UUID(uuidString: stored) != nil { return stored }
        let path = "\(directory)/source-id"
        let imported = try? String(contentsOfFile: path, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
        let id: String
        if let imported, UUID(uuidString: imported) != nil {
            id = imported
        } else {
            id = UUID().uuidString
            Paths.write(Data(id.utf8), to: path)
        }
        defaults.set(id, forKey: key)
        return id
    }

    static var source: SourceDevice {
        SourceDevice(id: sourceID, name: Host.current().localizedName ?? "Mac",
                     appVersion: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String)
    }

    // MARK: mapping (pure: tests/companion.sh runs it through `LimitBar --export-envelope`)

    static func window(_ w: Window, id: String) -> QuotaWindow {
        QuotaWindow(id: id, label: w.label, shortLabel: w.short, period: QuotaWindow.period(label: w.label, short: w.short),
                    usedPercent: w.used, resetsAt: w.resetsAt, resetIsDateOnly: w.resetDateOnly == true)
    }

    static func provider(_ s: Snapshot) -> ProviderQuota {
        if s.vendor.kind == .accountFree {
            let unavailable = Snapshot.accountFreeUnavailable(s.vendor)
            return ProviderQuota(id: ProviderID(s.vendor.rawValue), name: s.vendor.name, product: s.vendor.product,
                                 kind: .accountFree, status: s.state == .disabled ? .disabled : .unavailable,
                                 issue: s.state == .disabled ? nil : unavailable.error)
        }
        // Window ids: slug of the label, made unique within the provider.
        var seen: [String: Int] = [:]
        var ids: [String] = []
        for w in s.windows {
            let base = QuotaWindow.slug(w.label)
            let n = seen[base, default: 0]; seen[base] = n + 1
            ids.append(n == 0 ? base : "\(base)-\(n + 1)")
        }
        var windows: [QuotaWindow] = []
        for (w, id) in zip(s.windows, ids) { windows.append(window(w, id: id)) }
        var headline: String? = nil
        if let b = s.bar, let i = s.windows.firstIndex(of: b) { headline = ids[i] }
        let kind: ProviderKind
        switch s.vendor.kind {
        case .cli: kind = .cli
        case .web: kind = .web
        case .shared: kind = .shared
        case .accountFree: kind = .accountFree
        }
        var balances: [QuotaBalance] = []
        for x in s.extras ?? [] {
            balances.append(QuotaBalance(label: x.label, value: x.value, usedPercent: x.used, footnote: x.footnote))
        }
        // Store.merge re-sends the last good numbers after a failure with this fixed text, or as `expired`.
        let failedCarry: Bool = s.error?.hasPrefix("Couldn't read") ?? false
        let expiredCarry = s.state == .expired && (!s.windows.isEmpty || !(s.extras ?? []).isEmpty)
        var p = ProviderQuota(id: ProviderID(s.vendor.rawValue), name: s.vendor.name, kind: kind,
                              status: ProviderStatus(rawValue: s.state.rawValue) ?? .unknown)
        p.product = s.vendor.product
        p.plan = s.plan.isEmpty ? nil : s.plan
        p.headlineWindowID = headline
        p.windows = windows
        p.balances = balances
        p.notes = s.notes
        p.bankedResets = s.resetCredits
        p.subscriptionRenewalAt = s.subscriptionRenewalAt
        p.promoExpiresAt = s.promoExpiresAt
        p.measuredAt = s.measuredAt
        p.issue = s.error
        p.isCarriedOver = failedCarry || expiredCarry
        if let shared = s.sharedWith { p.sharedWith = ProviderID(shared.rawValue) }
        p.billingPoolID = s.billingPoolID
        return p
    }

    /// Links Grok Build (`grok`) and Grok Bot (`grokbot`) when either confirms unified xAI billing so
    /// shared-pool totals never double-count capacity while both surfaces remain visible.
    static func linkingSharedPools(_ snaps: [Vendor: Snapshot]) -> [Vendor: Snapshot] {
        var out = snaps
        if let g = out[.grok], let gb = out[.grokBot],
           g.state != .disabled, gb.state != .disabled,
           (g.billingPoolID == "xai-unified" || gb.billingPoolID == "xai-unified") {
            var gCopy = g
            var gbCopy = gb
            gCopy.billingPoolID = "xai-unified"
            gbCopy.billingPoolID = "xai-unified"
            if gbCopy.state == .ok && !gbCopy.windows.isEmpty {
                gCopy.sharedWith = .grokBot
            } else if gCopy.state == .ok && !gCopy.windows.isEmpty {
                gbCopy.sharedWith = .grok
            }
            out[.grok] = gCopy
            out[.grokBot] = gbCopy
        }
        return out
    }

    /// Every provider the panel would list (enabled; missing CLIs included so the phone can say why).
    static func envelope(_ snaps: [Vendor: Snapshot], source: SourceDevice, now: Date,
                         origin: DataOrigin = .collector) -> QuotaEnvelope {
        let linked = linkingSharedPools(snaps)
        let providers = Vendor.allCases.compactMap { v -> ProviderQuota? in
            guard let s = linked[v], s.state != .disabled else { return nil }
            return provider(s)
        }
        return QuotaEnvelope(origin: origin, generatedAt: now, source: source, providers: providers)
    }

    // MARK: writing

    private static var lastWritten: QuotaEnvelope?

    /// Links original-slot Grok Build (`grok`) and Grok Bot (`grokbot`) quotas when verified live telemetry
    /// confirms unified xAI billing (`billingPoolID == "xai-unified"`), attaching the deterministic pool UUID so
    /// both `ProviderBillingPool` and `AmbientIntelligence` deduplicate shared capacity cleanly.
    static func linkingSharedPools(in quotas: [ProviderQuota]) -> [ProviderQuota] {
        guard let gi = quotas.firstIndex(where: { $0.id == .grok && $0.accountSlot == nil && $0.status != .disabled }),
              let gbi = quotas.firstIndex(where: { $0.id == .grokBot && $0.accountSlot == nil && $0.status != .disabled }),
              quotas[gi].billingPoolID == "xai-unified" || quotas[gbi].billingPoolID == "xai-unified" else {
            return quotas
        }
        var out = quotas
        let poolUUID = out[gi].sharedBillingPool ?? out[gbi].sharedBillingPool ?? ProviderBillingPool.xaiUnifiedPoolID
        out[gi].billingPoolID = "xai-unified"
        out[gbi].billingPoolID = "xai-unified"
        if out[gi].sharedBillingPool == nil { out[gi].sharedBillingPool = poolUUID }
        if out[gbi].sharedBillingPool == nil { out[gbi].sharedBillingPool = poolUUID }
        if out[gbi].status == .ok && !out[gbi].windows.isEmpty {
            out[gi].sharedWith = .grokBot
        } else if out[gi].status == .ok && !out[gi].windows.isEmpty {
            out[gbi].sharedWith = .grok
        }
        return out
    }

    /// Writes the outbox when the content changed, or at least every heartbeat so the phone can tell a live Mac
    /// from a silent one. Cheap: a few KB, only on the main thread's existing save points and the 30 s timer.
    static func publish(quotas: [ProviderQuota], now: Date = Date(), policy: FreshnessPolicy = .standard) {
        guard enabled else { return }
        let linked = linkingSharedPools(in: quotas)
        let extra = linked.filter { $0.accountSlot != nil }
        var e = QuotaEnvelope(origin: .collector, generatedAt: now, source: source,
                              providers: linked.filter { $0.accountSlot == nil },
                              additionalAccounts: extra.isEmpty ? nil : extra, accountScoped: true)
        let manual = ManualResets.load(now: now)
        e.providers = ManualResets.adding(manual, to: e.providers)
        if let extras = e.additionalAccounts { e.additionalAccounts = ManualResets.adding(manual, to: extras) }
        e.providers = addingCachedUsage(to: e.providers, now: now)
        if let last = lastWritten, last.sameContent(as: e), now.timeIntervalSince(last.generatedAt) < policy.heartbeat { return }
        guard let data = try? QuotaCodec.encode(e) else { return }
        Paths.write(data, to: outboxPath)
        lastWritten = e
    }

    /// Attaches cached local CLI token & estimated USD summaries inside `ProviderQuota.balances`
    /// (strictly within v1 keys) so the iPhone Usage tab shows live Mac token value without altering `--export-envelope`.
    private static func addingCachedUsage(to providers: [ProviderQuota], now: Date) -> [ProviderQuota] {
        guard let summary = UsageScanner.cachedSummary(cacheFile: "\(Paths.cache)/usage.json", now: now) else {
            return providers
        }
        let weekDays = summary.keys
        guard let todayKey = weekDays.last else { return providers }
        return providers.map { provider in
            guard provider.kind != .accountFree, let vendor = Vendor(rawValue: provider.id.rawValue),
                  let vu = summary.vendors[vendor], vu.reported else { return provider }
            let wTotal = vu.total(weekDays)
            let wUSD = vu.estimatedCostUSD(weekDays)
            let dTotal = vu.total([todayKey])
            let dUSD = vu.estimatedCostUSD([todayKey])
            guard wTotal.tokens > 0 || dTotal.tokens > 0 else { return provider }
            var updated = provider
            updated.balances.removeAll(where: SyncedUsageSummary.isInternalBalance)
            updated.balances.append(
                SyncedUsageSummary(weekTokens: wTotal.tokens, weekCalls: wTotal.calls, weekUSD: wUSD,
                                   todayTokens: dTotal.tokens, todayCalls: dTotal.calls, todayUSD: dUSD).toBalance()
            )
            return updated
        }
    }
}
