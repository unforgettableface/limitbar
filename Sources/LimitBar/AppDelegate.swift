import AppKit
import Combine
import LimitBarKit
import SwiftUI

/// Only structural changes to the Limits Host Budget card can alter panel height.
/// Routine telemetry refreshes on other tabs, while hidden, or with the same row layout
/// are ignored so panel sizing and active scroll positions stay undisturbed.
struct PanelHostBudgetLayoutKey: Equatable {
    var showsCardOnLimits: Bool
    var showsMCPRowOnLimits: Bool
    var showsGatewayRowOnLimits: Bool

    init(page: PanelState.Page, panelHostBudget: Bool, hostBudget: HostBudgetSnapshot?) {
        let visible = (page == .limits) && panelHostBudget && (hostBudget != nil)
        self.showsCardOnLimits = visible
        self.showsMCPRowOnLimits = visible && (hostBudget?.mcpHeadlineLabel != nil)
        self.showsGatewayRowOnLimits = visible && (hostBudget?.gatewayHeadlineLabel != nil)
    }
}

enum TrayRefreshPolicy {
    static func needsPeriodicInvalidation(
        sort: ProviderSort,
        barResetTimes: Bool,
        barBankedReset: Bool,
        barHostBudget: Bool,
        hasHostBudget: Bool
    ) -> Bool {
        sort != .standard || barResetTimes || barBankedReset || (barHostBudget && hasHostBudget)
    }
}

enum PanelLayoutPolicy {
    static let scrollViewportChromeOffset: CGFloat = 84

    /// Decides whether the panel's middle region must scroll to fit `room` without temporarily toggling
    /// `scrolls` off (which would reset scroll state).
    static func shouldScroll(
        currentlyScrolling: Bool,
        fittingHeight: CGFloat,
        middleHeight: CGFloat,
        room: CGFloat
    ) -> Bool {
        guard room.isFinite, room > 0 else { return false }
        if !currentlyScrolling {
            return fittingHeight > room
        }
        guard middleHeight > 0 else { return true }
        let viewportHeight = max(120, room - scrollViewportChromeOffset)
        let chromeHeight = max(0, fittingHeight - viewportHeight)
        let naturalHeight = chromeHeight + middleHeight
        return naturalHeight > room
    }

    @MainActor
    static func syncScrollMode(host: NSView, ui: PanelState, room: CGFloat) -> NSSize {
        host.needsLayout = true
        host.layoutSubtreeIfNeeded()
        let size = host.fittingSize
        guard size.height > 0 else { return size }
        if ui.maxHeight != room { ui.maxHeight = room }
        let nextScrolls = shouldScroll(
            currentlyScrolling: ui.scrolls,
            fittingHeight: size.height,
            middleHeight: ui.middleHeight,
            room: room
        )
        if ui.scrolls != nextScrolls {
            ui.scrolls = nextScrolls
        }
        return size
    }
}

/// The status item and its panel. Only a click opens the panel; a click on the item or anywhere else closes
/// it. Hovering never opens it (V13: hover-open fired when the item resized under a resting pointer, and the
/// next click then only "pinned" the already-open panel, so closing took two clicks). One non-activating
/// panel, so it never steals focus from the app you are in.
final class AppDelegate: NSResponder, NSApplicationDelegate {   // NSResponder: owns the tracking areas
    private var item: NSStatusItem!
    private var tray: PassThroughHostingView<TrayView>!
    private var panel: KeyablePanel!
    private var panelContainer: PanelContainerView!
    private var panelHost: NSHostingView<AnyView>!
    #if DEBUG
    private let fixtureStatic = CommandLine.arguments.contains("--fixture-static")
    private lazy var store = Store(live: !fixtureStatic)
    #else
    private let store = Store()
    #endif
    private let usage = UsageStore()
    private let ui = PanelState()
    private var subs = Set<AnyCancellable>()
    private var pinned = false
    private var showTimer: Timer?
    private var hideTimer: Timer?
    private var outsideClick: Any?
    private var usageTimer: Timer?
    private var overItem = false
    private var overPanel = false

    override init() { super.init() }
    required init?(coder: NSCoder) { fatalError("not used") }

    func applicationDidFinishLaunching(_ notification: Notification) {
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        guard let button = item.button else { return }
        tray = PassThroughHostingView(rootView: TrayView(store: store, ui: ui))
        tray.translatesAutoresizingMaskIntoConstraints = false
        button.addSubview(tray)
        NSLayoutConstraint.activate([tray.centerXAnchor.constraint(equalTo: button.centerXAnchor),
                                     tray.centerYAnchor.constraint(equalTo: button.centerYAnchor)])
        button.target = self
        button.action = #selector(clicked)
        button.setAccessibilityLabel("AI subscription limits")
        button.addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                              owner: self, userInfo: ["zone": "item"]))
        resizeItem()
        store.$accountSnapshots.combineLatest(store.$accounts).receive(on: RunLoop.main).sink { [weak self] _ in
            DispatchQueue.main.async {
                guard let self else { return }
                if self.ui.page != .usage {
                    self.resizePanel()
                }
                MacResetReminders.shared.sync(resets: self.store.bankedResets)
            }
        }.store(in: &subs)
        store.$manualResets.receive(on: RunLoop.main).sink { [weak self] _ in
            DispatchQueue.main.async {
                guard let self else { return }
                MacResetReminders.shared.sync(resets: self.store.bankedResets)
            }
        }.store(in: &subs)
        store.$polling.receive(on: RunLoop.main).sink { [weak self] _ in
            DispatchQueue.main.async {
                guard let self, self.ui.page != .usage else { return }
                self.resizePanel()
            }
        }.store(in: &subs)
        // Resize after SwiftUI receives a change to readings, account selection, visibility, or the shared sort.
        store.objectWillChange.merge(with: ui.$sort.dropFirst().map { _ in () })
            .receive(on: RunLoop.main).sink { [weak self] _ in
                DispatchQueue.main.async { self?.resizeItem() }
            }.store(in: &subs)
        // A time-based rank, reset countdown, or bar host-budget freshness state can change as time passes.
        Timer.publish(every: 60, tolerance: 10, on: .main, in: .common).autoconnect().sink { [weak self] _ in
            guard let self,
                  TrayRefreshPolicy.needsPeriodicInvalidation(
                      sort: self.ui.sort,
                      barResetTimes: self.store.barResetTimes,
                      barBankedReset: self.store.barBankedReset,
                      barHostBudget: self.store.barHostBudget,
                      hasHostBudget: self.store.hostBudget != nil
                  ) else { return }
            self.store.objectWillChange.send()
        }.store(in: &subs)
        // Typing needs the keyboard; the panel takes it without bringing the app forward.
        ui.$addingReset.filter { $0 != nil }.receive(on: RunLoop.main).sink { [weak self] _ in
            self?.panel.makeKey()
        }.store(in: &subs)
        // Sync native glass/clear/solid container backing when look or Reduce Transparency changes.
        ui.$look.receive(on: RunLoop.main).sink { [weak self] _ in
            DispatchQueue.main.async { self?.syncSurfaceMode() }
        }.store(in: &subs)
        NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.syncSurfaceMode()
                self?.ui.objectWillChange.send()
            }.store(in: &subs)
        NSApp.mainMenu = Self.editMenu()
        // Resize the panel when layout-affecting content changes, without disabling `ui.scrolls`
        // (preserving ScrollView identity and user scroll offset across telemetry ticks).
        Self.panelLayoutTriggers(ui: ui, store: store, usage: usage)
            .receive(on: RunLoop.main).sink { [weak self] _ in
                DispatchQueue.main.async { self?.resizePanel() }
            }.store(in: &subs)
        ui.$scrolls.dropFirst().removeDuplicates().receive(on: RunLoop.main).sink { [weak self] _ in
            DispatchQueue.main.async { self?.resizePanel() }
        }.store(in: &subs)
        ui.$page.sink { [weak self] page in
            guard let self = self, self.panel?.isVisible == true else { return }
            if page == .usage { self.usage.refresh() } else { self.usage.pause() }
        }.store(in: &subs)
        buildPanel()
        #if DEBUG
        if CommandLine.arguments.contains("--fixture-verify-resets") {
            DispatchQueue.main.async { self.runFixtureResetVerification() }
            return
        }
        if CommandLine.arguments.contains("--fixture-bench-pacing") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                self?.runFixtureBenchPacing()
            }
            return
        }
        if CommandLine.arguments.contains("--fixture-open") {
            if CommandLine.arguments.contains("--fixture-adding") { ui.addingReset = .claude }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                self?.clicked()
            }
        }
        #if DEBUG || ROOMIES_INTERNAL_TEST
        if let idx = CommandLine.arguments.firstIndex(of: "--snapshot-models-window"),
           idx + 1 < CommandLine.arguments.count {
            let outPath = CommandLine.arguments[idx + 1]
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
                guard let self else { return }
                ModelIntelligenceMacWindow.shared.snapshotPNG(limitBarStore: self.store, to: outPath)
            }
            return
        }
        if CommandLine.arguments.contains("--open-models-window") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
                guard let self else { return }
                ModelIntelligenceMacWindow.shared.show(limitBarStore: self.store)
            }
        }
        #endif
        #endif
    }

    /// Porter routes to the existing native sign-in UI only. Never change login state from the URL.
    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            guard case .reconnect(let porterVendor) = PorterRoute.parse(url),
                  let vendor = Vendor(rawValue: porterVendor.rawValue),
                  vendor.kind == .web || vendor == .duet else { continue }
            guard ProviderSettings.enabled(vendor) else { continue }
            // Do not disturb a healthy or transiently failed session; reconnect only expired/signed-out states.
            if vendor == .duet {
                guard ProviderSettings.enabled(.claude),
                      (store.promoExpired
                       || store.snaps[.duet]?.state == .expired
                       || store.snaps[.duet]?.state == .signedOut) else { continue }
            } else {
                let st = store.snapshot(vendor)?.state
                guard st == nil || st == .expired || st == .signedOut else { continue }
            }
            MainActor.assumeIsolated {
                SignInWindow.show(vendor, autoCloseOnVerify: true) { [weak self] in self?.store.refreshOne(vendor) }
            }
        }
    }

    private func resizeItem() {
        tray.layoutSubtreeIfNeeded()
        item.length = ceil(tray.fittingSize.width)
        item.button?.toolTip = nil
    }

    // MARK: panel

    private func buildPanel() {
        panel = KeyablePanel(contentRect: NSRect(x: 0, y: 0, width: PanelSurface.width, height: 400),
                             styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: true)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .popUpMenu
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        #if DEBUG
        if let i = CommandLine.arguments.firstIndex(of: "--appearance"), i + 1 < CommandLine.arguments.count {
            let mode = CommandLine.arguments[i + 1]
            panel.appearance = NSAppearance(named: mode == "light" ? .aqua : .darkAqua)
        }
        #endif

        panelHost = NSHostingView(rootView: AnyView(
            PanelView(store: store, usage: usage, ui: ui, onQuit: { NSApp.terminate(nil) })
                .background(PanelBackdrop(ui: ui))
                .overlay(PanelRim(ui: ui))
                .overlay(OptionalEdgeGlow(ui: ui))
                .clipShape(RoundedRectangle(cornerRadius: PanelSurface.cornerRadius, style: .continuous))
        ))
        panelHost.wantsLayer = true
        panelHost.layer?.backgroundColor = NSColor.clear.cgColor

        panelContainer = PanelContainerView(content: panelHost, look: effectiveLook)
        panel.contentView = panelContainer
        panelHost.addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                                 owner: self, userInfo: ["zone": "panel"]))
    }

    private var effectiveLook: PanelState.Look {
        NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency ? .solid : ui.look
    }

    private func syncSurfaceMode() {
        guard panelContainer != nil else { return }
        panelContainer.setLook(effectiveLook)
        panel.invalidateShadow()
    }

    static func panelLayoutTriggers(ui: PanelState, store: Store, usage: UsageStore) -> AnyPublisher<Void, Never> {
        let hostBudgetStructure = Publishers.CombineLatest3(ui.$page, store.$panelHostBudget, store.$hostBudget)
            .map { page, enabled, budget in
                PanelHostBudgetLayoutKey(page: page, panelHostBudget: enabled, hostBudget: budget)
            }
            .removeDuplicates()
            .dropFirst()
            .map { _ in () }
            .eraseToAnyPublisher()

        let usageCore = Publishers.CombineLatest4(ui.$page, ui.$range, usage.$summary, usage.$reading)
        let storeCore = Publishers.CombineLatest(store.$accounts, store.$accountSnapshots)
        let usageStructure = Publishers.CombineLatest(usageCore, storeCore)
            .map { usageTuple, storeTuple in
                let (page, range, summary, reading) = usageTuple
                let (accounts, accountSnapshots) = storeTuple
                return PanelUsageLayoutKey(
                    page: page,
                    range: range,
                    summary: summary,
                    reading: reading,
                    accounts: accounts,
                    accountSnapshots: accountSnapshots
                )
            }
            .removeDuplicates()
            .dropFirst()
            .map { _ in () }
            .eraseToAnyPublisher()

        return Publishers.MergeMany(
            ui.$page.dropFirst().map { _ in () }.eraseToAnyPublisher(),
            usageStructure,
            ui.$addingReset.dropFirst().map { _ in () }.eraseToAnyPublisher(),
            store.$manualResets.dropFirst().map { _ in () }.eraseToAnyPublisher(),
            ui.middleHeightDidChange.map { _ in () }.eraseToAnyPublisher(),
            hostBudgetStructure
        )
        .eraseToAnyPublisher()
    }

    /// Pre-hardening unfiltered trigger stream preserved purely for repeatable baseline-vs-candidate `fittingSize` benchmarks.
    static func baselineUnfilteredPanelLayoutTriggers(ui: PanelState, store: Store, usage: UsageStore) -> AnyPublisher<Void, Never> {
        let hostBudgetStructure = Publishers.CombineLatest3(ui.$page, store.$panelHostBudget, store.$hostBudget)
            .map { page, enabled, budget in
                PanelHostBudgetLayoutKey(page: page, panelHostBudget: enabled, hostBudget: budget)
            }
            .removeDuplicates()
            .dropFirst()
            .map { _ in () }
            .eraseToAnyPublisher()

        return Publishers.MergeMany(
            ui.$page.dropFirst().map { _ in () }.eraseToAnyPublisher(),
            ui.$range.dropFirst().map { _ in () }.eraseToAnyPublisher(),
            usage.$summary.dropFirst().map { _ in () }.eraseToAnyPublisher(),
            usage.$reading.dropFirst().removeDuplicates().map { _ in () }.eraseToAnyPublisher(),
            ui.$addingReset.dropFirst().map { _ in () }.eraseToAnyPublisher(),
            store.$manualResets.dropFirst().map { _ in () }.eraseToAnyPublisher(),
            ui.middleHeightDidChange.map { _ in () }.eraseToAnyPublisher(),
            hostBudgetStructure
        )
        .eraseToAnyPublisher()
    }

    private func resizePanel() {
        guard panel != nil, let button = item.button, let win = button.window else { return }
        let rawR = win.convertToScreen(button.convert(button.bounds, to: nil))
        guard let screen = (win.screen ?? NSScreen.main)?.visibleFrame else { return }   // no display attached
        #if DEBUG
        let r = (CommandLine.arguments.contains("--fixture-open") || CommandLine.arguments.contains("--fixture-bench-pacing"))
            ? NSRect(x: screen.maxX - 360, y: screen.maxY, width: 120, height: 39)
            : rawR
        #else
        let r = rawR
        #endif
        // Taller than the screen (many models on Usage): the middle scrolls instead, keeping ScrollView
        // mounted so telemetry updates never reset the scroll offset.
        let room = screen.height - 16
        let previousScrolls = ui.scrolls
        let size = PanelLayoutPolicy.syncScrollMode(host: panelHost, ui: ui, room: room)
        guard size.height > 0 else { return }
        if ui.scrolls != previousScrolls { return }
        let height = min(size.height, room)
        var x = r.midX - size.width / 2
        x = min(max(x, screen.minX + 8), screen.maxX - size.width - 8)
        let y = max(r.minY - height - 5, screen.minY + 4)
        panel.setFrame(NSRect(x: x, y: y, width: size.width, height: height), display: panel.isVisible)
        panel.invalidateShadow()
    }

    private func show() {
        guard !panel.isVisible else { return }
        #if DEBUG
        if !fixtureStatic { store.refresh(olderThan: 90) }
        #else
        store.refresh(olderThan: 90)      // refresh: only sources older than 90 s
        #endif
        if ui.page == .usage { usage.refresh() }   // logs are read only for someone looking at them
        usageTimer?.invalidate()
        usageTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            guard let self = self, self.panel.isVisible, self.ui.page == .usage else { return }
            self.usage.refresh()
        }
        syncSurfaceMode()
        ui.visible = true
        resizePanel()
        panel.orderFrontRegardless()
        if ui.addingReset != nil { panel.makeKey() }
        item.button?.highlight(true)
    }

    private func hide() {
        guard !pinned else { return }
        panel.orderOut(nil)
        ui.visible = false
        item.button?.highlight(false)
        usageTimer?.invalidate(); usageTimer = nil
        usage.pause()
        if let m = outsideClick { NSEvent.removeMonitor(m); outsideClick = nil }
    }

    @objc private func clicked() {
        showTimer?.invalidate()
        if MenuPanelPolicy.click(panelVisible: panel.isVisible) == .close {
            pinned = false
            hide()
        } else {
            pinned = true
            show()
            item.button?.highlight(true)
            #if DEBUG
            if CommandLine.arguments.contains("--fixture-open") { return }
            #endif
            outsideClick = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
                guard let self = self else { return }
                self.pinned = false
                self.hide()
            }
        }
    }

    // MARK: hover

    override func mouseEntered(with event: NSEvent) {
        let zone = (event.trackingArea?.userInfo?["zone"] as? String) ?? ""
        if zone == "item" { overItem = true } else { overPanel = true }
        hideTimer?.invalidate()
        if MenuPanelPolicy.opensOnHover && zone == "item" && !panel.isVisible {
            showTimer?.invalidate()
            showTimer = Timer.scheduledTimer(withTimeInterval: 0.15, repeats: false) { [weak self] _ in self?.show() }
        }
    }

    override func mouseExited(with event: NSEvent) {
        let zone = (event.trackingArea?.userInfo?["zone"] as? String) ?? ""
        if zone == "item" { overItem = false; showTimer?.invalidate() } else { overPanel = false }
        guard !pinned else { return }
        hideTimer?.invalidate()
        hideTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: false) { [weak self] _ in
            guard let self = self, !self.overItem, !self.overPanel,
                  self.panel.childWindows?.isEmpty ?? true else { return }
            self.hide()
        }
    }
}

private extension AppDelegate {
    /// Never shown (the app has no menu bar of its own), but it is what makes Paste, Copy and Select All work
    /// in the panel's text field.
    static func editMenu() -> NSMenu {
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        let main = NSMenu(), item = NSMenuItem()
        item.submenu = edit
        main.addItem(item)
        return main
    }

    #if DEBUG
    /// End-to-end live verification of ResetPhrase parsing, manual resets store, Use/decrement,
    /// and CompanionExport outbox JSON contract on an isolated fixture cache.
    func runFixtureResetVerification() {
        func fail(_ msg: String) -> Never {
            FileHandle.standardError.write(Data("FAIL: \(msg)\n".utf8))
            exit(1)
        }
        guard case .success(let p1) = ResetPhrase.parse("2 resets, tomorrow at 5pm"), p1.count == 2, !p1.assumedEndOfDay else {
            fail("ResetPhrase failed to parse '2 resets, tomorrow at 5pm'")
        }
        guard case .success(let p2) = ResetPhrase.parse("tomorrow"), p2.count == 1, p2.assumedEndOfDay else {
            fail("ResetPhrase failed to parse 'tomorrow' end-of-day")
        }
        guard case .failure(.alreadyPassed) = ResetPhrase.parse("yesterday at 5pm") else {
            fail("ResetPhrase failed to reject past phrase")
        }
        let reset = BankedReset(provider: Vendor.claude.name, count: p1.count, date: p1.date, includesTime: true, timeZone: .current)
        store.addReset(reset)
        guard let added = store.bankedResets.first(where: { $0.provider == Vendor.claude.name && $0.count == 2 }) else {
            fail("store.bankedResets missing Claude x2 after addReset")
        }
        func readClaudeBankedCount() -> Int? {
            guard let data = try? Data(contentsOf: URL(fileURLWithPath: CompanionExport.outboxPath)),
                  let env = try? QuotaCodec.decode(data),
                  let claude = env.providers.first(where: { $0.id == .claude }) else { return nil }
            return claude.bankedResets?.count ?? 0
        }
        guard readClaudeBankedCount() == 2 else {
            fail("outbox.v1.json claude.bankedResets count was \(String(describing: readClaudeBankedCount())), expected 2")
        }
        store.useReset(added.id)
        guard store.manualResets.first(where: { $0.id == added.id })?.count == 1 else {
            fail("useReset did not decrement count from 2 to 1")
        }
        guard readClaudeBankedCount() == 1 else {
            fail("outbox.v1.json claude.bankedResets count was \(String(describing: readClaudeBankedCount())), expected 1")
        }
        store.useReset(added.id)
        guard store.manualResets.isEmpty else {
            fail("second useReset did not remove final reset")
        }
        guard readClaudeBankedCount() == 0 else {
            fail("outbox.v1.json claude.bankedResets count was \(String(describing: readClaudeBankedCount())), expected 0")
        }
        print("PASS: live-resets-and-outbox (parsed 2-reset + end-of-day, synced 2->1->0 via QuotaEnvelope v1)")
        exit(0)
    }

    /// Physical Mac benchmark for open-panel ProMotion frame pacing and closed-panel idle proof.
    /// Compiled out of Release builds.
    func runFixtureBenchPacing() {
        func processCPUSeconds() -> Double {
            var ru = rusage()
            getrusage(RUSAGE_SELF, &ru)
            let user = Double(ru.ru_utime.tv_sec) + Double(ru.ru_utime.tv_usec) / 1_000_000.0
            let sys = Double(ru.ru_stime.tv_sec) + Double(ru.ru_stime.tv_usec) / 1_000_000.0
            return user + sys
        }

        let probe = PanelPacingProbe.shared
        probe.reset()
        probe.recording = true
        ui.look = .glass
        ui.edgeGlow = true
        pinned = true
        show()

        let openDuration: Double = 3.0
        let openStartWall = CACurrentMediaTime()
        let openStartCPU = processCPUSeconds()

        DispatchQueue.main.asyncAfter(deadline: .now() + openDuration) { [weak self] in
            guard let self else { return }
            let openWall = CACurrentMediaTime() - openStartWall
            let openCPU = max(0, processCPUSeconds() - openStartCPU)
            let openCPUPct = (openCPU / max(0.001, openWall)) * 100.0
            let stamps = probe.openTimestamps
            let deltasMs: [Double] = stamps.count >= 2
                ? zip(stamps, stamps.dropFirst()).map { ($1 - $0) * 1000.0 }
                : []
            let sorted = deltasMs.sorted()
            let meanMs = deltasMs.isEmpty ? 0 : deltasMs.reduce(0, +) / Double(deltasMs.count)
            let p95Ms = sorted.isEmpty ? 0 : sorted[min(sorted.count - 1, Int(Double(sorted.count - 1) * 0.95))]
            let maxMs = sorted.last ?? 0
            let span = (stamps.count >= 2) ? max(0.001, stamps.last! - stamps.first!) : openWall
            let fps = stamps.count >= 2 ? Double(stamps.count - 1) / span : 0
            let displayMaxFPS = self.panel.screen?.maximumFramesPerSecond ?? NSScreen.main?.maximumFramesPerSecond ?? 0

            // Close the panel while keeping edgeGlow enabled to prove closed-panel work drops to zero.
            self.pinned = false
            self.hide()

            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                probe.closedFrames = 0
                let closedDuration: Double = 4.0
                let closedStartWall = CACurrentMediaTime()
                let closedStartCPU = processCPUSeconds()

                DispatchQueue.main.asyncAfter(deadline: .now() + closedDuration) {
                    probe.recording = false
                    let closedWall = CACurrentMediaTime() - closedStartWall
                    let closedCPU = max(0, processCPUSeconds() - closedStartCPU)
                    let closedCPUPct = (closedCPU / max(0.001, closedWall)) * 100.0
                    let summary = String(
                        format: "{\"display_max_fps\":%d,\"open_frames\":%d,\"open_fps\":%.1f,\"mean_delta_ms\":%.2f,\"p95_delta_ms\":%.2f,\"max_delta_ms\":%.2f,\"open_cpu_pct\":%.2f,\"closed_frames\":%d,\"closed_cpu_pct\":%.2f}",
                        displayMaxFPS, stamps.count, fps, meanMs, p95Ms, maxMs, openCPUPct, probe.closedFrames, closedCPUPct
                    )
                    print("PACING_BENCH=\(summary)")
                    fflush(stdout)
                    exit(0)
                }
            }
        }
    }
    #endif
}

/// A borderless panel refuses the keyboard by default; the reset form needs it.
private final class KeyablePanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

/// Hosts the SwiftUI panel inside a single unified native Liquid Glass view (macOS 26+: .clear or .regular)
/// or popover NSVisualEffectView (macOS 14–15), switching cleanly to a pure clipped container in Solid mode.
private final class PanelContainerView: NSView {
    private let content: NSView
    private var glassBacking: NSView?
    private var currentLook: PanelState.Look

    init(content: NSView, look: PanelState.Look) {
        self.content = content
        self.currentLook = look
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = PanelSurface.cornerRadius
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        layer?.backgroundColor = NSColor.clear.cgColor

        if #available(macOS 26.0, *) {
            let g = NSGlassEffectView()
            g.style = look == .clear ? .clear : .regular
            g.cornerRadius = PanelSurface.cornerRadius
            g.translatesAutoresizingMaskIntoConstraints = false
            glassBacking = g
        } else {
            let fx = NSVisualEffectView()
            fx.material = look == .clear ? .hudWindow : .popover
            fx.blendingMode = .behindWindow
            fx.state = .active
            fx.alphaValue = look == .clear ? 0.55 : 1.0
            fx.wantsLayer = true
            fx.layer?.cornerRadius = PanelSurface.cornerRadius
            fx.layer?.cornerCurve = .continuous
            fx.layer?.masksToBounds = true
            fx.translatesAutoresizingMaskIntoConstraints = false
            glassBacking = fx
        }

        if let glass = glassBacking {
            addSubview(glass)
            Self.pin(glass, to: self)
        }
        content.translatesAutoresizingMaskIntoConstraints = false
        attachContent(look: look)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func setLook(_ look: PanelState.Look) {
        guard look != currentLook else { return }
        currentLook = look
        attachContent(look: look)
    }

    private func attachContent(look: PanelState.Look) {
        let solid = look == .solid
        if #available(macOS 26.0, *), let g = glassBacking as? NSGlassEffectView {
            g.isHidden = solid
            if solid {
                if g.contentView === content { g.contentView = nil }
                if content.superview !== self {
                    addSubview(content)
                    Self.pin(content, to: self)
                }
            } else {
                g.style = look == .clear ? .clear : .regular
                if content.superview === self { content.removeFromSuperview() }
                if g.contentView !== content {
                    g.contentView = content
                }
            }
        } else {
            if let fx = glassBacking as? NSVisualEffectView {
                fx.isHidden = solid
                if !solid {
                    fx.material = look == .clear ? .hudWindow : .popover
                    fx.alphaValue = look == .clear ? 0.55 : 1.0
                }
            }
            if content.superview !== self {
                addSubview(content)
                Self.pin(content, to: self)
            }
        }
    }

    private static func pin(_ child: NSView, to parent: NSView) {
        NSLayoutConstraint.activate([
            child.leadingAnchor.constraint(equalTo: parent.leadingAnchor),
            child.trailingAnchor.constraint(equalTo: parent.trailingAnchor),
            child.topAnchor.constraint(equalTo: parent.topAnchor),
            child.bottomAnchor.constraint(equalTo: parent.bottomAnchor),
        ])
    }
}

/// The tray's SwiftUI view must not swallow clicks meant for the status bar button underneath it.
final class PassThroughHostingView<Content: View>: NSHostingView<Content> {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
