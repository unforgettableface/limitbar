#if canImport(WatchConnectivity)
import Foundation
import LimitBarKit
import WatchConnectivity

/// Mirrors normalized quota snapshots, settings, and banked resets between the paired iPhone and Apple Watch.
/// Never carries tokens, cookies, credentials, or simulator fixture data over WatchConnectivity.
final class WatchSyncBridge: NSObject, WCSessionDelegate, @unchecked Sendable {
    static let shared = WatchSyncBridge()

    private enum Key {
        static let snapshot = "roomies.snapshot.v1"
        static let settings = "roomies.settings.v1"
        static let banked = "roomies.banked.v1"
        static let requestSync = "roomies.requestSync"
        static let updatedAt = "roomies.updatedAt"
    }

    private override init() {
        super.init()
    }

    func activate() {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        if session.delegate == nil {
            session.delegate = self
        }
        if session.activationState == .notActivated {
            session.activate()
        }
    }

    #if os(iOS)
    func push(snapshot: CompanionSnapshot, settings: CompanionSettings, bankedResetsData: Data? = nil) {
        #if DEBUG
        if ScreenshotData.isOn { return }
        #endif
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        guard session.activationState == .activated, session.isPaired, session.isWatchAppInstalled else { return }
        // Only mirror real collector data (never push sample/fixture payloads over real data).
        if let nonReal = snapshot.nonRealOrigin, !nonReal.isReal { return }
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        var payload: [String: Any] = [Key.updatedAt: Date().timeIntervalSince1970]
        if let snapData = try? enc.encode(snapshot) {
            payload[Key.snapshot] = snapData
        }
        if let settingsData = try? enc.encode(settings) {
            payload[Key.settings] = settingsData
        }
        if let bankedResetsData {
            payload[Key.banked] = bankedResetsData
        }
        try? session.updateApplicationContext(payload)
    }
    #endif

    #if os(watchOS)
    func requestPhoneRefresh() {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        guard session.activationState == .activated, session.isReachable else { return }
        session.sendMessage([Key.requestSync: true], replyHandler: nil, errorHandler: nil)
    }
    #endif

    // MARK: WCSessionDelegate

    func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        guard activationState == .activated else { return }
        #if os(watchOS)
        let ctx = session.receivedApplicationContext
        if !ctx.isEmpty {
            applyIncomingContext(ctx)
        }
        #endif
    }

    #if os(iOS)
    func sessionDidBecomeInactive(_ session: WCSession) {}
    func sessionDidDeactivate(_ session: WCSession) {
        session.activate()
    }

    func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        if message[Key.requestSync] as? Bool == true {
            Task { @MainActor in
                await CompanionStore.shared.sync(reason: "watch-request")
                WatchSyncBridge.shared.push(
                    snapshot: CompanionStore.shared.snapshot,
                    settings: CompanionStore.shared.settings,
                    bankedResetsData: UserDefaults.standard.data(forKey: BankedResetUpkeep.storageKey)
                )
            }
        }
    }
    #endif

    func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        #if os(watchOS)
        applyIncomingContext(applicationContext)
        #endif
    }

    #if os(watchOS)
    private func applyIncomingContext(_ context: [String: Any]) {
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        let snapData = context[Key.snapshot] as? Data
        let settingsData = context[Key.settings] as? Data
        let bankedData = context[Key.banked] as? Data
        let decodedSnapshot = snapData.flatMap { try? dec.decode(CompanionSnapshot.self, from: $0) }
        let decodedSettings = settingsData.flatMap { try? dec.decode(CompanionSettings.self, from: $0) }
        Task { @MainActor in
            CompanionStore.shared.applyWatchContext(
                snapshot: decodedSnapshot,
                settings: decodedSettings,
                bankedResetsData: bankedData
            )
        }
    }
    #endif
}
#endif
