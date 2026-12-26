import BackgroundTasks
import Combine
import Foundation
import LimitBarCloud
import LimitBarKit
import UIKit
import WidgetKit

/// The phone's single source of truth. Pulls envelopes from the user's private CloudKit database, folds them
/// into the App Group state file that the widgets read, and asks WidgetKit to redraw. Never contacts a provider.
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

    private let files = CompanionConfig.files
    private lazy var cloud = CloudQuotaSync(containerID: CompanionConfig.cloudContainer)
    private var tickTimer: AnyCancellable?
    private var syncAgain = false
    private let tokenKey = "cloud.changeToken"
    private let pacingKey = "local.resetPacing.v1"

    private init() {
        snapshot = files.loadState()
        settings = files.loadSettings()
        #if DEBUG
        if ScreenshotData.isOn {           // in memory only: nothing below runs, nothing is saved or synced
            snapshot = ScreenshotData.snapshot()
            settings.debugTier = .pro
            settings.selection = ProviderSelection()
            RoomTracking.shared.refresh(snapshot.readings)   // or "Live" has no rings to show
            return
        }
        #endif
        if let data = UserDefaults.standard.data(forKey: pacingKey),
           let prior = try? JSONDecoder().decode(ResetPacing.self, from: data) { resetPacing = prior }
        quotaHistory = QuotaHistoryMirror.load()
        recordResetPacing(in: snapshot.readings)
        recordQuotaHistory(in: snapshot.readings)
        RoomTracking.shared.refresh(snapshot.readings)
        #if DEBUG
        importDebugEnvelope()
        #endif
        // Once a minute while visible: ages and countdowns move on their own, and a fetch covers a silent push
        // that iOS throttled or dropped.
        tickTimer = Timer.publish(every: 60, on: .main, in: .common).autoconnect().sink { [weak self] t in
            self?.now = t
            guard UIApplication.shared.applicationState == .active else { return }
            Task { @MainActor in await self?.sync(reason: "timer") }
        }
    }

    #if DEBUG
    /// Development only: `LB_IMPORT_ENVELOPE=/path/outbox.v1.json` (simulator shares the Mac's file system) ingests
    /// an envelope exactly as a CloudKit fetch would, to exercise the UI and widgets without iCloud.
    private func importDebugEnvelope() {
        guard let path = ProcessInfo.processInfo.environment["LB_IMPORT_ENVELOPE"],
              let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
              let e = try? QuotaCodec.decode(data) else { return }
        QuotaMerge.ingest(e, receivedAt: Date(), into: &snapshot)
        try? files.saveState(snapshot)
        WidgetCenter.shared.reloadAllTimelines()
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
            if changed { BankedResetUpkeep.run(snapshot.readings) }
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

    // MARK: settings

    @discardableResult
    func toggleTracked(_ id: ProviderID) -> ProviderSelection.ToggleResult {
        let r = settings.selection.toggle(id, available: readings, tier: tier)
        saveSettings()
        return r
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
        WidgetCenter.shared.reloadAllTimelines()
    }

    private func persist(reloadWidgets: Bool) {
        try? files.saveState(snapshot)
        RoomTracking.shared.refresh(readings)
        if reloadWidgets { WidgetCenter.shared.reloadAllTimelines() }
    }

    // MARK: background refresh (best effort; iOS decides when)

    static func scheduleBackgroundRefresh() {
        let req = BGAppRefreshTaskRequest(identifier: refreshTaskID)
        req.earliestBeginDate = Date().addingTimeInterval(20 * 60)
        try? BGTaskScheduler.shared.submit(req)
    }
}
