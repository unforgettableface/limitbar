import AppKit
import Combine
import Foundation
import LimitBarKit

/// Keeps one Snapshot per vendor fresh at the lowest cost:
/// - one CLI at a time on a serial queue, hard 20–40 s deadlines, whole process group killed;
/// - a source is re-polled only when its own activity files moved since the last poll (or its reset time
///   passed), plus a slow safety interval; hovering refreshes anything older than 90 s;
/// - Claude reads the opt-in statusline file for free and runs `claude -p /usage` at most every 20 min
///   when that file is missing or stale;
/// - paused while the Mac sleeps, refreshed on wake; last good values cached on disk, never shown as 0.
final class Store: ObservableObject {
    @Published private(set) var snaps: [Vendor: Snapshot] = [:]
    @Published private(set) var busy: Set<Vendor> = []
    /// Menu bar options (Providers page): time until each shown limit resets, and until the next banked reset expires.
    @Published var barResetTimes = UserDefaults.standard.bool(forKey: "bar.resetTimes") {
        didSet { UserDefaults.standard.set(barResetTimes, forKey: "bar.resetTimes") }
    }
    @Published var barBankedReset = UserDefaults.standard.bool(forKey: "bar.bankedReset") {
        didSet { UserDefaults.standard.set(barBankedReset, forKey: "bar.bankedReset") }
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
        CompanionExport.publish(snaps)
    }

    /// Banked resets the enabled providers report plus the typed-in ones, soonest first.
    var bankedResets: [BankedReset] {
        let quotas = Vendor.allCases.filter { ProviderSettings.enabled($0) }.compactMap { snaps[$0] }.map(CompanionExport.provider)
        let reported = BankedReset.reported(by: quotas)
        return BankedReset.active(BankedReset.unreported(manualResets, reported: reported) + reported, at: Date())
    }

    private let queue = DispatchQueue(label: "limitbar.fetch", qos: .utility)
    private var timer: Timer?
    private var asleep = false
    private var lastPoll: [Vendor: Date] = [:]
    private var lastActivity: [Vendor: Date] = [:]
    private var lastClaudeUsage = Date.distantPast
    private var lastAccountCheck = Date.distantPast
    private var lastCodexServer = Date.distantPast
    private var claudeAccount: (signedIn: Bool, plan: String)?
    /// Web providers: failures in a row and the earliest next try (backoff, Retry-After).
    private var failures: [Vendor: Int] = [:]
    private var notBefore: [Vendor: Date] = [:]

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
        let c = snaps[.claude].flatMap { $0.state == .disabled ? nil : $0 }   // Duet's source even when Claude's row is off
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
            WebFetcher.run(.duet, script: WebScripts.duetPromo, args: ["org0": org ?? ""],
                           anchor: org == nil ? URL(string: "https://claude.ai/new") : nil, timeout: 45) { [weak self] e in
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
                if ProviderSettings.enabled(.duet) { self.snaps[.duet] = self.duetSnap() }
                self.saveCache()
            }
        }
    }

    static var duetPromo: DuetPromo? {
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
        Vendor.allCases.filter { v in
            guard ProviderSettings.enabled(v) else { return false }
            guard let s = snaps[v] else { return true }
            return s.state != .missing && s.state != .disabled
        }
    }
    /// Vendors the menu bar shows: the panel's, minus those switched off for the bar.
    var inBar: [Vendor] { installed.filter { ProviderSettings.inBar($0) } }

    /// Settings changed (Providers page): re-publish so the bar and panel redraw, fetch what was turned on.
    func settingsChanged(_ v: Vendor) {
        if v == .claude {
            if ProviderSettings.enabled(.claude) {
                if snaps[.claude]?.state == .disabled { snaps[.claude] = nil }
                if ProviderSettings.duetPromoActive() {
                    if snaps[.duet]?.state == .disabled { snaps[.duet] = nil }
                    snaps[.duet] = duetSnap()
                    pollPromo(force: true)
                } else {
                    snaps[.duet] = nil
                }
                refreshOne(.claude)
            } else {
                snaps[.claude] = .status(.claude, .disabled)
                snaps[.duet] = .status(.duet, .disabled)
            }
            objectWillChange.send()
            saveCache()
            return
        }
        if ProviderSettings.enabled(v) {
            if snaps[v]?.state == .disabled { snaps[v] = nil }
            if v == .duet { snaps[.duet] = duetSnap() } else { refreshOne(v) }
        } else {
            snaps[v] = .status(v, .disabled)
        }
        objectWillChange.send()
        saveCache()
    }

    /// Explicit refresh of one provider (after sign-in), still subject to backoff.
    func refreshOne(_ v: Vendor) {
        if v == .duet {                       // after a claude.ai sign-in: read the promo now
            promoExpired = false; promoNotBefore = .distantPast; promoFailures = 0; promoStatus = nil; promoLast = .distantPast
            snaps[.duet] = duetSnap(); pollPromo(force: true); return
        }
        if v.kind == .web { notBefore[v] = nil; failures[v] = 0 }
        if !busy.contains(v) { schedule(v, force: true) }
    }

    /// Sign-out: the provider's private web store is deleted; the last reading is dropped.
    func signOut(_ v: Vendor) {
        MainActor.assumeIsolated {          // called from the panel, on the main thread
            SignInWindow.signOut(v) { [weak self] in
                guard let self = self else { return }
                if v == .duet {
                    try? FileManager.default.removeItem(atPath: Store.promoFile); ProviderSettings.duetOrg = nil
                    self.promoStatus = nil; self.snaps[.duet] = self.duetSnap(); self.saveCache(); return
                }
                self.snaps[v] = .status(v, .signedOut)
                self.failures[v] = 0; self.notBefore[v] = nil
                self.saveCache()
            }
        }
    }

    /// `live: false` only loads the cached readings: no CLI runs, no timers (debug panel renders).
    init(live: Bool = true) {
        #if DEBUG
        if !CommandLine.arguments.contains("--fixture-static") {
            ProviderSettings.migrateUnifiedClaudeIfNeeded()
        }
        #else
        ProviderSettings.migrateUnifiedClaudeIfNeeded()
        #endif
        loadCache()
        guard live else { return }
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
        // If Duet's promotion retired while the Mac stayed awake, drop its bar and clear it from the iPhone outbox live.
        if !ProviderSettings.duetPromoActive(), snaps[.duet] != nil {
            snaps[.duet] = nil
            saveCache()
        }
        processCompanionCommands()
        CompanionExport.publish(snaps)          // heartbeat: re-written at most every 10 min when unchanged
        for v in Vendor.allCases where v.kind != .shared && shouldPoll(v, force: force, olderThan: olderThan) {
            schedule(v, force: force)
        }
        pollPromo(force: force)
    }

    private func shouldPoll(_ v: Vendor, force: Bool, olderThan: TimeInterval?) -> Bool {
        // Claude is read for Duet too (same plan pool), even with Claude's own row switched off.
        let wanted = ProviderSettings.enabled(v) || (v == .claude && ProviderSettings.enabled(.duet))
        if busy.contains(v) || !wanted { return false }
        let last = lastPoll[v] ?? .distantPast
        let age = Date().timeIntervalSince(last)
        if v.kind == .web {
            // Never signed in here: nothing to ask. Backoff and a minimum gap apply even to Refresh.
            guard ProviderSettings.signedIn(v) else { return snaps[v] == nil }
            if snaps[v]?.state == .expired, !force { return false }    // only a new sign-in can help
            if let nb = notBefore[v], nb > Date() { return false }
            if age < webMinGap { return false }
            if force { return true }
            if let o = olderThan { return age > max(o, 10 * 60) }
            if let s = snaps[v], s.windows.contains(where: { $0.resetPassed }) { return true }
            return age > idleInterval[v]!
        }
        if force { return true }
        if let s = snaps[v], s.state == .missing || s.state == .untrusted { return age > missingInterval }
        if v == .claude { return age > 30 }      // the file read is free; the expensive part is gated inside
        if let o = olderThan { return age > o }
        if let s = snaps[v], s.windows.contains(where: { $0.resetPassed }) { return age > 60 }
        let act = activity(v)
        if let a = act, a > (lastActivity[v] ?? .distantPast), age > busyInterval[v]! { return true }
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

    private func schedule(_ v: Vendor, force: Bool) {
        busy.insert(v)
        if v.kind == .web {
            // WebKit lives on the main thread; the fetch itself is asynchronous and bounded (30 s).
            guard ProviderSettings.signedIn(v) else {
                busy.remove(v); apply(v, .status(v, .signedOut)); return
            }
            let started = Date()
            dispatchPrecondition(condition: .onQueue(.main))      // timer, wake, hover and panel all call on main
            MainActor.assumeIsolated { WebFetcher.run(v) { [weak self] e in
                guard let self = self else { return }
                let (s, retry) = WebParse.snapshot(v, e)
                self.busy.remove(v)
                self.lastPoll[v] = started
                if s.state == .ok {
                    self.failures[v] = 0; self.notBefore[v] = nil
                } else if s.state == .failed {
                    let n = (self.failures[v] ?? 0) + 1
                    self.failures[v] = n
                    self.notBefore[v] = Date().addingTimeInterval(Backoff.delay(failures: n, retryAfter: retry))
                }
                self.apply(v, s)
            } }
            return
        }
        let act = activity(v)
        let prev = snaps[v]                        // read on main; fetch runs on the queue
        queue.async { [weak self] in
            guard let self = self else { return }
            let s = self.fetch(v, prev: prev, force: force)
            DispatchQueue.main.async {
                self.busy.remove(v)
                self.lastPoll[v] = Date()
                if let a = act { self.lastActivity[v] = a }
                self.apply(v, s)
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

    private func apply(_ v: Vendor, _ s: Snapshot) {
        // "Expired" only after a good reading (kept in the cache across launches); closing the sign-in window
        // without signing in stays plain "signed out".
        snaps[v] = Store.merge(old: snaps[v], new: s, hadSession: false)
        if v == .claude, ProviderSettings.enabled(.duet) { snaps[.duet] = duetSnap() }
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
            if let o = old, !o.windows.isEmpty {
                s.windows = o.windows; s.bar = o.bar; s.measuredAt = o.measuredAt; s.plan = o.plan; s.extras = o.extras
            }
        }
        if s.state == .failed, var o = old, o.state == .ok || o.state == .expired, !o.windows.isEmpty {
            o.error = "Couldn't read — showing last known values" + (s.error.map { " (\($0))" } ?? "")   // our own fixed texts
            s = o
        }
        if s.plan.isEmpty, s.state == .ok { s.plan = old?.plan ?? "" }
        return s
    }

    // MARK: cache — percentages, reset times and plan names only

    private func loadCache() {
        for file in [cacheFile, webCacheFile] {
        guard let d = try? Data(contentsOf: URL(fileURLWithPath: file)) else { continue }
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        if let s = try? dec.decode([String: Snapshot].self, from: d) {
            for (k, v) in s {
                guard let vendor = Vendor(rawValue: k), ProviderSettings.enabled(vendor) else { continue }
                if v.state == .ok || (v.state == .expired && !v.windows.isEmpty) { snaps[vendor] = v }
            }
        }
        }
        // Re-derive Duet so a cached promo window never outlives the promotion.
        if ProviderSettings.enabled(.duet) { snaps[.duet] = duetSnap() } else { snaps[.duet] = nil }
    }

    private func saveCache() {
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601
        // Only readings worth showing again: never an error-only snapshot. No raw response is ever kept.
        // Enabled web providers without a session yet keep their explicit `signedOut` status in `state-web.json`
        // so the companion app immediately shows why no numbers are present.
        let keep = snaps.filter {
            $0.value.state == .ok
            || ($0.value.state == .expired && !$0.value.windows.isEmpty)
            || ($0.key.kind == .web && ProviderSettings.enabled($0.key) && ($0.value.state == .signedOut || $0.value.state == .expired))
            || $0.key.kind == .cli
        }
        let cli = Dictionary(uniqueKeysWithValues: keep.filter { $0.key.kind == .cli && $0.value.state != .disabled }.map { ($0.key.rawValue, $0.value) })
        let web = Dictionary(uniqueKeysWithValues: keep.filter { $0.key.kind != .cli && $0.value.state != .disabled }.map { ($0.key.rawValue, $0.value) })
        if let d = try? enc.encode(cli) { Paths.write(d, to: cacheFile) }
        if let d = try? enc.encode(web) { Paths.write(d, to: webCacheFile) }
        CompanionExport.publish(snaps)          // iPhone companion outbox (no-op when unchanged)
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
            guard let vendor = Vendor(rawValue: req.providerID.rawValue), vendor != .duet else { continue }
            switch req.action {
            case .enable:
                ProviderSettings.setEnabled(vendor, true)
                if vendor.kind == .web && !ProviderSettings.signedIn(vendor) {
                    snaps[vendor] = .status(vendor, .signedOut)
                    saveCache()
                    MainActor.assumeIsolated {
                        SignInWindow.show(vendor, autoCloseOnVerify: true) { [weak self] in self?.refreshOne(vendor) }
                    }
                } else {
                    settingsChanged(vendor)
                }
            case .disable:
                ProviderSettings.setEnabled(vendor, false)
                settingsChanged(vendor)
            case .reconnect:
                ProviderSettings.setEnabled(vendor, true)
                if vendor.kind == .web {
                    MainActor.assumeIsolated {
                        SignInWindow.show(vendor, autoCloseOnVerify: true) { [weak self] in self?.refreshOne(vendor) }
                    }
                } else {
                    refreshOne(vendor)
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
