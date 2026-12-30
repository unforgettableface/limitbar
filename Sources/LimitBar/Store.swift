import AppKit
import Combine
import Foundation
import LimitBarKit

/// Keeps one Snapshot per configured account fresh at the lowest cost:
/// - one CLI at a time on a serial queue, hard 20–40 s deadlines, whole process group killed;
/// - a source is re-polled only when its own activity files moved since the last poll (or its reset time
///   passed), plus a slow safety interval; hovering refreshes anything older than 90 s;
/// - Claude reads the opt-in statusline file for free and runs `claude -p /usage` at most every 20 min
///   when that file is missing or stale;
/// - paused while the Mac sleeps, refreshed on wake; last good values cached on disk, never shown as 0.
final class Store: ObservableObject {
    @Published private(set) var accounts = CollectorAccounts.load()
    @Published private(set) var accountSnapshots: [ProviderAccountID: Snapshot] = [:]
    @Published private(set) var polling: Set<ProviderAccountID> = []
    @Published private(set) var accountIssue: String?
    private var removing: Set<ProviderAccountID> = []

    /// Legacy menu/panel callers use the selected slot. The publisher reads every slot independently.
    var snaps: [Vendor: Snapshot] {
        Self.selectedSnapshots(accounts: accounts, accountSnapshots: accountSnapshots)
    }
    var busy: Set<Vendor> {
        Set(Vendor.allCases.filter { polling.contains(accounts.selected(for: $0)) })
    }

    static func selectedSnapshots(
        accounts: CollectorAccounts,
        accountSnapshots: [ProviderAccountID: Snapshot]
    ) -> [Vendor: Snapshot] {
        Dictionary(uniqueKeysWithValues: Vendor.allCases.compactMap { vendor in
            accountSnapshots[vendor.account(accounts.selected(for: vendor))].map { (vendor, $0) }
        })
    }

    static func installedVendors(
        accounts: CollectorAccounts,
        accountSnapshots: [ProviderAccountID: Snapshot]
    ) -> [Vendor] {
        uniquePools(
            visibleVendors(accounts: accounts, accountSnapshots: accountSnapshots),
            accounts: accounts,
            accountSnapshots: accountSnapshots
        )
    }

    func setAccountSnapshotsForTesting(_ next: [ProviderAccountID: Snapshot]) {
        accountSnapshots = next
    }

    func setAccountsForTesting(_ next: CollectorAccounts) {
        accounts = next
    }

    func snapshot(_ v: Vendor, account: ProviderAccountID? = nil) -> Snapshot? {
        accountSnapshots[v.account(account)]
    }

    func accountLabel(_ v: Vendor, id: ProviderAccountID) -> String {
        guard let account = accounts.accounts(for: v).first(where: { $0.id == id }), id.slot != nil else { return v.name }
        return "\(v.name) · \(account.nickname)"
    }

    func selectAccount(_ id: ProviderAccountID, for v: Vendor) {
        accounts.select(id, for: v)
        accounts.save()
    }

    func addAccount(for v: Vendor) {
        guard v.allowsAdditionalAccounts else { return }
        let id = accounts.add(for: v)
        accounts.save()
        saveCache()
        openAccount(v, id: id)
    }

    func openAccount(_ v: Vendor, id: ProviderAccountID) {
        guard accounts.contains(id, for: v), !removing.contains(id) else { return }
        MainActor.assumeIsolated {
            SignInWindow.show(v, account: id, label: accountLabel(v, id: id)) { [weak self] in
                guard let self else { return }
                WebFetcher.cancel(id)
                self.refreshOne(v, account: id)
            }
        }
    }

    func setPool(_ v: Vendor, id: ProviderAccountID, sharedWith other: ProviderAccountID?) {
        guard id != other, accounts.contains(id, for: v) else { return }
        if let other {
            guard let otherVendor = Vendor(rawValue: other.provider.rawValue),
                  let entry = accounts.accounts(for: otherVendor).first(where: { $0.id == other }) else { return }
            let pool = entry.sharedPool ?? UUID()
            accounts.setPool(pool, for: other, vendor: otherVendor)
            accounts.setPool(pool, for: id, vendor: v)
        } else {
            accounts.setPool(nil, for: id, vendor: v)
        }
        accounts.save()
        saveCache()
    }
    /// Menu bar options (Providers page): time until each shown limit resets, and until the next banked reset expires.
    @Published var barResetTimes = UserDefaults.standard.bool(forKey: "bar.resetTimes") {
        didSet { UserDefaults.standard.set(barResetTimes, forKey: "bar.resetTimes") }
    }
    @Published var barBankedReset = UserDefaults.standard.bool(forKey: "bar.bankedReset") {
        didSet { UserDefaults.standard.set(barBankedReset, forKey: "bar.bankedReset") }
    }
    /// Read-only Host Budget pill on the Limits tab (on by default) and optional compact menu-bar badge (opt-in).
    @Published var panelHostBudget: Bool = {
        #if DEBUG
        if CommandLine.arguments.contains("--no-host-budget") { return false }
        #endif
        return (UserDefaults.standard.object(forKey: "panel.hostBudget") as? Bool) ?? true
    }() {
        didSet { UserDefaults.standard.set(panelHostBudget, forKey: "panel.hostBudget") }
    }
    @Published var barHostBudget: Bool = {
        #if DEBUG
        if CommandLine.arguments.contains("--bar-host-budget") { return true }
        #endif
        return UserDefaults.standard.bool(forKey: "bar.hostBudget")
    }() {
        didSet {
            UserDefaults.standard.set(barHostBudget, forKey: "bar.hostBudget")
            syncHostBudgetStaleTracking(notifyOnStaleFlip: false)
        }
    }
    @Published private(set) var hostBudget: HostBudgetSnapshot?
    let hostBudgetStaleAfter: TimeInterval
    private let hostBudgetReader = HostBudgetReader()
    private var lastHostBudgetStaleState: Bool?
    private var hostBudgetStaleTimer: Timer?

    deinit {
        hostBudgetStaleTimer?.invalidate()
        timer?.invalidate()
    }

    func refreshHostBudget(force: Bool = false, now: Date = Date()) {
        let next = hostBudgetReader.read(force: force)
        if next != hostBudget {
            hostBudget = next
            syncHostBudgetStaleTracking(now: now, notifyOnStaleFlip: false)
        } else {
            syncHostBudgetStaleTracking(now: now, notifyOnStaleFlip: true)
        }
    }

    private func syncHostBudgetStaleTracking(now: Date = Date(), notifyOnStaleFlip: Bool) {
        hostBudgetStaleTimer?.invalidate()
        hostBudgetStaleTimer = nil
        guard let budget = hostBudget else {
            lastHostBudgetStaleState = nil
            return
        }
        let isNowStale = budget.isStale(now: now, staleAfter: hostBudgetStaleAfter)
        let stateChanged = (lastHostBudgetStaleState != nil && lastHostBudgetStaleState != isNowStale)
        lastHostBudgetStaleState = isNowStale
        if notifyOnStaleFlip && stateChanged {
            objectWillChange.send()
        }
        let nextBoundary: Date?
        if budget.isFutureSkewed(now: now) {
            // Forward-skewed snapshots become live once `generatedAt - now <= maxFutureSkew`.
            nextBoundary = budget.generatedAt.addingTimeInterval(-HostBudgetContract.maxFutureSkew)
        } else if !isNowStale {
            nextBoundary = budget.generatedAt.addingTimeInterval(hostBudgetStaleAfter)
        } else {
            nextBoundary = nil
        }
        guard let deadline = nextBoundary else { return }
        let remaining = max(0.02, deadline.timeIntervalSince(now) + 0.05)
        let staleTimer = Timer(timeInterval: remaining, repeats: false) { [weak self] _ in
            self?.handleHostBudgetStaleBoundary()
        }
        RunLoop.main.add(staleTimer, forMode: .common)
        hostBudgetStaleTimer = staleTimer
    }

    private func handleHostBudgetStaleBoundary(now: Date = Date()) {
        let next = hostBudgetReader.read(force: false)
        if next != hostBudget {
            hostBudget = next
            syncHostBudgetStaleTracking(now: now, notifyOnStaleFlip: false)
            return
        }
        syncHostBudgetStaleTracking(now: now, notifyOnStaleFlip: true)
    }

    /// Typed in on this Mac, for providers that don't report theirs.
    @Published private(set) var manualResets = ManualResets.load()

    func addReset(_ r: BankedReset) { setResets(BankedReset.merging([r], into: manualResets)) }
    func useReset(_ id: UUID) {
        setResets(manualResets.compactMap { r in
            guard r.id == id else { return r }
            guard r.count > 1 else { return nil }
            var left = r; left.count -= 1
            return left
        })
    }
    func removeReset(_ id: UUID) { setResets(manualResets.filter { $0.id != id }) }
    private func setResets(_ list: [BankedReset]) {
        manualResets = list
        ManualResets.save(list)
        publish()
    }

    /// Banked resets the enabled providers report plus the typed-in ones, soonest first.
    var bankedResets: [BankedReset] {
        let quotas = exportedQuotas
        let reported = BankedReset.reported(by: quotas)
        return BankedReset.active(BankedReset.unreported(manualResets, reported: reported) + reported, at: Date())
    }

    private let queue = DispatchQueue(label: "limitbar.fetch", qos: .utility)
    private var timer: Timer?
    private var asleep = false
    private var lastPoll: [ProviderAccountID: Date] = [:]
    private var lastActivity: [ProviderAccountID: Date] = [:]
    private var lastClaudeUsage = Date.distantPast
    private var lastAccountCheck = Date.distantPast
    private var lastCodexServer = Date.distantPast
    private var claudeAccount: (signedIn: Bool, plan: String)?
    /// Web providers: failures in a row and the earliest next try (backoff, Retry-After).
    private var failures: [ProviderAccountID: Int] = [:]
    private var notBefore: [ProviderAccountID: Date] = [:]

    private var cacheFile: String { "\(Paths.cache)/state.json" }
    /// Muse, Devin and Claude Duet are cached apart, so state.json stays readable by upstream LimitBar (rollback).
    private var webCacheFile: String { "\(Paths.cache)/state-web.json" }
    /// Last normalized Duet promotional-credit reading (dollars, reset, end); nil until a verified source fills it.
    private static var promoFile: String { "\(Paths.cache)/duet-promo.json" }
    /// Duet promo reader state: nil = fine; otherwise shown on the Duet row next to the last good promo.
    private var promoStatus: String?
    private var promoBusy = false, promoLast = Date.distantPast, promoNotBefore = Date.distantPast, promoFailures = 0
    private(set) var promoExpired = false

    private func duetSnap() -> Snapshot {
        var st = promoStatus
        if st == nil, !ProviderSettings.signedIn(.duet) { st = "sign in to claude.ai under Providers to read it" }
        let c = accountSnapshots[Vendor.claude.legacyAccount].flatMap { $0.state == .disabled ? nil : $0 }   // Duet's source even when Claude's row is off
        return WebParse.duet(from: c, promo: Store.duetPromo, promoStatus: st)
    }

    private func pollPromo(force: Bool) {
        guard ProviderSettings.enabled(.duet), ProviderSettings.signedIn(.duet), !promoBusy, !promoExpired || force,
              ProviderSettings.duetPromoActive(),                                   // retired: never asked again
              promoNotBefore <= Date() else { return }
        let age = Date().timeIntervalSince(promoLast)
        if age < webMinGap { return }
        let resetPassed = Store.duetPromo?.resetsAt.map { $0 < Date() } ?? false
        guard force || resetPassed || age > 30 * 60 else { return }
        promoBusy = true
        let org = ProviderSettings.duetOrg
        dispatchPrecondition(condition: .onQueue(.main))
        MainActor.assumeIsolated {
            WebFetcher.run(.duet, script: WebScripts.duetPromo, args: ["org0": org ?? ""], timeout: 45) { [weak self] e in
                guard let self = self else { return }
                self.promoBusy = false
                self.promoLast = Date()
                switch WebParse.duetPromo(e) {
                case .ok(let p):
                    if let o = e.data["org"] as? String { ProviderSettings.duetOrg = o }
                    self.promoFailures = 0; self.promoStatus = nil; self.promoExpired = false
                    if let p = p, let d = try? { let x = JSONEncoder(); x.dateEncodingStrategy = .iso8601; return try x.encode(p) }() {
                        Paths.write(d, to: Store.promoFile)
                    } else {
                        try? FileManager.default.removeItem(atPath: Store.promoFile)
                        self.promoStatus = "none on this account"
                    }
                case .signedOut:
                    self.promoExpired = true
                    self.promoStatus = "claude.ai session expired — sign in again under Providers"
                case .staleOrg:
                    ProviderSettings.duetOrg = nil; self.promoLast = .distantPast      // rediscover on the next tick
                case .failed(let msg, let retry):
                    self.promoFailures += 1
                    self.promoNotBefore = Date().addingTimeInterval(Backoff.delay(failures: self.promoFailures, retryAfter: retry))
                    self.promoStatus = "couldn't read — \(msg)"
                }
                if ProviderSettings.enabled(.duet) { self.accountSnapshots[Vendor.duet.legacyAccount] = self.duetSnap() }
                self.saveCache()
            }
        }
    }

    /// Hermetic test override; `nil` in production (`Some(nil)` forces no Duet promo file, `Some(promo)` injects a fixture).
    static var duetPromoOverrideForTesting: DuetPromo??

    static var duetPromo: DuetPromo? {
        if let override = duetPromoOverrideForTesting {
            return override
        }
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        return (try? Data(contentsOf: URL(fileURLWithPath: Store.promoFile)))
            .flatMap { try? dec.decode(DuetPromo.self, from: $0) }
    }
    private let home = CLI.home

    /// Slow safety net per source even when nothing moved (another machine may spend the same quota).
    private let idleInterval: [Vendor: TimeInterval] = [.claude: 20 * 60, .gemini: 30 * 60, .codex: 30 * 60, .grok: 30 * 60,
                                                        .copilot: 30 * 60, .kiro: 30 * 60, .amp: 30 * 60,
                                                        .grokBot: 30 * 60, .cursor: 30 * 60, .openRouter: 30 * 60,
                                                        .muse: 30 * 60, .devin: 30 * 60, .geminiApp: 30 * 60]
    /// Minimum gap between polls when activity moved.
    private let busyInterval: [Vendor: TimeInterval] = [.claude: 60, .gemini: 5 * 60, .codex: 60, .grok: 5 * 60,
                                                        .copilot: 5 * 60, .kiro: 5 * 60, .amp: 5 * 60]
    /// Web providers are never asked more often than this, even on hover or Refresh.
    private let webMinGap: TimeInterval = 2 * 60
    /// A missing CLI is looked for again this often (it may have just been installed).
    private let missingInterval: TimeInterval = 5 * 60

    /// Vendors the panel lists: turned on, and for CLI vendors installed. Missing ones get one quiet line.
    var installed: [Vendor] {
        Self.installedVendors(accounts: accounts, accountSnapshots: accountSnapshots)
    }

    /// The menu-bar toggle applies before choosing one visible representative per pool.
    var inBar: [Vendor] {
        Self.uniquePools(
            Self.visibleVendors(accounts: accounts, accountSnapshots: accountSnapshots).filter {
                ProviderSettings.inBar($0, account: accounts.selected(for: $0))
            },
            accounts: accounts,
            accountSnapshots: accountSnapshots
        )
    }

    /// Single shared queue projection for both the Limits list and the menu bar.
    var providerQueue: ProviderQueue {
        ProviderQueue(installed: installed, snapshots: snaps, duetActive: ProviderSettings.duetPromoActive(),
                      barCandidates: inBar)
    }

    private static func visibleVendors(
        accounts: CollectorAccounts,
        accountSnapshots: [ProviderAccountID: Snapshot]
    ) -> [Vendor] {
        Vendor.allCases.filter { v in
            let id = accounts.selected(for: v)
            guard ProviderSettings.enabled(v, account: id) else { return false }
            guard let s = accountSnapshots[id] else { return true }
            return s.state != .missing && s.state != .disabled
        }
    }

    private static func uniquePools(
        _ vendors: [Vendor],
        accounts: CollectorAccounts,
        accountSnapshots: [ProviderAccountID: Snapshot]
    ) -> [Vendor] {
        var positions: [UUID: Int] = [:]
        var visible: [Vendor] = []
        for v in vendors {
            let selected = accounts.selected(for: v)
            let pool = accounts.accounts(for: v).first { $0.id == selected }?.sharedPool
            if let pool, let index = positions[pool] {
                let current = visible[index]
                let currentReading = accountSnapshots[accounts.selected(for: current)]
                if accountSnapshots[selected]?.state == .ok, currentReading?.state != .ok {
                    visible[index] = v
                }
            } else {
                if let pool { positions[pool] = visible.count }
                visible.append(v)
            }
        }
        return visible
    }

    /// Settings changed (Providers page): re-publish so the bar and panel redraw, fetch what was turned on.
    func settingsChanged(_ v: Vendor, account: ProviderAccountID? = nil) {
        let id = v.account(account)
        if v == .claude {
            if ProviderSettings.enabled(.claude) {
                if accountSnapshots[Vendor.claude.legacyAccount]?.state == .disabled { accountSnapshots[Vendor.claude.legacyAccount] = nil }
                if ProviderSettings.duetPromoActive() {
                    if accountSnapshots[Vendor.duet.legacyAccount]?.state == .disabled { accountSnapshots[Vendor.duet.legacyAccount] = nil }
                    accountSnapshots[Vendor.duet.legacyAccount] = duetSnap()
                    pollPromo(force: true)
                } else {
                    accountSnapshots[Vendor.duet.legacyAccount] = nil
                }
                refreshOne(.claude)
            } else {
                accountSnapshots[Vendor.claude.legacyAccount] = .status(.claude, .disabled)
                accountSnapshots[Vendor.duet.legacyAccount] = .status(.duet, .disabled)
            }
            objectWillChange.send()
            saveCache()
            return
        }
        if ProviderSettings.enabled(v, account: id) {
            if accountSnapshots[id]?.state == .disabled { accountSnapshots[id] = nil }
            if v == .duet { accountSnapshots[id] = duetSnap() } else { refreshOne(v, account: id) }
        }
        objectWillChange.send()
        saveCache()
    }

    /// Explicit reauthentication clears backoff for this account only.
    func refreshOne(_ v: Vendor, account: ProviderAccountID? = nil) {
        let id = v.account(account)
        guard accounts.contains(id, for: v), !removing.contains(id), ProviderSettings.enabled(v, account: id) else { return }
        if v == .duet {
            promoExpired = false; promoNotBefore = .distantPast; promoFailures = 0; promoStatus = nil; promoLast = .distantPast
            accountSnapshots[id] = duetSnap()
            pollPromo(force: true)
            return
        }
        if v.kind == .web { notBefore[id] = nil; failures[id] = 0 }
        if !polling.contains(id) { schedule(v, id: id, force: true) }
    }

    func signOut(_ v: Vendor, account: ProviderAccountID? = nil, remove: Bool = false) {
        let id = v.account(account)
        guard accounts.contains(id, for: v), removing.insert(id).inserted else { return }
        accountIssue = nil
        MainActor.assumeIsolated {
            SignInWindow.signOut(v, account: id) { [weak self] removed in
                guard let self else { return }
                self.removing.remove(id)
                guard removed else {
                    self.accountIssue = "Couldn’t clear \(self.accountLabel(v, id: id)). Try again."
                    return
                }
                if v == .duet {
                    try? FileManager.default.removeItem(atPath: Store.promoFile)
                    ProviderSettings.duetOrg = nil
                    self.promoStatus = nil
                    self.accountSnapshots[id] = self.duetSnap()
                } else {
                    self.accountSnapshots[id] = remove ? nil : .status(v, .signedOut)
                }
                self.failures[id] = nil
                self.notBefore[id] = nil
                self.lastPoll[id] = nil
                if remove {
                    let wasSelected = self.accounts.selected(for: v) == id
                    self.accounts.remove(id, for: v)
                    if id.slot == nil {
                        ProviderSettings.setEnabled(v, false, account: id)
                    } else {
                        ProviderSettings.removeExtraSettings(v, account: id)
                    }
                    if wasSelected, let remaining = self.accounts.accounts(for: v).first(where: {
                        ProviderSettings.enabled(v, account: $0.id)
                    }) {
                        self.accounts.select(remaining.id, for: v)
                    }
                    self.accounts.save()
                }
                self.saveCache()
            }
        }
    }

    /// `live: false` only loads the cached readings: no CLI runs, no timers (debug panel renders).
    init(live: Bool = true, hostBudgetStaleAfter: TimeInterval = HostBudgetContract.defaultStaleAfter) {
        self.hostBudgetStaleAfter = hostBudgetStaleAfter
        #if DEBUG
        if !CommandLine.arguments.contains("--fixture-static") {
            ProviderSettings.migrateUnifiedClaudeIfNeeded()
        }
        #else
        ProviderSettings.migrateUnifiedClaudeIfNeeded()
        #endif
        loadCache()
        refreshHostBudget(force: true)
        guard live else { return }
        hostBudgetReader.startWatching { [weak self] in
            self?.refreshHostBudget(force: false)
        }
        let ws = NSWorkspace.shared.notificationCenter
        ws.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in self?.asleep = true }
        ws.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.asleep = false; self?.refresh(force: true)
        }
        timer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in self?.refresh() }
        timer?.tolerance = 10
        refresh(force: true)
    }

    /// Called by the timer (every 30 s, cheap checks only), on wake, on hover and from the panel.
    func refresh(force: Bool = false, olderThan: TimeInterval? = nil) {
        guard !asleep else { return }
        refreshHostBudget(force: force)
        // If Duet's promotion retired while the Mac stayed awake, drop its bar and clear it from the iPhone outbox live.
        if !ProviderSettings.duetPromoActive(), accountSnapshots[Vendor.duet.legacyAccount] != nil {
            accountSnapshots[Vendor.duet.legacyAccount] = nil
            saveCache()
        }
        processCompanionCommands()
        publish()          // heartbeat: re-written at most every 10 min when unchanged
        for v in Vendor.allCases where v.kind != .shared {
            for account in accounts.accounts(for: v) where shouldPoll(v, id: account.id, force: force, olderThan: olderThan) {
                schedule(v, id: account.id, force: force)
            }
        }
        pollPromo(force: force)
    }

    private func shouldPoll(_ v: Vendor, id: ProviderAccountID, force: Bool, olderThan: TimeInterval?) -> Bool {
        // Claude is read for Duet too (same plan pool), even with Claude's own row switched off.
        let wanted = ProviderSettings.enabled(v, account: id) || (v == .claude && ProviderSettings.enabled(.duet))
        if polling.contains(id) || removing.contains(id) || !wanted { return false }
        let last = lastPoll[id] ?? .distantPast
        let age = Date().timeIntervalSince(last)
        if v.kind == .web {
            // Never signed in here: nothing to ask. Backoff and a minimum gap apply even to Refresh.
            guard ProviderSettings.signedIn(v, account: id) else { return accountSnapshots[id] == nil }
            if accountSnapshots[id]?.state == .expired, !force { return false }    // only a new sign-in can help
            if let nb = notBefore[id], nb > Date() { return false }
            if age < webMinGap { return false }
            if force { return true }
            if let o = olderThan { return age > max(o, 10 * 60) }
            if let s = accountSnapshots[id], s.windows.contains(where: { $0.resetPassed }) { return true }
            return age > idleInterval[v]!
        }
        if force { return true }
        if let s = accountSnapshots[id], s.state == .missing || s.state == .untrusted { return age > missingInterval }
        if v == .claude { return age > 30 }      // the file read is free; the expensive part is gated inside
        if let o = olderThan { return age > o }
        if let s = accountSnapshots[id], s.windows.contains(where: { $0.resetPassed }) { return age > 60 }
        let act = activity(v)
        if let a = act, a > (lastActivity[id] ?? .distantPast), age > busyInterval[v]! { return true }
        return age > idleInterval[v]!
    }

    /// Newest mtime among the files that move when this vendor's quota is being spent.
    private func activity(_ v: Vendor) -> Date? {
        let fm = FileManager.default
        var candidates: [String]
        switch v {
        case .claude: candidates = [Fetch.claudeFilePath]
        case .gemini: candidates = ["\(home)/.gemini/antigravity-cli/conversations"]
        case .codex:
            // ~/.codex/sessions/YYYY/MM/DD: today's directory moves on every new session
            let c = Calendar.current, d = Date(), root = "\(home)/.codex/sessions"
            candidates = [root, String(format: "%@/%04d/%02d/%02d", root, c.component(.year, from: d),
                                       c.component(.month, from: d), c.component(.day, from: d))]
        case .grok: candidates = ["\(home)/.grok/sessions"]
        case .copilot: candidates = ["\(home)/.config/gh/hosts.yml"]
        case .kiro: candidates = ["\(home)/Library/Application Support/kiro-cli/data.sqlite3", "\(home)/.kiro"]
        case .amp: candidates = ["\(home)/.local/share/amp"]
        case .grokBot, .cursor, .openRouter, .muse, .devin, .duet, .geminiApp: candidates = []
        }
        if v == .grok, let root = candidates.last, let subs = try? fm.contentsOfDirectory(atPath: root) {
            candidates += subs.map { "\(root)/\($0)" }       // one level down: per-project session folders
        }
        return candidates.compactMap { Fetch.mtime($0) }.max()
    }

    private func schedule(_ v: Vendor, id: ProviderAccountID, force: Bool) {
        polling.insert(id)
        if v.kind == .web {
            // WebKit lives on the main thread; the fetch itself is asynchronous and bounded (30 s).
            guard ProviderSettings.signedIn(v, account: id) else {
                polling.remove(id); apply(v, id: id, .status(v, .signedOut)); return
            }
            let started = Date()
            dispatchPrecondition(condition: .onQueue(.main))      // timer, wake, hover and panel all call on main
            MainActor.assumeIsolated { WebFetcher.run(v, account: id) { [weak self] e in
                guard let self = self else { return }
                self.polling.remove(id)
                guard !self.removing.contains(id), self.accounts.contains(id, for: v) else { return }
                let (s, retry) = WebParse.snapshot(v, e)
                self.lastPoll[id] = started
                if s.state == .ok {
                    self.failures[id] = 0; self.notBefore[id] = nil
                } else if s.state == .failed {
                    let n = (self.failures[id] ?? 0) + 1
                    self.failures[id] = n
                    self.notBefore[id] = Date().addingTimeInterval(Backoff.delay(failures: n, retryAfter: retry))
                }
                self.apply(v, id: id, s)
            } }
            return
        }
        let act = activity(v)
        let prev = accountSnapshots[id]                        // read on main; fetch runs on the queue
        queue.async { [weak self] in
            guard let self = self else { return }
            let s = self.fetch(v, prev: prev, force: force)
            DispatchQueue.main.async {
                self.polling.remove(id)
                self.lastPoll[id] = Date()
                if let a = act { self.lastActivity[id] = a }
                self.apply(v, id: id, s)
            }
        }
    }

    /// Runs on the serial queue.
    private func fetch(_ v: Vendor, prev: Snapshot?, force: Bool) -> Snapshot {
        switch v {
        case .claude:
            if case .missing = CLI.find("claude") { return .status(.claude, .missing) }
            if case .untrusted = CLI.find("claude") { return .status(.claude, .untrusted, "claude could be replaced by another account — not run") }
            if force || Date().timeIntervalSince(lastAccountCheck) > 30 * 60 {
                lastAccountCheck = Date()
                claudeAccount = Fetch.claudeAccount() ?? claudeAccount
            }
            if claudeAccount?.signedIn == false { return .status(.claude, .signedOut) }
            var s = Fetch.claudeFile()
            let fileAge = s?.measuredAt.map { Date().timeIntervalSince($0) } ?? .infinity
            if fileAge > 20 * 60, force || Date().timeIntervalSince(lastClaudeUsage) > 20 * 60 {
                lastClaudeUsage = Date()
                s = Fetch.claudeUsage()
            }
            guard var out = s else { return prev ?? .status(.claude, .failed, "waiting for claude") }
            out.plan = claudeAccount?.plan ?? out.plan
            return out
        case .gemini:
            return Fetch.gemini()
        case .codex:
            // Session logs are free and exact; the app-server adds the reset credits, covers idle hours and
            // tells a signed-out CLI apart.
            if case .ok = CLI.find("codex"), !force, let logs = Fetch.codexFromLogs(),
               let m = logs.measuredAt, Date().timeIntervalSince(m) < 10 * 60,
               Date().timeIntervalSince(lastCodexServer) < 30 * 60 {
                var s = logs
                s.resetCredits = prev?.resetCredits      // only the app-server reports them
                return s
            }
            lastCodexServer = Date()
            let s = Fetch.codexFromServer()
            if s.state == .failed, var logs = Fetch.codexFromLogs() { logs.resetCredits = prev?.resetCredits; return logs }
            return s
        case .grok:
            return Fetch.grok()
        case .copilot:
            return Fetch.copilot()
        case .kiro:
            return Fetch.kiro()
        case .amp:
            return Fetch.amp()
        case .grokBot, .cursor, .openRouter, .muse, .devin, .duet, .geminiApp:
            return prev ?? .status(v, .failed)       // not reached: these are fetched in schedule / derived
        }
    }

    private func apply(_ v: Vendor, id: ProviderAccountID, _ s: Snapshot) {
        guard accounts.contains(id, for: v), !removing.contains(id),
              ProviderSettings.enabled(v, account: id) || (v == .claude && ProviderSettings.enabled(.duet)) else { return }
        // "Expired" only after a good reading (kept in the cache across launches); closing the sign-in window
        // without signing in stays plain "signed out".
        accountSnapshots[id] = Store.merge(old: accountSnapshots[id], new: s, hadSession: false)
        if v == .claude, ProviderSettings.enabled(.duet) { accountSnapshots[Vendor.duet.legacyAccount] = duetSnap() }
        saveCache()
    }

    /// A new reading against the last one. Pure, so tests/web.sh can check it through `LimitBar --parse --prev`.
    /// - failed: keep the last good numbers with their own (old) time, plus the reason — never shown as fresh;
    /// - a web provider that had a session and now reads as signed out is *expired*; its last numbers are kept,
    ///   dimmed, but the bar shows "—";
    /// - plan names survive a reading that lacks one.
    static func merge(old: Snapshot?, new s: Snapshot, hadSession: Bool) -> Snapshot {
        var s = s
        if s.state == .signedOut, s.vendor.kind == .web, hadSession || old?.state == .ok || old?.state == .expired {
            s.state = .expired
            s.error = "Session expired — sign in again under Providers"
            if let o = old, hasQuota(o) {
                s.windows = o.windows; s.bar = o.bar; s.measuredAt = o.measuredAt; s.plan = o.plan; s.extras = o.extras
                s.resetCredits = o.resetCredits
                s.subscriptionRenewalAt = o.subscriptionRenewalAt
                s.promoExpiresAt = o.promoExpiresAt
            }
        }
        if s.state == .failed, var o = old, o.state == .ok || o.state == .expired, hasQuota(o) {
            o.error = "Couldn't read — showing last known values" + (s.error.map { " (\($0))" } ?? "")   // our own fixed texts
            s = o
        }
        if s.plan.isEmpty, s.state == .ok { s.plan = old?.plan ?? "" }
        return s
    }

    private static func hasQuota(_ s: Snapshot) -> Bool {
        !s.windows.isEmpty || !(s.extras ?? []).isEmpty || !(s.resetCredits ?? []).isEmpty
    }

    // MARK: cache — percentages, reset times and plan names only

    private var extraCacheFile: String { "\(Paths.cache)/state-accounts.json" }

    private func loadCache() {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        for file in [cacheFile, webCacheFile, extraCacheFile] {
            guard let data = try? Data(contentsOf: URL(fileURLWithPath: file)),
                  let cached = try? decoder.decode([String: Snapshot].self, from: data) else { continue }
            for (key, snapshot) in cached {
                guard let account = accounts.accounts(for: snapshot.vendor).first(where: { $0.id.storageKey == key }),
                      snapshot.state == .ok || (snapshot.state == .expired && Store.hasQuota(snapshot)) else { continue }
                accountSnapshots[account.id] = snapshot
            }
        }
        accountSnapshots[Vendor.duet.legacyAccount] = ProviderSettings.enabled(.duet) ? duetSnap() : nil
    }

    private func saveCache() {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        var cli: [String: Snapshot] = [:]
        var web: [String: Snapshot] = [:]
        var extras: [String: Snapshot] = [:]
        for (id, snapshot) in accountSnapshots {
            let readable = snapshot.state == .ok || (snapshot.state == .expired && Store.hasQuota(snapshot))
            if id.slot != nil {
                if readable { extras[id.storageKey] = snapshot }
            } else if snapshot.vendor.kind == .cli && snapshot.state != .disabled {
                cli[id.storageKey] = snapshot
            } else if readable {
                web[id.storageKey] = snapshot
            }
        }
        for (values, file) in [(cli, cacheFile), (web, webCacheFile), (extras, extraCacheFile)] {
            if let data = try? encoder.encode(values) { Paths.write(data, to: file) }
        }
        publish()
    }

    private var exportedQuotas: [ProviderQuota] {
        Vendor.allCases.flatMap { vendor in
            accounts.accounts(for: vendor).compactMap { account in
                let enabled = ProviderSettings.enabled(vendor, account: account.id)
                guard enabled || account.id.slot != nil else { return nil }
                let snapshot: Snapshot
                if !enabled {
                    snapshot = .status(vendor, .disabled)
                } else if let reading = accountSnapshots[account.id] {
                    snapshot = reading
                } else if vendor.kind == .web {
                    snapshot = .status(vendor, .signedOut)
                } else {
                    return nil
                }
                guard snapshot.state != .disabled || account.id.slot != nil else { return nil }
                var quota = CompanionExport.provider(snapshot)
                quota.accountSlot = account.id.slot
                quota.sharedBillingPool = account.sharedPool
                if account.id.slot != nil { quota.name = accountLabel(vendor, id: account.id) }
                return quota
            }
        }
    }

    func publish() {
        CompanionExport.publish(quotas: exportedQuotas)
    }

    // MARK: companion-to-Mac enablement & reconnect commands

    private static let handledCommandsKey = "companion.handledCommands.v1"

    /// Processes non-secret enable/disable/reconnect requests relayed from iOS via private CloudKit (`LimitBarSync`).
    func processCompanionCommands() {
        let path = CompanionExport.commandsPath
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)) else { return }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        guard let batches = try? dec.decode([ProviderCommandBatch].self, from: data) else { return }
        let now = Date()
        var handled = Set(UserDefaults.standard.stringArray(forKey: Self.handledCommandsKey) ?? [])
        let allRequests = batches
            .flatMap { $0.pruningExpired(now: now).requests }
            .sorted { $0.requestedAt < $1.requestedAt }
        var changed = false
        for req in allRequests {
            let key = req.id.uuidString
            guard !handled.contains(key) else { continue }
            handled.insert(key)
            changed = true
            let baseID = req.providerID.vendorID
            guard let vendor = Vendor(rawValue: baseID.rawValue), vendor != .duet else { continue }
            let targetAccount: ProviderAccountID = {
                if let explicit = req.accountID,
                   let match = accounts.accounts(for: vendor).first(where: { $0.id.storageKey == explicit || $0.id.slot?.uuidString.lowercased() == explicit.lowercased() }) {
                    return match.id
                }
                if let match = accounts.accounts(for: vendor).first(where: { $0.id.storageKey == req.providerID.rawValue }) {
                    return match.id
                }
                return vendor.legacyAccount
            }()
            switch req.action {
            case .enable:
                ProviderSettings.setEnabled(vendor, true, account: targetAccount)
                if vendor.kind == .web && !ProviderSettings.signedIn(vendor, account: targetAccount) {
                    accountSnapshots[targetAccount] = .status(vendor, .signedOut)
                    saveCache()
                    MainActor.assumeIsolated {
                        SignInWindow.show(vendor, account: targetAccount, label: accountLabel(vendor, id: targetAccount),
                                          autoCloseOnVerify: true) { [weak self] in
                            self?.refreshOne(vendor, account: targetAccount)
                        }
                    }
                } else {
                    settingsChanged(vendor, account: targetAccount)
                }
            case .disable:
                ProviderSettings.setEnabled(vendor, false, account: targetAccount)
                settingsChanged(vendor, account: targetAccount)
            case .reconnect:
                ProviderSettings.setEnabled(vendor, true, account: targetAccount)
                if vendor.kind == .web {
                    MainActor.assumeIsolated {
                        SignInWindow.show(vendor, account: targetAccount, label: accountLabel(vendor, id: targetAccount),
                                          autoCloseOnVerify: true) { [weak self] in
                            self?.refreshOne(vendor, account: targetAccount)
                        }
                    }
                } else {
                    refreshOne(vendor, account: targetAccount)
                }
            }
        }
        if changed {
            // Keep bounded history of handled command UUIDs so UserDefaults never grows unbounded.
            let kept = Array(handled.suffix(256))
            UserDefaults.standard.set(kept, forKey: Self.handledCommandsKey)
        }
    }
}
