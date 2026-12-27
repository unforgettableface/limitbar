import LimitBarKit
import SwiftUI

@main
struct RoomiesWatchApp: App {
    @StateObject private var store = CompanionStore.shared
    @Environment(\.scenePhase) private var phase

    init() {
        #if canImport(WatchConnectivity)
        WatchSyncBridge.shared.activate()
        #endif
    }

    var body: some Scene {
        WindowGroup {
            WatchDashboardView()
                .environmentObject(store)
                .task {
                    await store.sync(reason: "watch-launch")
                    await ProStore.shared.start()
                }
        }
        .onChange(of: phase) { _, p in
            store.isSceneActive = (p == .active)
            if p == .active {
                Task {
                    await store.sync(reason: "watch-foreground")
                    await ProStore.shared.refreshEntitlement()
                }
            }
        }
    }
}
