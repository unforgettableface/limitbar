import AppKit
import Combine
import LimitBarKit
import SwiftUI

/// The status item and its panel. Only a click opens the panel; a click on the item or anywhere else closes
/// it. Hovering never opens it (V13: hover-open fired when the item resized under a resting pointer, and the
/// next click then only "pinned" the already-open panel, so closing took two clicks). One non-activating
/// panel, so it never steals focus from the app you are in.
final class AppDelegate: NSResponder, NSApplicationDelegate {   // NSResponder: owns the tracking areas
    private var item: NSStatusItem!
    private var tray: PassThroughHostingView<TrayView>!
    private var panel: GlowPanel!
    private var panelHost: NSHostingView<AnyView>!
    private let store = Store()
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
        tray = PassThroughHostingView(rootView: TrayView(store: store))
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
        store.$snaps.receive(on: RunLoop.main).sink { [weak self] _ in
            DispatchQueue.main.async { self?.resizeItem(); self?.resizePanel() }
        }.store(in: &subs)
        store.$busy.receive(on: RunLoop.main).sink { [weak self] _ in
            DispatchQueue.main.async { self?.resizePanel() }
        }.store(in: &subs)
        store.$barResetTimes.combineLatest(store.$barBankedReset).dropFirst().receive(on: RunLoop.main).sink { [weak self] _ in
            DispatchQueue.main.async { self?.resizeItem() }
        }.store(in: &subs)
        // Countdowns in the menu bar move on their own, and can change its width.
        Timer.publish(every: 60, tolerance: 10, on: .main, in: .common).autoconnect().sink { [weak self] _ in
            guard let self = self, self.store.barResetTimes || self.store.barBankedReset else { return }
            self.store.objectWillChange.send()
            DispatchQueue.main.async { self.resizeItem() }
        }.store(in: &subs)
        // Typing needs the keyboard; the panel takes it without bringing the app forward.
        ui.$addingReset.filter { $0 != nil }.receive(on: RunLoop.main).sink { [weak self] _ in
            self?.panel.makeKey()
        }.store(in: &subs)
        NSApp.mainMenu = Self.editMenu()
        // The Usage page changes the panel's height: on every switch and whenever new totals arrive. Each
        // change measures the natural height again (scrolling off) before deciding whether it must scroll.
        Publishers.MergeMany(ui.$page.map { _ in () }.eraseToAnyPublisher(), ui.$range.map { _ in () }.eraseToAnyPublisher(),
                             usage.$summary.map { _ in () }.eraseToAnyPublisher(), usage.$reading.map { _ in () }.eraseToAnyPublisher(),
                             ui.$addingReset.map { _ in () }.eraseToAnyPublisher(), store.$manualResets.map { _ in () }.eraseToAnyPublisher())
            .receive(on: RunLoop.main).sink { [weak self] _ in
                DispatchQueue.main.async { self?.ui.scrolls = false; DispatchQueue.main.async { self?.resizePanel() } }
            }.store(in: &subs)
        ui.$scrolls.dropFirst().filter { $0 }.receive(on: RunLoop.main).sink { [weak self] _ in
            DispatchQueue.main.async { self?.resizePanel() }
        }.store(in: &subs)
        ui.$page.sink { [weak self] page in
            guard let self = self, self.panel?.isVisible == true else { return }
            if page == .usage { self.usage.refresh() } else { self.usage.pause() }
        }.store(in: &subs)
        buildPanel()
    }

    private func resizeItem() {
        tray.layoutSubtreeIfNeeded()
        item.length = ceil(tray.fittingSize.width)
        item.button?.toolTip = nil
    }

    // MARK: panel

    private func buildPanel() {
        panel = GlowPanel(contentRect: NSRect(x: 0, y: 0, width: 344, height: 400),
                        styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: true)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false           // drawn by PanelRoot: a window shadow would outline the glow instead
        panel.level = .popUpMenu
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false

        panelHost = NSHostingView(rootView: AnyView(PanelView(store: store, usage: usage, ui: ui, onQuit: { NSApp.terminate(nil) })
            .background(PanelBackdrop(ui: ui))
            .clipShape(RoundedRectangle(cornerRadius: PanelGlow.cornerRadius, style: .continuous))))
        panel.contentView = PanelRoot(content: panelHost, rim: Self.rim(), glow: PassThroughHostingView(rootView: PanelGlow(ui: ui)))
        panelHost.addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                          owner: self, userInfo: ["zone": "panel"]))
    }

    private func resizePanel() {
        guard panel != nil else { return }
        panelHost.layoutSubtreeIfNeeded()
        let size = panelHost.fittingSize
        guard size.height > 0, let button = item.button, let win = button.window else { return }
        let r = win.convertToScreen(button.convert(button.bounds, to: nil))
        guard let screen = (win.screen ?? NSScreen.main)?.visibleFrame else { return }   // no display attached
        // Taller than the screen (many models on Usage): the middle scrolls instead. The natural height is
        // measured without scrolling; the flag change re-renders and calls this again.
        let room = screen.height - 16
        if ui.maxHeight != room { ui.maxHeight = room }
        if !ui.scrolls, size.height > room { ui.scrolls = true; return }
        let height = min(size.height, room)
        var x = r.midX - size.width / 2
        x = min(max(x, screen.minX + 8), screen.maxX - size.width - 8)
        let y = max(r.minY - height - 5, screen.minY + 4)
        panel.setFrame(NSRect(x: x, y: y, width: size.width, height: height).insetBy(dx: -PanelGlow.margin, dy: -PanelGlow.margin),
                       display: panel.isVisible)
    }

    private func show() {
        guard !panel.isVisible else { return }
        store.refresh(olderThan: 90)      // hover refresh: only sources older than 90 s
        if ui.page == .usage { usage.refresh() }   // logs are read only for someone looking at them
        usageTimer?.invalidate()
        usageTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            guard let self = self, self.panel.isVisible, self.ui.page == .usage else { return }
            self.usage.refresh()
        }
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
            guard let self = self, !self.overItem, !self.overPanel else { return }
            self.hide()
        }
    }
}

private extension AppDelegate {
    /// Real Liquid Glass for the pane's edge, where it bends the window behind (macOS 26 and later). PanelRoot cuts out
    /// the middle, which would otherwise blur the view.
    static func rim() -> NSView? {
        guard #available(macOS 26.0, *) else { return nil }
        let g = NSGlassEffectView()
        g.style = .clear
        g.cornerRadius = PanelGlow.cornerRadius
        return g
    }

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
}

/// A borderless panel refuses the keyboard by default; the reset form needs it.
private final class GlowPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

/// The panel with its shadow underneath and the glowing border on top, inset so the halo has room.
private final class PanelRoot: NSView {
    private let shade = NSView()
    private let rim = NSView()
    private static let bevel: CGFloat = 11

    init(content: NSView, rim glass: NSView?, glow: NSView) {
        super.init(frame: .zero)
        rim.wantsLayer = true
        if let glass {
            glass.autoresizingMask = [.width, .height]
            rim.addSubview(glass)
        }
        shade.wantsLayer = true
        shade.layer?.shadowColor = NSColor.black.cgColor
        shade.layer?.shadowOpacity = 0.3
        shade.layer?.shadowRadius = 10
        shade.layer?.shadowOffset = CGSize(width: 0, height: -3)
        for (v, inset) in [(shade, PanelGlow.margin), (rim, PanelGlow.margin), (content, PanelGlow.margin), (glow, 0)] {
            v.translatesAutoresizingMaskIntoConstraints = false
            addSubview(v)
            NSLayoutConstraint.activate([v.leadingAnchor.constraint(equalTo: leadingAnchor, constant: inset),
                                         v.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -inset),
                                         v.topAnchor.constraint(equalTo: topAnchor, constant: inset),
                                         v.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -inset)])
        }
    }
    required init?(coder: NSCoder) { fatalError("not used") }

    override func layout() {
        super.layout()
        let panel = CGPath(roundedRect: shade.bounds, cornerWidth: PanelGlow.cornerRadius, cornerHeight: PanelGlow.cornerRadius, transform: nil)
        shade.layer?.shadowPath = panel
        // Only outside the panel: a shadow under clear glass turns it grey.
        let outside = CGMutablePath()
        outside.addRect(shade.bounds.insetBy(dx: -PanelGlow.margin, dy: -PanelGlow.margin))
        outside.addPath(panel)
        let mask = CAShapeLayer()
        mask.path = outside
        mask.fillRule = .evenOdd
        shade.layer?.mask = mask

        let band = CGMutablePath()
        band.addPath(panel)
        let inner = PanelGlow.cornerRadius - Self.bevel / 2
        band.addPath(CGPath(roundedRect: rim.bounds.insetBy(dx: Self.bevel, dy: Self.bevel), cornerWidth: inner, cornerHeight: inner, transform: nil))
        let cut = CAShapeLayer()
        cut.path = band
        cut.fillRule = .evenOdd
        rim.layer?.mask = cut
    }
}

/// The tray's SwiftUI view must not swallow clicks meant for the status bar button underneath it.
final class PassThroughHostingView<Content: View>: NSHostingView<Content> {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
