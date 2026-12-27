import LimitBarKit
import SwiftUI

@main
struct RoomiesTVApp: App {
    @StateObject private var store = CompanionStore.shared
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            TVWallboardView()
                .environmentObject(store)
                .task {
                    await store.sync(reason: "tv-launch")
                    await ProStore.shared.start()
                }
        }
        .onChange(of: phase) { _, p in
            store.isSceneActive = (p == .active)
            if p == .active {
                Task {
                    await store.sync(reason: "tv-foreground")
                    await ProStore.shared.refreshEntitlement()
                }
            }
        }
    }
}
