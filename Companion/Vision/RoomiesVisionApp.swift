import LimitBarKit
import SwiftUI

@main
struct RoomiesVisionApp: App {
    @StateObject private var store = CompanionStore.shared
    @Environment(\.scenePhase) private var phase

    private var initialScene: String {
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        if let idx = args.firstIndex(of: "-RoomiesVisionScene"), idx + 1 < args.count {
            return args[idx + 1]
        }
        #endif
        return "main"
    }

    var body: some Scene {
        WindowGroup(id: "main") {
            Group {
                switch initialScene {
                case "hud":
                    VisionCompactHUDView()
                case "volume":
                    VisionQuotaVolumeView()
                default:
                    VisionCommandDeckView()
                }
            }
            .environmentObject(store)
            .task {
                await store.sync(reason: "vision-launch")
                await ProStore.shared.start()
            }
        }
        .windowStyle(.plain)
        .defaultSize(
            width: initialScene == "hud" ? 420 : (initialScene == "volume" ? 780 : 1160),
            height: initialScene == "hud" ? 490 : (initialScene == "volume" ? 640 : 760)
        )
        .onChange(of: phase) { _, p in
            store.isSceneActive = (p == .active)
            if p == .active {
                Task {
                    await store.sync(reason: "vision-foreground")
                    await ProStore.shared.refreshEntitlement()
                }
            }
        }

        // Dedicated pin-beside-Mac compact glass HUD
        WindowGroup(id: "ambient-hud") {
            VisionCompactHUDView()
                .environmentObject(store)
        }
        .windowStyle(.plain)
        .defaultSize(width: 400, height: 530)

        // Dedicated 3D Volumetric Quota Orb
        WindowGroup(id: "capacity-volume") {
            VisionQuotaVolumeView()
                .environmentObject(store)
        }
        .windowStyle(.volumetric)
        .defaultSize(width: 0.58, height: 0.52, depth: 0.52, in: .meters)
    }
}
