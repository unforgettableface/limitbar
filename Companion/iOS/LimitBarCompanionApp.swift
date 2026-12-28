import BackgroundTasks
import SwiftUI
import UIKit

final class CompanionAppDelegate: NSObject, UIApplicationDelegate {
    func application(_ app: UIApplication, didFinishLaunchingWithOptions _: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        // CloudKit's silent push (database subscription) when a Mac publishes. Needs no user permission.
        app.registerForRemoteNotifications()
        #if canImport(WatchConnectivity)
        WatchSyncBridge.shared.activate()
        #endif
        BGTaskScheduler.shared.register(forTaskWithIdentifier: CompanionStore.refreshTaskID, using: nil) { task in
            CompanionStore.scheduleBackgroundRefresh()
            let work = Task { @MainActor in
                await CompanionStore.shared.sync(reason: "background")
                task.setTaskCompleted(success: true)
            }
            task.expirationHandler = { work.cancel() }
        }
        return true
    }

    func application(_: UIApplication, didReceiveRemoteNotification _: [AnyHashable: Any],
                     fetchCompletionHandler done: @escaping (UIBackgroundFetchResult) -> Void) {
        Task { @MainActor in
            let before = CompanionStore.shared.snapshot
            await CompanionStore.shared.sync(reason: "push")
            done(CompanionStore.shared.snapshot == before ? .noData : .newData)
        }
    }
}

@main
struct LimitBarCompanionApp: App {
    @UIApplicationDelegateAdaptor(CompanionAppDelegate.self) private var appDelegate
    @StateObject private var store = CompanionStore.shared
    @Environment(\.scenePhase) private var phase

    private var isUnitTesting: Bool {
        #if DEBUG
        return NSClassFromString("XCTestCase") != nil
        #else
        return false
        #endif
    }

    var body: some Scene {
        WindowGroup {
            AdaptiveRootView()
                .environmentObject(store)
                .task {
                    #if DEBUG
                    if ScreenshotData.isOn { return }
                    #endif
                    if !isUnitTesting { await store.sync(reason: "launch") }
                }
                .task {
                    #if DEBUG
                    if ScreenshotData.isOn { return }
                    #endif
                    if !isUnitTesting { await ProStore.shared.start() }
                }
        }
        .onChange(of: phase) { _, p in
            store.isSceneActive = (p == .active)
            guard !isUnitTesting else { return }
            if p == .active {
                Task { await store.sync(reason: "foreground") }
                Task { await ProStore.shared.refreshEntitlement() }
            }
            if p == .background { CompanionStore.scheduleBackgroundRefresh() }
        }
    }
}
