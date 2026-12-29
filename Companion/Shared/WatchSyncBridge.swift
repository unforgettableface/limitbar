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
    private func buildPayload(snapshot: CompanionSnapshot, settings: CompanionSettings, bankedResetsData: Data?) -> [String: Any]? {
        #if DEBUG
        if ScreenshotData.isOn { return nil }
        #endif
        // Only mirror real collector data (never push sample/fixture payloads over real data).
        if let nonReal = snapshot.nonRealOrigin, !nonReal.isReal { return nil }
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
        return payload
    }

    func push(snapshot: CompanionSnapshot, settings: CompanionSettings, bankedResetsData: Data? = nil) {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        guard session.activationState == .activated, session.isPaired, session.isWatchAppInstalled else { return }
        guard let payload = buildPayload(snapshot: snapshot, settings: settings, bankedResetsData: bankedResetsData) else { return }
        try? session.updateApplicationContext(payload)
    }

    @MainActor
    private func pushCurrentStoreState() {
        push(
            snapshot: CompanionStore.shared.snapshot,
            settings: CompanionStore.shared.settings,
            bankedResetsData: UserDefaults.standard.data(forKey: BankedResetUpkeep.storageKey)
        )
    }
    #endif

    #if os(watchOS)
    func requestPhoneRefresh() {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        guard session.activationState == .activated, session.isReachable else { return }
        session.sendMessage([Key.requestSync: true], replyHandler: { [weak self] reply in
            if !reply.isEmpty {
                self?.applyIncomingContext(reply)
            }
        }, errorHandler: nil)
    }
    #endif

    // MARK: WCSessionDelegate

    func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        guard activationState == .activated else { return }
        #if os(iOS)
        Task { @MainActor in
            self.pushCurrentStoreState()
        }
        #elseif os(watchOS)
        let ctx = session.receivedApplicationContext
        if !ctx.isEmpty {
            applyIncomingContext(ctx)
        }
        if session.isReachable {
            requestPhoneRefresh()
        }
        #endif
    }

    #if os(iOS)
    func sessionDidBecomeInactive(_ session: WCSession) {}
    func sessionDidDeactivate(_ session: WCSession) {
        session.activate()
    }

    func sessionWatchStateDidChange(_ session: WCSession) {
        guard session.activationState == .activated, session.isPaired, session.isWatchAppInstalled else { return }
        Task { @MainActor in
            self.pushCurrentStoreState()
        }
    }

    func sessionReachabilityDidChange(_ session: WCSession) {
        guard session.activationState == .activated, session.isReachable else { return }
        Task { @MainActor in
            self.pushCurrentStoreState()
        }
    }

    func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        if message[Key.requestSync] as? Bool == true {
            Task { @MainActor in
                await CompanionStore.shared.sync(reason: "watch-request")
                self.pushCurrentStoreState()
            }
        }
    }

    func session(_ session: WCSession, didReceiveMessage message: [String: Any], replyHandler: @escaping ([String: Any]) -> Void) {
        guard message[Key.requestSync] as? Bool == true else {
            replyHandler([:])
            return
        }
        nonisolated(unsafe) let reply = replyHandler
        Task { @MainActor in
            await CompanionStore.shared.sync(reason: "watch-request")
            let banked = UserDefaults.standard.data(forKey: BankedResetUpkeep.storageKey)
            let payload = self.buildPayload(snapshot: CompanionStore.shared.snapshot,
                                            settings: CompanionStore.shared.settings,
                                            bankedResetsData: banked) ?? [:]
            if !payload.isEmpty {
                try? WCSession.default.updateApplicationContext(payload)
            }
            reply(payload)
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
