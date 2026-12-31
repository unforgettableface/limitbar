#if os(iOS)
import BackgroundTasks
#endif
import Combine
import Foundation
import LimitBarCloud
import LimitBarKit
#if canImport(WidgetKit)
import WidgetKit
#endif

/// Single source of truth for Roomies companion apps (iPhone, iPhone Duo, iPad, Apple Watch, Vision Pro, Apple TV).
/// Pulls normalized v1 envelopes from the user's private CloudKit database (or WatchConnectivity mirror on watchOS),
/// folds them into the App Group state file that widgets read, and asks WidgetKit to redraw. Never contacts a provider.
@MainActor
final class CompanionStore: ObservableObject {
    static let shared = CompanionStore()
    static let refreshTaskID = (Bundle.main.bundleIdentifier ?? "limitbar.companion") + ".refresh"

    @Published private(set) var snapshot: CompanionSnapshot
    @Published private(set) var settings: CompanionSettings
    @Published private(set) var syncing = false
    @Published private(set) var cloudIssue: String?
    @Published private(set) var lastErrorKind: SyncErrorKind = .none
    @Published private(set) var lastRejectedReasons: [String] = []
    @Published private(set) var lastZoneNotFound = false
    @Published var now = Date()
    @Published private(set) var resetPacing = ResetPacing()
    @Published private(set) var quotaHistory = QuotaHistoryStore()
    @Published var isSceneActive = true
    @Published private(set) var pendingProviderActions: [ProviderID: ProviderActionKind] = [:]
    @Published private(set) var providerActionIssue: String?

    private let files = CompanionConfig.files
    private lazy var cloud = CloudQuotaSync(containerID: CompanionConfig.cloudContainer)
    private var tickTimer: AnyCancellable?
    private var syncAgain = false
    private let tokenKey = "cloud.changeToken"
    private let pacingKey = "local.resetPacing.v1"
    private let commandDeviceKey = "companion.commandDeviceID.v1"
    private let pendingCommandsKey = "companion.pendingCommands.v1"
    private var pendingCommandRequests: [ProviderActionRequest] = []

    private init() {
        snapshot = files.loadState()
        settings = files.loadSettings()
        #if DEBUG
        if ScreenshotData.isOn {           // in memory only: nothing below runs, nothing is saved or synced
            snapshot = ScreenshotData.snapshot()
            settings.debugTier = .pro
            settings.selection = ProviderSelection()
            #if os(iOS)
            RoomTracking.shared.refresh(ClaudeDuetMerge.apply(snapshot.accountReadings, now: now))
            #endif
            return
        }
        #endif
        if let data = UserDefaults.standard.data(forKey: pacingKey),
           let prior = try? JSONDecoder().decode(ResetPacing.self, from: data) { resetPacing = prior }
        loadPendingCommands()
        quotaHistory = QuotaHistoryMirror.load()
        recordResetPacing(in: snapshot.readings)
        recordQuotaHistory(in: snapshot.readings)
        #if os(iOS)
        RoomTracking.shared.refresh(ClaudeDuetMerge.apply(snapshot.accountReadings, now: now),
                                    macIsSilent: macIsSilent && snapshot.hasRealData)
        #endif
        #if DEBUG
        importDebugEnvelope()
        #endif
        // Once a minute while visible: ages and countdowns move on their own, and a fetch covers a silent push
        // that the system throttled or dropped.
        tickTimer = Timer.publish(every: 60, on: .main, in: .common).autoconnect().sink { [weak self] t in
            guard let self else { return }
            self.now = t
            guard self.isSceneActive else { return }
            Task { @MainActor in await self.sync(reason: "timer") }
        }
    }

    #if DEBUG
    /// Development only: `LB_IMPORT_ENVELOPE=/path/outbox.v1.json` ingests an envelope exactly as a CloudKit fetch
    /// would, to exercise the UI and widgets without iCloud.
    private func importDebugEnvelope() {
        guard let path = ProcessInfo.processInfo.environment["LB_IMPORT_ENVELOPE"],
              let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
              let e = try? QuotaCodec.decode(data) else { return }
        QuotaMerge.ingest(e, receivedAt: Date(), into: &snapshot)
        try? files.saveState(snapshot)
        #if canImport(WidgetKit)
        WidgetCenter.shared.reloadAllTimelines()
        #endif
    }
    #endif

    // MARK: derived

    /// One Claude card: Claude Duet's reading is folded into Claude's (see `ClaudeDuetMerge`).
    var readings: [ProviderReading] { ClaudeDuetMerge.apply(snapshot.readings, now: now) }
    /// Banked resets the providers report through the Mac (Codex), whether or not that provider is tracked here.
    var reportedResets: [BankedReset] { BankedReset.reported(by: snapshot.readings.map(\.quota)) }
    var tier: CompanionTier { LocalEntitlements(settings: settings).tier }
    var tracked: [ProviderID] { ClaudeDuetMerge.tracked(settings.selection.tracked(available: readings, tier: tier)) }
    var trackedReadings: [ProviderReading] { tracked.compactMap { id in readings.first { $0.id == id } } }
    var lockedReadings: [ProviderReading] { readings.filter { !tracked.contains($0.id) } }
    /// Known Roomies providers not yet exported by the user's Mac (so iOS can discover & enable Grok, Grok Bot, etc.).
    var availableCatalogProviders: [ProviderCatalogEntry] {
        let syncedIDs = Set(snapshot.accountReadings.map { $0.id.vendorID })
        return ProviderCatalogEntry.all.filter { !syncedIDs.contains($0.id) }
    }
    /// Fixture-safe readings for AmbientIntelligence surfaces (simulator fixtures explicitly tagged `.fixture`).
    var intelligenceReadings: [ProviderReading] {
        #if DEBUG
        if ScreenshotData.isOn {
            return trackedReadings.map { r in
                var copy = r
                copy.origin = .fixture
                return copy
            }
        }
        #endif
        return trackedReadings
    }
    /// Non-nil when displaying non-real sample or simulator fixture data.
    var activeNonRealOrigin: DataOrigin? {
        #if DEBUG
        if ScreenshotData.isOn { return .fixture }
        #endif
        return snapshot.nonRealOrigin
    }
    /// Something the dashboard should say even in its minimal look: demo data, a silent Mac, an iCloud problem,
    /// clock skew, environment mismatch, or schema/decode issue.
    var needsAttention: Bool {
        let v = diagnosticReceipt.verdict
        return snapshot.nonRealOrigin != nil
            || (macIsSilent && snapshot.hasRealData)
            || cloudIssue != nil
            || v == .clockSkew
            || v == .environmentMismatch
            || v == .schemaOrDecodeProblem
    }
    var macIsSilent: Bool { FreshnessPolicy.standard.macIsSilent(lastGeneratedAt: snapshot.latestGeneratedAt, now: now) }

    /// Redacted diagnostic receipt classifying sync health without exposing device names, IDs, or credentials.
    var diagnosticReceipt: SyncDiagnosticReceipt {
        SyncDiagnosticReceipt.diagnoseCompanion(
            snapshot: snapshot,
            now: now,
            cloudEnvironment: CompanionConfig.cloudEnvironment,
            appVersion: CompanionConfig.appVersion,
            syncErrorKind: lastErrorKind,
            rejectedReasons: lastRejectedReasons,
            zoneMissing: lastZoneNotFound
        )
    }

    /// Demo banked resets displayed only under `-RoomiesScreenshots` so Watch/Vision/TV/iPad/Duo captures stay populated
    /// without persisting synthetic rows.
    func fixtureBankedResetsIfEnabled(at referenceDate: Date? = nil) -> [BankedReset] {
        #if DEBUG
        if ScreenshotData.isOn {
            let ref = referenceDate ?? now
            return [
                BankedReset(provider: "Codex", count: 1, date: ref.addingTimeInterval(22 * 3600), includesTime: true, timeZone: .current),
                BankedReset(provider: "Claude", count: 2, date: ref.addingTimeInterval(4 * 86_400), includesTime: false, timeZone: .current),
            ]
        }
        #endif
        return []
    }

    // MARK: sync

    /// Pull changes from CloudKit. Safe to call often: CloudKit returns only what changed since the last token.
    func sync(reason: String = "manual") async {
        #if DEBUG
        if ScreenshotData.isOn { return }
        #endif
        #if DEBUG && targetEnvironment(simulator)
        // Standalone UI tests do not need an iCloud account or CloudKit entitlements.
        if ProcessInfo.processInfo.arguments.contains("-RoomiesOfflineUITest") { return }
        #endif
        #if os(watchOS) && canImport(WatchConnectivity)
        WatchSyncBridge.shared.requestPhoneRefresh()
        #endif
        // A request during a fetch (say, a push for a newer publish) runs once more afterwards.
        guard !syncing else { syncAgain = true; return }
        syncing = true
        defer { syncing = false; now = Date() }
        repeat {
            syncAgain = false
            await syncOnce()
        } while syncAgain && !Task.isCancelled
    }

    private func syncOnce() async {
        snapshot.lastSyncAttempt = Date()
        if let issue = await cloud.accountIssue() {
            lastErrorKind = issue.errorKind
            cloudIssue = issue.description
            snapshot.lastSyncError = issue.description
            persist(reloadWidgets: false)
            return
        }
        do {
            let token = UserDefaults.standard.data(forKey: tokenKey)
            var result = try await cloud.fetchChanges(since: token)
            // A token with no stored state (fresh install, state file wiped): read everything again.
            if token != nil, snapshot.envelopes.allSatisfy({ !$0.envelope.origin.isReal }), result.envelopes.isEmpty {
                result = try await cloud.fetchChanges(since: nil)
            }
            var changed = false
            for e in result.envelopes.sorted(by: { $0.generatedAt < $1.generatedAt })
                where QuotaMerge.ingest(e, receivedAt: Date(), into: &snapshot) == .accepted {
                recordResetPacing(in: snapshot.readings)
                recordQuotaHistory(in: snapshot.readings)
                changed = true
            }
            if let t = result.newToken { UserDefaults.standard.set(t, forKey: tokenKey) }
            lastZoneNotFound = result.zoneNotFound
            lastRejectedReasons = result.rejected
            lastErrorKind = result.rejected.isEmpty ? .none : .schemaOrDecode
            cloudIssue = result.rejected.first.map { "Some data was skipped: \($0)" }
            snapshot.lastSyncSuccess = Date()
            snapshot.lastSyncError = cloudIssue
            persist(reloadWidgets: changed)
            if changed {
                reconcilePendingCommandsWithReadings()
                BankedResetUpkeep.run(snapshot.readings)
            }
            do {
                try await cloud.ensureSubscription()
            } catch {
                let subIssue = CloudSyncIssue(error)
                if subIssue.errorKind == .environmentMismatch || subIssue.errorKind == .schemaOrDecode {
                    lastErrorKind = subIssue.errorKind
                    cloudIssue = subIssue.description
                    snapshot.lastSyncError = subIssue.description
                    persist(reloadWidgets: false)
                }
            }
        } catch {
            let issue = CloudSyncIssue(error)
            lastErrorKind = issue.errorKind
            cloudIssue = issue.description
            snapshot.lastSyncError = issue.description
            persist(reloadWidgets: false)
        }
    }

    #if os(watchOS)
    /// Folds an incoming WatchConnectivity application context pushed by the paired iPhone.
    /// Real collector envelopes always take priority over sample/fixture payloads via `QuotaMerge`.
    func applyWatchContext(snapshot incoming: CompanionSnapshot?, settings incomingSettings: CompanionSettings?, bankedResetsData: Data?) {
        #if DEBUG
        if ScreenshotData.isOn { return }
        #endif
        var changed = false
        if let incoming {
            for stored in incoming.envelopes.sorted(by: { $0.envelope.generatedAt < $1.envelope.generatedAt }) {
                if QuotaMerge.ingest(stored.envelope, receivedAt: stored.receivedAt, into: &snapshot) == .accepted {
                    changed = true
                }
            }
            if let s = incoming.lastSyncSuccess { snapshot.lastSyncSuccess = s }
        }
        if let incomingSettings {
            settings = incomingSettings
            try? files.saveSettings(settings)
            changed = true
        }
        if let bankedResetsData {
            UserDefaults.standard.set(bankedResetsData, forKey: BankedResetUpkeep.storageKey)
            BankedResetUpkeep.run(snapshot.readings)
            changed = true
        }
        if changed {
            recordResetPacing(in: snapshot.readings)
            recordQuotaHistory(in: snapshot.readings)
            persist(reloadWidgets: true)
        }
    }
    #endif

    // MARK: settings

    @discardableResult
    func toggleTracked(_ id: ProviderID) -> ProviderSelection.ToggleResult {
        let r = settings.selection.toggle(id, available: readings, tier: tier)
        saveSettings()
        return r
    }

    // MARK: companion-to-Mac provider enablement & reconnect

    private var commandDeviceID: String {
        if let existing = UserDefaults.standard.string(forKey: commandDeviceKey), UUID(uuidString: existing) != nil {
            return existing
        }
        let fresh = UUID().uuidString
        UserDefaults.standard.set(fresh, forKey: commandDeviceKey)
        return fresh
    }

    private func loadPendingCommands() {
        guard let data = UserDefaults.standard.data(forKey: pendingCommandsKey) else { return }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        if let list = try? dec.decode([ProviderActionRequest].self, from: data) {
            let now = Date()
            pendingCommandRequests = list.filter { now.timeIntervalSince($0.requestedAt) <= ProviderCommandBatch.maxAge }
            rebuildPendingActionMap()
        }
    }

    private func savePendingCommands() {
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        if let data = try? enc.encode(pendingCommandRequests) {
            UserDefaults.standard.set(data, forKey: pendingCommandsKey)
        }
        rebuildPendingActionMap()
    }

    private func rebuildPendingActionMap() {
        var map: [ProviderID: ProviderActionKind] = [:]
        for req in pendingCommandRequests {
            map[req.providerID] = req.action
        }
        pendingProviderActions = map
    }

    private func reconcilePendingCommandsWithReadings() {
        let syncedByID = Dictionary(uniqueKeysWithValues: readings.map { ($0.id, $0) })
        var autoTrackIDs: [ProviderID] = []
        let before = pendingCommandRequests.count
        pendingCommandRequests.removeAll { req in
            guard let reading = syncedByID[req.providerID] else { return false }
            switch req.action {
            case .enable:
                autoTrackIDs.append(req.providerID)
                return true
            case .reconnect:
                return reading.quota.status == .ok && (reading.quota.measuredAt ?? reading.generatedAt) >= req.requestedAt
            case .disable:
                return false
            }
        }
        for id in autoTrackIDs where !tracked.contains(id) {
            _ = settings.selection.toggle(id, available: readings, tier: tier)
            saveSettings()
        }
        if pendingCommandRequests.count != before {
            savePendingCommands()
        }
    }

    /// Queues a non-secret enable, disable, or reconnect command for the Mac via private CloudKit (`LimitBarCommands`).
    func requestProviderAction(_ id: ProviderID, action: ProviderActionKind, accountID: String? = nil) async {
        providerActionIssue = nil
        // Catalog-only providers have no session to reconnect, even on an older publisher.
        if action == .reconnect, ProviderCatalogEntry.entry(for: id.vendorID)?.kind == .accountFree {
            return
        }
        let req = ProviderActionRequest(providerID: id, accountID: accountID, action: action, requestedAt: Date(), deviceName: "iPhone")
        pendingCommandRequests.removeAll { $0.providerID == id }
        pendingCommandRequests.append(req)
        savePendingCommands()
        #if DEBUG
        if ScreenshotData.isOn || ProcessInfo.processInfo.arguments.contains("-RoomiesOfflineUITest") { return }
        #endif
        let batch = ProviderCommandBatch(deviceID: commandDeviceID, updatedAt: Date(), requests: pendingCommandRequests)
        do {
            try await cloud.publishCommands(batch)
        } catch {
            providerActionIssue = CloudSyncIssue(error).description
        }
    }

    func setShowSampleData(_ on: Bool) {
        settings.showSampleData = on
        if on { QuotaMerge.ingest(SampleData.envelope(), receivedAt: Date(), into: &snapshot) }
        else { QuotaMerge.removeNonReal(from: &snapshot) }
        saveSettings()
        persist(reloadWidgets: true)
    }

    /// Called by ProStore after every StoreKit entitlement check.
    func setStoreEntitled(_ on: Bool) {
        guard settings.storeEntitled != on else { return }
        settings.storeEntitled = on
        saveSettings()
    }

    func setDebugTier(_ t: CompanionTier?) {
        settings.debugTier = t
        saveSettings()
    }

    /// Forget everything synced (the Mac's next publish restores it).
    func resetLocalData() {
        snapshot = .empty
        lastErrorKind = .none
        lastRejectedReasons = []
        lastZoneNotFound = false
        UserDefaults.standard.removeObject(forKey: tokenKey)
        UserDefaults.standard.removeObject(forKey: pacingKey)
        resetPacing = ResetPacing()
        quotaHistory = QuotaHistoryStore()
        QuotaHistoryMirror.save(quotaHistory)
        persist(reloadWidgets: true)
    }

    func resetEstimate(for reset: BankedReset) -> ResetPacing.Estimate? {
        guard !macIsSilent, cloudIssue == nil, let reading = snapshot.reading(.codex) else { return nil }
        return resetPacing.estimate(for: reset, current: reading, now: now)
    }

    private func recordResetPacing(in readings: [ProviderReading]) {
        guard let reading = readings.first(where: { $0.id == .codex }) else { return }
        var updated = resetPacing
        guard updated.record(reading, now: Date()), let data = try? JSONEncoder().encode(updated) else { return }
        resetPacing = updated
        UserDefaults.standard.set(data, forKey: pacingKey)
    }

    private func recordQuotaHistory(in readings: [ProviderReading]) {
        var updated = quotaHistory
        guard updated.record(readings: readings, now: Date()) else { return }
        quotaHistory = updated
        QuotaHistoryMirror.save(updated)
    }

    private func saveSettings() {
        try? files.saveSettings(settings)
        #if os(iOS) && canImport(WatchConnectivity)
        WatchSyncBridge.shared.push(
            snapshot: snapshot,
            settings: settings,
            bankedResetsData: UserDefaults.standard.data(forKey: BankedResetUpkeep.storageKey)
        )
        #endif
        #if canImport(WidgetKit)
        WidgetCenter.shared.reloadAllTimelines()
        #endif
    }

    private func persist(reloadWidgets: Bool) {
        try? files.saveState(snapshot)
        #if os(iOS)
        RoomTracking.shared.refresh(ClaudeDuetMerge.apply(snapshot.accountReadings, now: now),
                                    macIsSilent: macIsSilent && snapshot.hasRealData)
        #if canImport(WatchConnectivity)
        WatchSyncBridge.shared.push(
            snapshot: snapshot,
            settings: settings,
            bankedResetsData: UserDefaults.standard.data(forKey: BankedResetUpkeep.storageKey)
        )
        #endif
        #endif
        #if canImport(WidgetKit)
        if reloadWidgets { WidgetCenter.shared.reloadAllTimelines() }
        #endif
    }

    // MARK: background refresh (best effort; iOS decides when)

    #if os(iOS)
    static func scheduleBackgroundRefresh() {
        let req = BGAppRefreshTaskRequest(identifier: refreshTaskID)
        req.earliestBeginDate = Date().addingTimeInterval(20 * 60)
        try? BGTaskScheduler.shared.submit(req)
    }
    #endif
}

/// Keeps the banked list tidy across all companion platforms: passed resets stay under Expired for a week, then are deleted.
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
        if let full = try? enc.encode(all(manual: kept, readings: readings)) {
            BankedResetMirror.save(full)
            #if os(iOS) && canImport(WatchConnectivity)
            WatchSyncBridge.shared.push(
                snapshot: CompanionStore.shared.snapshot,
                settings: CompanionStore.shared.settings,
                bankedResetsData: data
            )
            #endif
        }
    }

    private static func tidy(_ data: Data, now: Date) -> Data {
        var list = (try? JSONDecoder().decode([BankedReset].self, from: data)) ?? []
        let before = list
        list.removeAll { $0.provider.hasPrefix("Test ") }                       // early test entries
        list.removeAll { now.timeIntervalSince($0.expiryBoundary) > 7 * 86_400 }
        #if os(iOS)
        if !UserDefaults.standard.bool(forKey: seedKey) {
            UserDefaults.standard.set(true, forKey: seedKey)
            list = BankedReset.merging(seed(), into: list)
        }
        #endif
        guard list != before else { return data }
        return (try? JSONEncoder().encode(list)) ?? data
    }

    #if os(iOS)
    /// Initial owner banked reset entries recorded Dec 11, 2026.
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
    #endif
}
