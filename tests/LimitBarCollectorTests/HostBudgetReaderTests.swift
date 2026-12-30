import AppKit
import Combine
import Darwin
import Foundation
import SwiftUI
import Testing
@testable import LimitBar
import LimitBarKit

@Suite("HostBudgetReader, Scroll Preservation & Tray Stale Invalidation", .serialized)
struct HostBudgetReaderTests {
    private static func findScrollView(in view: NSView) -> NSScrollView? {
        if let sv = view as? NSScrollView { return sv }
        for sub in view.subviews {
            if let found = findScrollView(in: sub) { return found }
        }
        return nil
    }

    @Test("Counts exclusive flock slot locks strictly read-only without creating or mutating files")
    func countExclusiveSlotLocksReadOnly() throws {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("host-budget-lock-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let slot0 = dir.appendingPathComponent("slot-0.lock").path
        let slot1 = dir.appendingPathComponent("slot-1.lock").path
        FileManager.default.createFile(atPath: slot0, contents: Data())
        FileManager.default.createFile(atPath: slot1, contents: Data())

        #expect(HostBudgetReader.countLockedFilesReadOnly(in: dir.path) == 0)

        let fd0 = Darwin.open(slot0, O_RDWR)
        #expect(fd0 >= 0)
        defer { Darwin.close(fd0) }
        #expect(flock(fd0, LOCK_EX | LOCK_NB) == 0)

        #expect(HostBudgetReader.countLockedFilesReadOnly(in: dir.path) == 1)

        _ = flock(fd0, LOCK_UN)
        #expect(HostBudgetReader.countLockedFilesReadOnly(in: dir.path) == 0)
    }

    @Test("In-process Darwin fallback produces valid non-negative telemetry with zero subprocesses")
    func sampleLiveDarwinFallbackTelemetry() throws {
        let now = Date()
        let snap = HostBudgetReader.sampleLiveDarwinFallback(now: now)
        #expect(snap.schema == HostBudgetContract.schema)
        #expect(snap.version == HostBudgetContract.version)
        #expect(snap.host.ncpu >= 1)
        #expect(snap.host.internalFreeGiB > 0)
        #expect(snap.host.swapTotalGiB >= snap.host.swapUsedGiB)
        #expect(!snap.isStale(now: now))
        try snap.validateTelemetry()
    }

    @Test("Preserves NSScrollView identity and scroll position across routine and structural host-budget updates")
    @MainActor
    func preservesScrollIdentityAndOffsetDuringHostTelemetry() throws {
        let tmp = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("host-budget-scroll-\(UUID().uuidString).json")
        defer {
            unsetenv("ROOMIES_HOST_BUDGET_PATH")
            try? FileManager.default.removeItem(at: tmp)
        }

        let t0 = Date(timeIntervalSince1970: floor(Date().timeIntervalSince1970))
        let baseSnap = HostBudgetSnapshot(
            generatedAt: t0,
            tier: .normal,
            reason: "ok_normal",
            builds: HostBudgetBuilds(activeSlots: 0, allowedSlots: 2, activeTargets: 0, compilerJobs: 4, scratchTarget: .seagate),
            host: HostBudgetHost(internalFreeGiB: 88.0, seagateMounted: true, seagateFreeGiB: 245.0, swapUsedGiB: 1.2, swapTotalGiB: 2.0, load1: 2.0, ncpu: 12)
        )
        try HostBudgetCodec.encode(baseSnap).write(to: tmp)
        setenv("ROOMIES_HOST_BUDGET_PATH", tmp.path, 1)

        let suite = "local.roomies.scroll-test.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = Store(live: false)
        let usage = UsageStore()
        let ui = PanelState(defaults: defaults)
        ui.page = .providers
        ui.scrolls = false

        let host = NSHostingView(rootView: PanelView(store: store, usage: usage, ui: ui, onQuit: {}))
        let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: PanelSurface.width, height: 260),
                           styleMask: [.borderless], backing: .buffered, defer: false)
        win.contentView = host

        // Natural height when unconstrained (`!ui.scrolls`) is taller than a 260pt screen budget.
        let naturalSize = PanelLayoutPolicy.syncScrollMode(host: host, ui: ui, room: 260)
        #expect(naturalSize.height > 260)
        #expect(ui.scrolls == true)
        _ = PanelLayoutPolicy.syncScrollMode(host: host, ui: ui, room: 260)

        var layoutTriggerCount = 0
        let triggerSub = AppDelegate.panelLayoutTriggers(ui: ui, store: store, usage: usage)
            .receive(on: RunLoop.main)
            .sink { _ in
                layoutTriggerCount += 1
                _ = PanelLayoutPolicy.syncScrollMode(host: host, ui: ui, room: 260)
            }
        defer { triggerSub.cancel() }

        func settleLayout() {
            RunLoop.main.run(until: Date().addingTimeInterval(0.06))
            _ = PanelLayoutPolicy.syncScrollMode(host: host, ui: ui, room: 260)
            RunLoop.main.run(until: Date().addingTimeInterval(0.06))
            _ = PanelLayoutPolicy.syncScrollMode(host: host, ui: ui, room: 260)
            RunLoop.main.run(until: Date().addingTimeInterval(0.06))
        }
        settleLayout()
        let initialTriggers = layoutTriggerCount

        let svInitial = try #require(Self.findScrollView(in: host))
        let idInitial = ObjectIdentifier(svInitial)
        svInitial.contentView.scroll(to: NSPoint(x: 0, y: 120))
        svInitial.reflectScrolledClipView(svInitial.contentView)
        #expect(svInitial.contentView.bounds.origin.y == 120)

        // 1. Telemetry update on an irrelevant tab (`Providers`) emits 0 layout remeasurements and keeps scroll intact.
        var tick1 = baseSnap
        tick1.generatedAt = t0.addingTimeInterval(30)
        tick1.host.swapUsedGiB = 4.5
        try HostBudgetCodec.encode(tick1).write(to: tmp)
        store.refreshHostBudget(force: true)
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        host.layoutSubtreeIfNeeded()

        #expect(layoutTriggerCount == initialTriggers)
        #expect(ui.scrolls == true)
        let svAfterProvidersTick = try #require(Self.findScrollView(in: host))
        #expect(ObjectIdentifier(svAfterProvidersTick) == idInitial)
        #expect(svAfterProvidersTick.contentView.bounds.origin.y == 120)

        // 2. Switch to `Limits` with `panelHostBudget = false`: telemetry updates still emit 0 remeasurements.
        ui.page = .limits
        store.panelHostBudget = false
        settleLayout()
        let svLimits = try #require(Self.findScrollView(in: host))
        svLimits.contentView.scroll(to: NSPoint(x: 0, y: 90))
        svLimits.reflectScrolledClipView(svLimits.contentView)
        let baselineTriggers = layoutTriggerCount

        var tick2 = tick1
        tick2.generatedAt = t0.addingTimeInterval(60)
        tick2.tier = .pressured
        try HostBudgetCodec.encode(tick2).write(to: tmp)
        store.refreshHostBudget(force: true)
        RunLoop.main.run(until: Date().addingTimeInterval(0.06))
        host.needsLayout = true
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.06))
        #expect(layoutTriggerCount == baselineTriggers)
        #expect(svLimits.contentView.bounds.origin.y == 90)

        // 3. Enable `panelHostBudget = true` on `Limits`, scroll to 90pt, then send both a same-row telemetry tick
        //    and a structural MCP-row addition: `ScrollView` identity and scroll offset survive both.
        store.panelHostBudget = true
        settleLayout()
        svLimits.contentView.scroll(to: NSPoint(x: 0, y: 90))
        svLimits.reflectScrolledClipView(svLimits.contentView)
        let triggersBeforeSameRowTick = layoutTriggerCount

        var tick3 = tick2
        tick3.generatedAt = t0.addingTimeInterval(90)
        tick3.builds.activeSlots = 1
        try HostBudgetCodec.encode(tick3).write(to: tmp)
        store.refreshHostBudget(force: true)
        RunLoop.main.run(until: Date().addingTimeInterval(0.06))
        host.needsLayout = true
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.06))
        #expect(layoutTriggerCount == triggersBeforeSameRowTick)
        #expect(ObjectIdentifier(try #require(Self.findScrollView(in: host))) == idInitial)
        #expect(svLimits.contentView.bounds.origin.y == 90)

        var structuralTick = tick3
        structuralTick.generatedAt = t0.addingTimeInterval(120)
        structuralTick.mcpPool = HostBudgetMCPPool(
            totalBackends: 2,
            activeBackends: 1,
            hibernatedBackends: 1,
            pinnedBrowserBackends: 1,
            openBrowserPages: 1,
            poolFootprintMiB: 160,
            savedMiB: 161
        )
        try HostBudgetCodec.encode(structuralTick).write(to: tmp)
        store.refreshHostBudget(force: true)
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        host.layoutSubtreeIfNeeded()
        #expect(ui.scrolls == true)
        #expect(ObjectIdentifier(try #require(Self.findScrollView(in: host))) == idInitial)
        #expect(svLimits.contentView.bounds.origin.y == 90)

        // 4. When ample screen height is available, `syncScrollMode` cleanly exits scroll mode.
        _ = PanelLayoutPolicy.syncScrollMode(host: host, ui: ui, room: 2400)
        #expect(ui.scrolls == false)
    }

    @Test("Invalidates bar host-budget tray at stale threshold even with polling, providers, sort, and reset options off")
    @MainActor
    func trayInvalidatesAtStaleThresholdWithoutPollingOrResetOptions() throws {
        let tmp = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("host-budget-stale-tray-\(UUID().uuidString).json")
        defer {
            unsetenv("ROOMIES_HOST_BUDGET_PATH")
            try? FileManager.default.removeItem(at: tmp)
        }

        // Whole-second ISO-8601 timestamp so initial age is < 0.3s and crosses `staleAfter = 1.3s` within ~1.4s.
        let wholeNow = Date(timeIntervalSince1970: floor(Date().timeIntervalSince1970))
        let snap = HostBudgetSnapshot(
            generatedAt: wholeNow,
            tier: .held,
            reason: "defer_critical_swap",
            builds: HostBudgetBuilds(activeSlots: 0, allowedSlots: 0, activeTargets: 0, compilerJobs: 0, scratchTarget: .seagate),
            host: HostBudgetHost(internalFreeGiB: 80.0, seagateMounted: true, seagateFreeGiB: 240.0, swapUsedGiB: 16.5, swapTotalGiB: 18.0, load1: 8.0, ncpu: 12)
        )
        try HostBudgetCodec.encode(snap).write(to: tmp)
        setenv("ROOMIES_HOST_BUDGET_PATH", tmp.path, 1)

        let suite = "local.roomies.tray-stale-test.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let ui = PanelState(defaults: defaults)
        ui.sort = .standard
        let store = Store(live: false, hostBudgetStaleAfter: 1.3)
        store.barResetTimes = false
        store.barBankedReset = false
        store.barHostBudget = true

        #expect(
            TrayRefreshPolicy.needsPeriodicInvalidation(
                sort: ui.sort,
                barResetTimes: store.barResetTimes,
                barBankedReset: store.barBankedReset,
                barHostBudget: store.barHostBudget,
                hasHostBudget: store.hostBudget != nil
            ) == true
        )
        #expect(
            TrayRefreshPolicy.needsPeriodicInvalidation(
                sort: .standard,
                barResetTimes: false,
                barBankedReset: false,
                barHostBudget: false,
                hasHostBudget: true
            ) == false
        )

        let trayHost = NSHostingView(rootView: TrayView(store: store, ui: ui))
        trayHost.layoutSubtreeIfNeeded()
        #expect(store.hostBudget?.isStale(now: Date(), staleAfter: store.hostBudgetStaleAfter) == false)

        var invalidations = 0
        let sub = store.objectWillChange.sink { _ in
            invalidations += 1
            trayHost.layoutSubtreeIfNeeded()
        }
        defer { sub.cancel() }

        let waitUntil = wholeNow.addingTimeInterval(1.65)
        while Date() < waitUntil {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }

        #expect(store.hostBudget?.isStale(now: Date(), staleAfter: store.hostBudgetStaleAfter) == true)
        #expect(invalidations >= 1)
    }
}
