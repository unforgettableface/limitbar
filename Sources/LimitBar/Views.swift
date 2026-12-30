import AppKit
import Combine
import LimitBarKit
import ServiceManagement
import SwiftUI


enum Marks {
    private static var cache: [String: NSImage] = [:]

    static func image(_ v: Vendor) -> NSImage {
        if let i = cache[v.mark] { return i }
        let img: NSImage
        if v.mark.hasPrefix("sf:") {
            img = NSImage(systemSymbolName: String(v.mark.dropFirst(3)), accessibilityDescription: v.name) ?? NSImage()
        } else {
            let url = Bundle.main.resourceURL?.appendingPathComponent("marks/\(v.mark).svg")
            img = url.flatMap { NSImage(contentsOf: $0) } ?? NSImage()
        }
        img.size = NSSize(width: 16, height: 16)
        img.isTemplate = v.markIsTemplate
        cache[v.mark] = img
        return img
    }

    /// Menu-bar icon: pre-tints Claude/Duet in vivid Claude orange as a non-template image so
    /// NSStatusBarButton never coerces it to monochrome under vibrancy.
    static func menuBarImage(_ v: Vendor) -> NSImage {
        guard v == .claude || v == .duet else { return image(v) }
        let key = "menubar-\(v.mark)"
        if let i = cache[key] { return i }
        let base = image(v)
        let size = NSSize(width: 16, height: 16)
        let tint = NSColor(srgbRed: 0xD9 / 255.0, green: 0x77 / 255.0, blue: 0x57 / 255.0, alpha: 1.0)
        let colored = NSImage(size: size, flipped: false) { rect in
            base.draw(in: rect)
            tint.set()
            rect.fill(using: .sourceAtop)
            return true
        }
        colored.isTemplate = false
        cache[key] = colored
        return colored
    }
}

extension Color {
    static let claude = Color(red: 0xD9 / 255, green: 0x77 / 255, blue: 0x57 / 255)
    static let codex = Color(red: 0x45 / 255, green: 0xA8 / 255, blue: 0x82 / 255)
    static let grokBar = Color(red: 0xEB / 255, green: 0xEB / 255, blue: 0xF0 / 255)
    static let hot = Color(nsColor: .systemRed)
    static let geminiGradient = LinearGradient(colors: [Color(red: 0x3D / 255, green: 0x8B / 255, blue: 1),
                                                       Color(red: 0xB0 / 255, green: 0x6B / 255, blue: 0xDB / 255)],
                                              startPoint: .leading, endPoint: .trailing)
}

private let staleAfter: TimeInterval = 45 * 60

private func isStale(_ s: Snapshot?) -> Bool {
    guard let m = s?.measuredAt else { return true }
    return Date().timeIntervalSince(m) > staleAfter
}

// MARK: - Tray: mark + % used, no "%" sign, red ≥ 90, "!"

struct TrayView: View {
    @ObservedObject var store: Store
    @ObservedObject var ui: PanelState

    var body: some View {
        let queue = store.providerQueue
        let now = Date()
        let ordered = queue.orderedVendors(sort: ui.sort, now: now)
        let barVendors = queue.menuBarVendors(in: ordered, sort: ui.sort, now: now) { v in
            ProviderSettings.inBar(v, account: store.accounts.selected(for: v))
        }
        HStack(spacing: 8) {
            ForEach(barVendors, id: \.self) { v in
                let s = queue.snapshot(for: v)
                let barImg = Marks.menuBarImage(v)
                HStack(spacing: 3) {
                    Image(nsImage: barImg).renderingMode(barImg.isTemplate ? .template : .original).resizable()
                        .interpolation(.high).frame(width: 13, height: 13)
                        .accessibilityLabel(v.name)
                    digit(s)
                    if store.barResetTimes, let left = resetText(s) {
                        Text(left).font(.system(size: 10).monospacedDigit()).foregroundStyle(.secondary)
                            .accessibilityLabel("resets in \(left)")
                    }
                }
                .accessibilityIdentifier("tray-vendor-\(v.rawValue)")
            }
            if store.barBankedReset, let b = store.bankedResets.first,
               let left = CompactCountdown.text(to: b.expiryBoundary, now: Date()) {
                HStack(spacing: 2) {
                    Image(systemName: "clock.arrow.circlepath").font(.system(size: 10, weight: .semibold))
                    Text(left).font(.system(size: 12, weight: .medium).monospacedDigit())
                }
                .foregroundStyle(b.barTint)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(b.provider) banked reset expires in \(left)")
            }
            if store.barHostBudget, let budget = store.hostBudget {
                HostBudgetTrayPill(budget: budget, now: now, staleAfter: store.hostBudgetStaleAfter)
            }
            if !lapsed.isEmpty {
                // A site session ended (Muse, Devin…): flag it in the menu bar so it is signed in again.
                Image(systemName: "exclamationmark.circle.fill")
                    .font(.system(size: 12, weight: .semibold)).foregroundStyle(Color.red)
                    .accessibilityLabel("Sign in again: \(lapsed.joined(separator: ", "))")
            }
        }
        .padding(.horizontal, 7)
        .frame(height: 22)
        .fixedSize()
    }

    /// Enabled site providers (plus active Duet promo session) whose saved session expired.
    private var lapsed: [String] {
        Vendor.allCases.flatMap { vendor in
            store.accounts.accounts(for: vendor).compactMap { account in
                guard ProviderSettings.enabled(vendor, account: account.id),
                      store.snapshot(vendor, account: account.id)?.state == .expired else { return nil }
                return store.accountLabel(vendor, id: account.id)
            }
        }
    }

    private func resetText(_ s: Snapshot?) -> String? {
        guard s?.state == .ok, let w = s?.bar, !w.resetPassed, let r = w.resetsAt else { return nil }
        return CompactCountdown.text(to: r, now: Date())
    }

    @ViewBuilder
    private func digit(_ s: Snapshot?) -> some View {
        let w = s?.state == .ok ? s?.bar : nil
        let shown: Double? = (w == nil || w!.resetPassed) ? nil : w!.used
        let txt = percentText(shown)
        let crit = (shown ?? 0) >= 90
        let bang = s?.otherHot ?? false
        let dim = isStale(s) && shown != nil ? 0.5 : 1.0

        if shown != nil && (txt == "100" || txt == "0") {
            let full = txt == "100"
            HStack(spacing: 1.5) {
                Circle()
                    .fill(full ? Color.hot : Color.white)
                    .overlay(
                        Circle()
                            .strokeBorder(full ? Color.clear : Color.black.opacity(0.18), lineWidth: 0.5)
                    )
                    .frame(width: 6.5, height: 6.5)
                if bang {
                    Text("!").font(.system(size: 8.5, weight: .heavy))
                        .foregroundStyle(full ? Color.hot : Color.primary)
                        .baselineOffset(4)
                }
            }
            .opacity(dim)
            .fixedSize()
            .accessibilityLabel(full ? "100 percent used" : "0 percent used")
        } else {
            let base = Text(txt)
                .font(.system(size: 13, weight: crit ? .semibold : .regular).monospacedDigit())
            let label = bang
                ? base + Text("!").font(.system(size: 8.5, weight: .heavy)).baselineOffset(5)
                : base
            label.foregroundStyle(crit ? Color.hot : Color.primary)
                .opacity(dim)
                .fixedSize()
        }
    }
}

// MARK: - Panel: 336 pt unified glass or solid, Limits | Usage | Providers

/// Which page and range the panel shows; remembered across launches.
final class PanelState: ObservableObject {
    enum Page: String {
        case limits, usage, providers
        #if DEBUG || ROOMIES_INTERNAL_TEST
        case models
        #endif
    }
    enum Range: String { case today, week }
    enum Look: String, CaseIterable { case clear, glass, solid }

    @Published var page: Page { didSet { defaults.set(page.rawValue, forKey: "panelPage") } }
    @Published var range: Range { didSet { defaults.set(range.rawValue, forKey: "usageRange") } }
    /// Shared by Limits and the menu bar. Keep the original key for existing installations.
    @Published var sort: ProviderSort { didSet { defaults.set(sort.rawValue, forKey: "limitsSort") } }
    private let defaults: UserDefaults
    /// The tallest the panel may be on this screen, and whether its content needs to scroll to fit;
    /// both set by the app delegate.
    @Published var maxHeight: CGFloat = .greatestFiniteMagnitude
    @Published var scrolls = false
    /// Natural unconstrained height of the panel's middle region inside `ScrollView`, tracked without
    /// re-publishing `PanelState` on every geometry pass so scrolling stays mounted.
    var middleHeight: CGFloat = 0
    let middleHeightDidChange = PassthroughSubject<CGFloat, Never>()
    /// Panel backdrop material: Clear (ultra-transparent Liquid Glass), Glass (frosted), or Solid (opaque).
    @Published var look: Look {
        didSet {
            defaults.set(look.rawValue, forKey: "panelLook")
            defaults.set(look == .solid, forKey: "panelSolid")
        }
    }
    var solid: Bool { look == .solid }
    /// Optional jewel-fine rainbow rim around the panel edge; off by default and separate from Clear/Glass/Solid.
    @Published var edgeGlow: Bool {
        didSet { defaults.set(edgeGlow, forKey: "panelEdgeGlow") }
    }
    /// The panel is on screen (periodic countdown updates and optional rim drift only run while open).
    @Published var visible = false
    /// The provider a banked reset is being typed in for; nil = the form is closed.
    @Published var addingReset: Vendor?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        page = Page(rawValue: defaults.string(forKey: "panelPage") ?? "") ?? .limits
        range = Range(rawValue: defaults.string(forKey: "usageRange") ?? "") ?? .week
        sort = ProviderSort(rawValue: defaults.string(forKey: "limitsSort") ?? "") ?? .standard
        if let raw = defaults.string(forKey: "panelLook"), let saved = Look(rawValue: raw) {
            look = saved
        } else {
            look = defaults.bool(forKey: "panelSolid") ? .solid : .glass
        }
        edgeGlow = defaults.bool(forKey: "panelEdgeGlow")
    }
}

struct PanelView: View {
    @ObservedObject var store: Store
    @ObservedObject var usage: UsageStore
    @ObservedObject var ui: PanelState
    var onQuit: () -> Void
    @State private var login = SMAppService.mainApp.status == .enabled

    var body: some View {
        Group {
            if PanelAnimationPolicy.runsPeriodicCountdown(panelVisible: ui.visible) {
                TimelineView(.periodic(from: .now, by: 30)) { _ in panelContent }
            } else {
                panelContent
            }
        }
        .environment(\.panelLook, ui.look)
        .foregroundStyle(Ink.main, Ink.detail, Ink.faint)
        .tint(Ink.accent)
    }

    private var panelContent: some View {
        VStack(spacing: 0) {
            Segmented(items: {
                var items: [(PanelState.Page, String, String?)] = [
                    (PanelState.Page.limits, "Limits", "gauge.medium"),
                    (PanelState.Page.usage, "Usage", "chart.bar.fill"),
                    (PanelState.Page.providers, "Providers", "switch.2"),
                ]
                #if DEBUG || ROOMIES_INTERNAL_TEST
                items.append((PanelState.Page.models, "Models", "chart.bar.xaxis"))
                #endif
                return items
            }(),
                      selection: $ui.page, height: 24, font: 11.5)
                .padding(EdgeInsets(top: PanelSurface.outerPadding, leading: PanelSurface.outerPadding,
                                    bottom: 8, trailing: PanelSurface.outerPadding))
            // The switch and the footer stay put; only the middle scrolls, and only on a screen too short
            // for it (many models on Usage). Keep a single ScrollView mounted so telemetry updates never
            // destroy the scroll container or reset scroll position.
            ScrollView(.vertical, showsIndicators: ui.scrolls) {
                middle
                    .background(
                        GeometryReader { geo in
                            Color.clear.preference(key: PanelMiddleHeightKey.self, value: ceil(geo.size.height))
                        }
                    )
            }
            .scrollDisabled(!ui.scrolls)
            .fixedSize(horizontal: false, vertical: !ui.scrolls)
            .frame(height: ui.scrolls ? max(120, ui.maxHeight - PanelLayoutPolicy.scrollViewportChromeOffset) : nil)
            .onPreferenceChange(PanelMiddleHeightKey.self) { h in
                guard h > 0, abs(ui.middleHeight - h) >= 0.5 else { return }
                ui.middleHeight = h
                ui.middleHeightDidChange.send(h)
            }
            Hairline()
                .padding(.horizontal, PanelSurface.outerPadding)
                .padding(.top, 8)
            footer
                .padding(EdgeInsets(top: 6, leading: PanelSurface.outerPadding,
                                    bottom: 9, trailing: PanelSurface.outerPadding))
        }
        .frame(width: PanelSurface.width)
    }

    private var middle: some View {
        VStack(spacing: PanelSurface.cardSpacing) {
            switch ui.page {
            case .usage: UsagePage(store: store, usage: usage, ui: ui)
            case .providers: ProvidersPage(store: store, ui: ui)
            #if DEBUG || ROOMIES_INTERNAL_TEST
            case .models: ModelsPopoverSection(store: store)
            #endif
            case .limits: limits
            }
        }
        .padding(.horizontal, PanelSurface.outerPadding)
    }

    private func limitsBusy(for v: Vendor) -> Bool {
        v == .claude ? (store.busy.contains(.claude) || store.busy.contains(.duet)) : store.busy.contains(v)
    }

    @ViewBuilder private var limits: some View {
        let queue = store.providerQueue
        let cards = queue.vendors
        let now = Date()
        let typed = Set(store.manualResets.map(\.id))
        let resetVendors = cards.filter { ProviderSettings.givesResets($0, account: store.accounts.selected(for: $0)) }
        if let v = ui.addingReset {
            AddResetForm(vendors: resetVendors.isEmpty ? cards : resetVendors, vendor: v,
                         account: { store.accounts.selected(for: $0) },
                         name: { store.accountLabel($0, id: store.accounts.selected(for: $0)) },
                         add: { store.addReset($0); ui.addingReset = nil }, cancel: { ui.addingReset = nil })
                .panelCard()
        }
        if store.panelHostBudget, let budget = store.hostBudget {
            HostBudgetPillCard(budget: budget, now: now, staleAfter: store.hostBudgetStaleAfter)
                .panelCard()
        }
        let rows = BankedReset.interleave(queue.orderedVendors(sort: ui.sort, now: now), banked: store.bankedResets,
                                          sort: ui.sort, now: now, quota: queue.quota)
        let firstBankedID: UUID? = rows.compactMap { if case .banked(let b) = $0 { return b.id } else { return nil } }.first
        ForEach(rows, id: \.rowID) { row in
            switch row {
            case .banked(let b):
                BankedRow(reset: b, now: now,
                          isFirstBanked: b.id == firstBankedID,
                          use: typed.contains(b.id) ? { store.useReset(b.id) } : nil,
                          remove: { store.removeReset(b.id) })
                    .panelCard()
            case .card(let v):
                let account = store.accounts.selected(for: v)
                VendorSection(vendor: v, snap: queue.snapshot(for: v), busy: limitsBusy(for: v),
                              accountName: store.accountLabel(v, id: account),
                              signIn: {
                                  let target: Vendor = v == .claude ? .duet : v
                                  store.openAccount(target, id: target == v ? account : target.legacyAccount)
                              },
                              addReset: (ProviderSettings.givesResets(v, account: account) && ui.addingReset == nil)
                                  ? { ui.addingReset = v } : nil)
                    .panelCard()
            }
        }
        let missing = Vendor.cliCases.filter { ProviderSettings.enabled($0) && !store.installed.contains($0) }
        if !missing.isEmpty {
            MissingRow(vendors: missing).panelCard()
        }
    }

    private var footer: some View {
        HStack(spacing: 4) {
            if ui.page == .usage {
                FooterButton(title: usage.reading ? "Refreshing…" : "Refresh") { usage.refresh(force: true) }
                    .disabled(usage.reading)
                    .layoutPriority(2)
            } else {
                FooterButton(title: store.busy.isEmpty ? "Refresh" : "Refreshing…") { store.refresh(force: true) }
                    .disabled(!store.busy.isEmpty)
                    .layoutPriority(2)
                if ui.page == .limits {
                    ViewThatFits(in: .horizontal) {
                        sortMenu(compact: false)
                        sortMenu(compact: true)
                    }
                    .layoutPriority(1)
                }
            }
            Spacer(minLength: 4)
            HStack(spacing: 5) {
                Toggle(isOn: Binding(get: { login }, set: { on in
                    do {
                        if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                    } catch {}
                    login = SMAppService.mainApp.status == .enabled
                })) {
                    Text("Launch at Login").font(.system(size: 12)).lineLimit(1).fixedSize()
                }
                .toggleStyle(CircularCheckboxStyle(size: 13.5))
            }
            .fixedSize()
            .layoutPriority(2)
            Spacer(minLength: 4)
            FooterButton(title: "Quit", action: onQuit)
                .layoutPriority(2)
        }
    }

    private func sortMenu(compact: Bool) -> some View {
        Menu {
            Picker("Sort", selection: $ui.sort) {
                ForEach(ProviderSort.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .pickerStyle(.inline)
        } label: {
            Label(compact ? "Sort" : "Sort: \(ui.sort.title)", systemImage: "arrow.up.arrow.down")
                .font(.system(size: 12))
                .lineLimit(1)
                .fixedSize()
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .foregroundStyle(Ink.main)
        .tint(Ink.main)
        .fixedSize()
        .help("Sort: \(ui.sort.title)")
        .accessibilityLabel("Sort")
        .accessibilityValue(ui.sort.title)
    }
}

private struct PanelMiddleHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

private struct SegmentBoundsKey: PreferenceKey {
    static var defaultValue: [Int: Anchor<CGRect>] = [:]
    static func reduce(value: inout [Int: Anchor<CGRect>], nextValue: () -> [Int: Anchor<CGRect>]) {
        value.merge(nextValue(), uniquingKeysWith: { $1 })
    }
}

/// Bouncy Liquid Glass sliding pill selector supporting both instant click and live drag-sliding
/// with droplet plumping, rubber-band resistance, and elastic spring settle.
private struct Segmented<T: Hashable>: View {
    let items: [(T, String, String?)]
    @Binding var selection: T
    let height: CGFloat
    let font: CGFloat
    @Environment(\.colorScheme) private var scheme
    @State private var pressing = false
    @State private var dragging = false
    @State private var dragOffset: CGFloat = 0
    @State private var previewIndex: Int? = nil
    @State private var stretching = false

    private var selectedIndex: Int {
        items.firstIndex(where: { $0.0 == selection }) ?? 0
    }

    var body: some View {
        let dark = scheme == .dark
        let trackRadius: CGFloat = height >= 22 ? PanelSurface.cardRadius : 7
        let pillRadius: CGFloat = max(5, trackRadius - 3)
        let activeIdx = previewIndex ?? selectedIndex

        HStack(spacing: 2) {
            ForEach(Array(items.enumerated()), id: \.offset) { idx, item in
                let (value, title, symbol) = item
                let on = idx == activeIdx
                HStack(spacing: 4) {
                    if let s = symbol { Image(systemName: s).font(.system(size: font - 2, weight: .semibold)) }
                    Text(title).font(.system(size: font, weight: on ? .semibold : .medium))
                }
                .foregroundStyle(on ? Ink.main : Ink.detail)
                .frame(maxWidth: symbol == nil ? nil : .infinity)
                .padding(.horizontal, symbol == nil ? 8 : 0)
                .frame(height: height)
                .contentShape(Rectangle())
                .anchorPreference(key: SegmentBoundsKey.self, value: .bounds) { [idx: $0] }
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
                .accessibilityAction {
                    withAnimation(.spring(response: 0.32, dampingFraction: 0.60)) { selection = value }
                }
            }
        }
        .backgroundPreferenceValue(SegmentBoundsKey.self) { anchors in
            GeometryReader { geo in
                if let anchor = anchors[selectedIndex] {
                    let rect = geo[anchor]
                    let active = pressing || dragging
                    let scaleX: CGFloat = active ? 1.045 : (stretching ? 1.05 : 1.0)
                    let scaleY: CGFloat = active ? 1.08 : (stretching ? 0.95 : 1.0)
                    let pill = RoundedRectangle(cornerRadius: pillRadius, style: .continuous)

                    ZStack {
                        pill.fill(
                            LinearGradient(
                                colors: dark
                                    ? [Color.white.opacity(active ? 0.29 : 0.21), Color.white.opacity(active ? 0.16 : 0.11)]
                                    : [Color.white.opacity(active ? 0.97 : 0.90), Color.white.opacity(active ? 0.80 : 0.70)],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                        // Subtle top inner lens sheen
                        pill.inset(by: 0.75).strokeBorder(
                            LinearGradient(
                                stops: [
                                    .init(color: Color.white.opacity(dark ? (active ? 0.54 : 0.42) : (active ? 0.98 : 0.92)), location: 0),
                                    .init(color: Color.white.opacity(dark ? 0.12 : 0.28), location: 0.48),
                                    .init(color: Color.white.opacity(dark ? 0.28 : 0.68), location: 1),
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            lineWidth: 0.75
                        )
                    }
                    .shadow(color: Color.black.opacity(dark ? 0.26 : 0.10), radius: active ? 4 : 2, y: 1)
                    .frame(width: rect.width, height: rect.height)
                    .scaleEffect(x: scaleX, y: scaleY)
                    .offset(x: rect.minX + dragOffset, y: rect.minY)
                    .animation(dragging ? nil : .spring(response: 0.30, dampingFraction: 0.60), value: selectedIndex)
                    .animation(.spring(response: 0.24, dampingFraction: 0.56), value: active)
                    .animation(.spring(response: 0.26, dampingFraction: 0.56), value: stretching)
                    .animation(dragging ? nil : .spring(response: 0.28, dampingFraction: 0.62), value: dragOffset)
                }
            }
        }
        .overlayPreferenceValue(SegmentBoundsKey.self) { anchors in
            GeometryReader { geo in
                let rects: [Int: CGRect] = anchors.mapValues { geo[$0] }
                Color.clear
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { value in
                                if !pressing { pressing = true }
                                guard let selRect = rects[selectedIndex],
                                      let minX = rects.values.map(\.minX).min(),
                                      let maxX = rects.values.map(\.maxX).max() else { return }
                                if abs(value.translation.width) >= 3 || dragging {
                                    dragging = true
                                    let rawX = selRect.minX + value.translation.width
                                    let lo = minX
                                    let hi = max(minX, maxX - selRect.width)
                                    let clamped: CGFloat
                                    if rawX < lo {
                                        clamped = lo - (lo - rawX) * 0.20
                                    } else if rawX > hi {
                                        clamped = hi + (rawX - hi) * 0.20
                                    } else {
                                        clamped = rawX
                                    }
                                    dragOffset = clamped - selRect.minX
                                    let thumbMid = clamped + selRect.width / 2
                                    if let nearest = rects.min(by: { abs($0.value.midX - thumbMid) < abs($1.value.midX - thumbMid) })?.key {
                                        previewIndex = nearest
                                    }
                                }
                            }
                            .onEnded { value in
                                let wasDragging = dragging
                                let finalOffset = dragOffset
                                let targetIndex: Int
                                if wasDragging, let selRect = rects[selectedIndex] {
                                    let thumbMid = selRect.minX + finalOffset + selRect.width / 2
                                    targetIndex = rects.min(by: { abs($0.value.midX - thumbMid) < abs($1.value.midX - thumbMid) })?.key ?? selectedIndex
                                } else {
                                    let x = value.location.x
                                    targetIndex = rects.first(where: { x >= $0.value.minX && x <= $0.value.maxX })?.key
                                        ?? rects.min(by: { abs($0.value.midX - x) < abs($1.value.midX - x) })?.key
                                        ?? selectedIndex
                                }
                                pressing = false
                                dragging = false
                                dragOffset = 0
                                previewIndex = nil
                                if targetIndex != selectedIndex, items.indices.contains(targetIndex) {
                                    stretching = true
                                    selection = items[targetIndex].0
                                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.14) {
                                        stretching = false
                                    }
                                }
                            }
                    )
            }
        }
        .padding(3)
        .background(
            RoundedRectangle(cornerRadius: trackRadius, style: .continuous)
                .fill(dark ? Color.white.opacity(0.06) : Color.black.opacity(0.06))
                .overlay(
                    RoundedRectangle(cornerRadius: trackRadius, style: .continuous)
                        .strokeBorder(dark ? Color.white.opacity(0.09) : Color.black.opacity(0.05), lineWidth: 0.5)
                )
        )
        .accessibilityElement(children: .contain)
    }
}

// MARK: - Usage page: tokens, API-equivalent costs, Duet promo credit, and quota plan value

struct DuetPromoSummary: Equatable {
    var spentText: String
    var usedPercent: Double?
    var detailText: String?
    var statusNote: String?
}

/// Shared projection used by both `UsagePage` and `PanelUsageLayoutKey` so layout invalidation tracks
/// every real row-identity, order, visibility, wrapped-content, empty-to-populated, and stale/recovery delta
/// while ignoring ordinary token/dollar total ticks and background spinner toggles.
enum UsageLayoutProjection {
    static func cliVendors(installed: [Vendor]) -> [Vendor] {
        Vendor.cliCases.filter { v in
            if v == .claude {
                return installed.contains(.claude) || installed.contains(.duet)
            }
            return installed.contains(v)
        }
    }

    static func webQuotaVendors(installed: [Vendor], snaps: [Vendor: Snapshot]) -> [Vendor] {
        installed.filter { $0.kind == .web && snaps[$0] != nil }
    }

    static func plan(for v: Vendor, snaps: [Vendor: Snapshot]) -> String {
        if v == .claude {
            let c = snaps[.claude]?.plan ?? ""
            return !c.isEmpty ? c : (snaps[.duet]?.plan ?? "")
        }
        return snaps[v]?.plan ?? ""
    }

    static func sectionSubtitle(vendor: Vendor, plan: String) -> String {
        guard !plan.isEmpty else { return vendor.product }
        if let m = UsageCost.planMonthlyUSD(vendorRaw: vendor.rawValue, plan: plan), m.monthly > 0, !m.inferred {
            return "\(plan) · $\(Int(m.monthly))/mo"
        }
        return plan
    }

    static func totalWebWeeklyUSD(webs: [Vendor], snaps: [Vendor: Snapshot]) -> Double {
        webs.reduce(0.0) { sum, v in
            let snap = snaps[v]
            let weekWin = snap?.windows.first(where: { $0.short == "w" }) ?? snap?.bar
            let hasDaily = snap?.windows.contains(where: { $0.short == "24h" || $0.label.caseInsensitiveCompare("Day") == .orderedSame }) ?? false
            let share = UsageCost.quotaWeeklyShareUSD(vendorRaw: v.rawValue, plan: snap?.plan ?? "",
                                                      weeklyUsedPercent: weekWin?.used, hasDailyWindow: hasDaily)
            return sum + (share?.usd ?? 0)
        }
    }

    static func duetPromoSummary(snaps: [Vendor: Snapshot], now: Date = Date()) -> DuetPromoSummary? {
        guard ProviderSettings.enabled(.claude), ProviderSettings.duetPromoActive(now: now) else { return nil }
        if let p = Store.duetPromo, now < (p.endsAt ?? DuetPromo.fallbackPromoCutoff), p.total > 0, p.left <= p.total {
            let spent = max(0, p.total - p.left)
            let pct = p.utilization ?? (spent / p.total * 100)
            let end = p.endsAt ?? DuetPromo.fallbackPromoCutoff
            return DuetPromoSummary(
                spentText: "\(UsageCost.formatUSD(spent, approximate: false)) used · \(percentText(pct))%",
                usedPercent: pct,
                detailText: "\(p.valueText) · \(p.footnote(end: end))",
                statusNote: nil
            )
        }
        if let d = snaps[.duet] {
            if let x = d.extras?.first(where: isDuetPromoExtra) {
                let pct = d.windows.first(where: { $0.label == "Duet" })?.used
                let right = pct.map { "\(percentText($0))% used" } ?? x.value
                let detail = [x.value, x.footnote].compactMap { $0 }.joined(separator: " · ")
                return DuetPromoSummary(spentText: right, usedPercent: pct, detailText: detail, statusNote: nil)
            }
            if let note = d.notes.first(where: {
                $0.hasPrefix("Weekly promotional credit") || $0.contains("session expired")
            }) {
                return DuetPromoSummary(spentText: "", usedPercent: nil, detailText: nil, statusNote: note)
            }
            if let err = d.error, !err.isEmpty {
                return DuetPromoSummary(spentText: "", usedPercent: nil, detailText: nil, statusNote: err)
            }
        }
        return nil
    }
}

/// Structural layout signature for `UsagePage`. Collapses to `.inactive` whenever `page != .usage`.
/// While on `Usage`, ordinary token/dollar/call-count increments and `reading` spinner toggles leave this key
/// equal (`0` `fittingSize` passes), whereas empty-to-populated, range switches, model row additions/removals/reorders,
/// provider visibility, wrapped Duet/unreported text, and stale/expired-to-recovered transitions emit immediately.
struct PanelUsageLayoutKey: Equatable {
    struct DuetPromoLayoutSignature: Equatable {
        var statusNote: String?
        var hasMeter: Bool
        var detailText: String?
    }

    struct CLISectionSignature: Equatable {
        enum ContentState: Equatable {
            case pending
            case unreported
            case reported
        }
        var vendor: Vendor
        var subtitle: String
        var contentState: ContentState
        var modelIDs: [String]
        var duetPromo: DuetPromoLayoutSignature?
    }

    struct WebRowSignature: Equatable {
        var vendor: Vendor
        var plan: String
        var state: VendorState?
        var isStaleReading: Bool
        var hasWeeklyShare: Bool
        var hasDollarExtra: Bool
    }

    var isActiveUsagePage: Bool
    var range: PanelState.Range
    var activeDayKeys: [String]
    var showsReadingLogsPlaceholder: Bool
    var cliSections: [CLISectionSignature]
    var webRows: [WebRowSignature]
    var showsEmptyProvidersCard: Bool

    static let inactive = PanelUsageLayoutKey(
        isActiveUsagePage: false,
        range: .week,
        activeDayKeys: [],
        showsReadingLogsPlaceholder: false,
        cliSections: [],
        webRows: [],
        showsEmptyProvidersCard: false
    )

    init(
        isActiveUsagePage: Bool,
        range: PanelState.Range,
        activeDayKeys: [String],
        showsReadingLogsPlaceholder: Bool,
        cliSections: [CLISectionSignature],
        webRows: [WebRowSignature],
        showsEmptyProvidersCard: Bool
    ) {
        self.isActiveUsagePage = isActiveUsagePage
        self.range = range
        self.activeDayKeys = activeDayKeys
        self.showsReadingLogsPlaceholder = showsReadingLogsPlaceholder
        self.cliSections = cliSections
        self.webRows = webRows
        self.showsEmptyProvidersCard = showsEmptyProvidersCard
    }

    init(
        page: PanelState.Page,
        range: PanelState.Range,
        summary: UsageSummary?,
        reading: Bool,
        accounts: CollectorAccounts,
        accountSnapshots: [ProviderAccountID: Snapshot]
    ) {
        guard page == .usage else {
            self = .inactive
            return
        }
        let installed = Store.installedVendors(accounts: accounts, accountSnapshots: accountSnapshots)
        let snaps = Store.selectedSnapshots(accounts: accounts, accountSnapshots: accountSnapshots)
        let window = summary?.days ?? UsageDays.window()
        let days = window.map(\.key)
        let shown = range == .week ? days : (days.last.map { [$0] } ?? [])
        let clis = UsageLayoutProjection.cliVendors(installed: installed)
        let webs = UsageLayoutProjection.webQuotaVendors(installed: installed, snaps: snaps)
        let totalWebWeekly = UsageLayoutProjection.totalWebWeeklyUSD(webs: webs, snaps: snaps)
        let duet = UsageLayoutProjection.duetPromoSummary(snaps: snaps)
        let duetSig = duet.map {
            DuetPromoLayoutSignature(
                statusNote: $0.statusNote,
                hasMeter: $0.usedPercent != nil,
                detailText: $0.detailText
            )
        }

        self.isActiveUsagePage = true
        self.range = range
        self.activeDayKeys = shown
        self.showsReadingLogsPlaceholder = (summary == nil && reading && totalWebWeekly <= 0)
        self.cliSections = clis.map { v in
            let plan = UsageLayoutProjection.plan(for: v, snaps: snaps)
            let subtitle = UsageLayoutProjection.sectionSubtitle(vendor: v, plan: plan)
            let vendorUsage = summary?.vendors[v]
            let contentState: CLISectionSignature.ContentState
            let modelIDs: [String]
            if let u = vendorUsage {
                if !u.reported {
                    contentState = .unreported
                    modelIDs = []
                } else {
                    contentState = .reported
                    modelIDs = u.models(shown).map(\.model)
                }
            } else {
                contentState = .pending
                modelIDs = []
            }
            return CLISectionSignature(
                vendor: v,
                subtitle: subtitle,
                contentState: contentState,
                modelIDs: modelIDs,
                duetPromo: v == .claude ? duetSig : nil
            )
        }
        self.webRows = webs.map { v in
            let snap = snaps[v]
            let weekWin = snap?.windows.first(where: { $0.short == "w" }) ?? snap?.bar
            let hasDaily = snap?.windows.contains(where: {
                $0.short == "24h" || $0.label.caseInsensitiveCompare("Day") == .orderedSame
            }) ?? false
            let share = UsageCost.quotaWeeklyShareUSD(
                vendorRaw: v.rawValue,
                plan: snap?.plan ?? "",
                weeklyUsedPercent: (weekWin?.resetPassed == true) ? nil : weekWin?.used,
                hasDailyWindow: hasDaily
            )
            let dollarExtra = snap?.extras?.first(where: { $0.value.contains("$") })
            return WebRowSignature(
                vendor: v,
                plan: snap?.plan ?? "",
                state: snap?.state,
                isStaleReading: isStale(snap),
                hasWeeklyShare: share != nil,
                hasDollarExtra: dollarExtra != nil
            )
        }
        self.showsEmptyProvidersCard = clis.isEmpty && webs.isEmpty
    }
}

private struct UsagePage: View {
    @ObservedObject var store: Store
    @ObservedObject var usage: UsageStore
    @ObservedObject var ui: PanelState

    var body: some View {
        let installed = store.installed
        let snaps = store.snaps
        let window = usage.summary?.days ?? UsageDays.window(), days = window.map(\.key)
        let shown = ui.range == .week ? days : [days.last!]
        let clis = UsageLayoutProjection.cliVendors(installed: installed)
        let webs = UsageLayoutProjection.webQuotaVendors(installed: installed, snaps: snaps)
        let totalCLIUSD = clis.reduce(0.0) { $0 + (usage.summary?.vendors[$1]?.estimatedCostUSD(shown) ?? 0) }
        let totalWebWeeklyUSD = UsageLayoutProjection.totalWebWeeklyUSD(webs: webs, snaps: snaps)
        let totalValueUSD = totalCLIUSD + (ui.range == .week ? totalWebWeeklyUSD : totalWebWeeklyUSD / 7.0)
        let duetSummary = UsageLayoutProjection.duetPromoSummary(snaps: snaps)

        VStack(spacing: PanelSurface.cardSpacing) {
            HStack(alignment: .center, spacing: 8) {
                VStack(alignment: .leading, spacing: 1) {
                    if usage.summary == nil && usage.reading && totalWebWeeklyUSD <= 0 {
                        Text("Reading logs…")
                            .font(.system(size: 11, weight: .medium)).foregroundStyle(Ink.main)
                            .lineLimit(1)
                    } else {
                        HStack(alignment: .firstTextBaseline, spacing: 5) {
                            Text(UsageCost.formatWholeUSD(totalValueUSD))
                                .font(.system(size: 16, weight: .semibold).monospacedDigit())
                                .tracking(-0.4)
                                .foregroundStyle(Ink.main)
                            Text("estimated")
                                .font(.system(size: 10.5)).foregroundStyle(Ink.detail)
                        }
                        .lineLimit(1)
                        Text(rangeText(window))
                            .font(.system(size: 10.5)).foregroundStyle(Ink.detail)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 4)
                Segmented(items: [(PanelState.Range.today, "Today", nil), (PanelState.Range.week, "7 days", nil)],
                          selection: $ui.range, height: 18, font: 11)
                    .fixedSize()
            }
            .padding(EdgeInsets(top: 5, leading: 12, bottom: 5, trailing: 6))
            .panelCard()

            ForEach(clis, id: \.self) { v in
                UsageSection(vendor: v, plan: UsageLayoutProjection.plan(for: v, snaps: snaps),
                             usage: usage.summary?.vendors[v],
                             duetPromo: v == .claude ? duetSummary : nil,
                             window: window, shown: shown, week: ui.range == .week, reading: usage.reading)
                    .panelCard()
            }

            if !webs.isEmpty {
                QuotaCostsCard(vendors: webs, snaps: snaps)
                    .panelCard()
            }

            if clis.isEmpty && webs.isEmpty {
                Text("No enabled AI providers").font(.system(size: 12)).foregroundStyle(Ink.detail)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(12).panelCard()
            }
        }
    }

    private func rangeText(_ window: [UsageDay]) -> String {
        let f = DateFormatter()
        f.dateFormat = "EEE d MMM"
        if ui.range == .today { return "Today · " + f.string(from: window.last!.date) }
        return f.string(from: window[0].date) + " – today"
    }
}

private struct UsageSection: View {
    let vendor: Vendor
    let plan: String
    let usage: VendorUsage?
    var duetPromo: DuetPromoSummary? = nil
    let window: [UsageDay]
    let shown: [String]
    let week: Bool
    let reading: Bool

    private var subtitle: String {
        UsageLayoutProjection.sectionSubtitle(vendor: vendor, plan: plan)
    }

    var body: some View {
        let total = usage?.total(shown) ?? ModelTotal()
        let models = usage?.models(shown) ?? []
        let vendorCost = usage?.estimatedCostUSD(shown) ?? 0
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 8) {
                VendorMark(vendor: vendor).frame(width: 18, height: 18)
                VStack(alignment: .leading, spacing: 1) {
                    Text(vendor.name).font(.system(size: 13, weight: .semibold)).tracking(-0.2)
                    Text(subtitle)
                        .font(.system(size: 10.5)).foregroundStyle(Ink.detail).lineLimit(1)
                }
                Spacer(minLength: 6)
                if usage?.reported == false {
                    Text("—").font(.system(size: 16, weight: .semibold)).foregroundStyle(Ink.faint)
                } else if let u = usage {
                    VStack(alignment: .trailing, spacing: 1) {
                        Text(UsageCost.formatWholeUSD(vendorCost))
                            .font(.system(size: 16, weight: .semibold).monospacedDigit())
                            .tracking(-0.4)
                        Text("\(compactTokens(total.tokens)) · estimated")
                            .font(.system(size: 10.5).monospacedDigit()).foregroundStyle(Ink.detail)
                            .lineLimit(1).fixedSize()
                    }
                    .opacity(u.buckets.isEmpty && reading ? 0.5 : 1)
                }
            }
            if usage?.reported == false {
                Text("Tokens not reported by \(vendor.cli) — it keeps no readable usage log")
                    .font(.system(size: 11)).foregroundStyle(Ink.detail).padding(.top, 7)
                    .fixedSize(horizontal: false, vertical: true)
            } else if usage != nil {
                if week { DayBars(values: window.map { usage!.tokens(on: $0.key) }, days: window, vendor: vendor).padding(.top, 8) }
                ForEach(models, id: \.model) { m in
                    let mCost = UsageCost.estimateTokensUSD(vendorRaw: vendor.rawValue, model: m.model, breakdown: m.total.breakdown)
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(m.model).font(.system(size: 11)).foregroundStyle(Color.primary.opacity(0.82))
                            .lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: 4)
                        Text(compactTokens(m.total.tokens))
                            .font(.system(size: 10.5).monospacedDigit()).foregroundStyle(Ink.detail)
                            .lineLimit(1).fixedSize()
                        Text(UsageCost.formatWholeUSD(mCost))
                            .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                            .lineLimit(1).frame(width: 44, alignment: .trailing)
                        Text(m.total.calls.formatted())
                            .font(.system(size: 10.5).monospacedDigit()).foregroundStyle(Ink.faint)
                            .lineLimit(1).frame(width: 36, alignment: .trailing)
                    }
                    .padding(.top, 5)
                }
                if models.isEmpty {
                    Text(week ? "Not used in the last 7 days" : "Not used today")
                        .font(.system(size: 11)).foregroundStyle(Ink.detail).padding(.top, week ? 5 : 7)
                }
            }
            if let promo = duetPromo {
                Hairline().padding(.top, 8)
                VStack(alignment: .leading, spacing: 4) {
                    if let note = promo.statusNote {
                        Text(note).font(.system(size: 10.5)).foregroundStyle(Ink.detail)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text("Duet promotional credit")
                                .font(.system(size: 11.5, weight: .medium)).foregroundStyle(Ink.main)
                                .lineLimit(1)
                            Spacer(minLength: 4)
                            Text(promo.spentText)
                                .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                                .foregroundStyle(Color.claude)
                                .lineLimit(1).fixedSize()
                        }
                        if let pct = promo.usedPercent {
                            Track(fraction: pct / 100, height: 4, vendor: .claude, hot: pct >= 90)
                        }
                        if let detail = promo.detailText {
                            Text(detail)
                                .font(.system(size: 10.5)).foregroundStyle(Ink.detail)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .padding(.top, 7)
            }
        }
        .padding(EdgeInsets(top: 8, leading: 12, bottom: 9, trailing: 12))
    }
}

/// Grouped weekly plan-share cost estimates and credit balances for enabled web quota providers.
private struct QuotaCostsCard: View {
    let vendors: [Vendor]
    let snaps: [Vendor: Snapshot]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Quota & plan value")
                    .font(.system(size: 11, weight: .medium)).foregroundStyle(Ink.detail)
                Spacer()
                Text("weekly share")
                    .font(.system(size: 10)).foregroundStyle(Ink.faint)
            }
            .padding(EdgeInsets(top: 7, leading: 12, bottom: 6, trailing: 12))

            ForEach(vendors, id: \.self) { v in
                Hairline().padding(.leading, 34)
                quotaRow(v, snap: snaps[v])
            }
        }
    }

    private func quotaRow(_ v: Vendor, snap: Snapshot?) -> some View {
        let weekWin = snap?.windows.first(where: { $0.short == "w" }) ?? snap?.bar
        let hasDaily = snap?.windows.contains(where: { $0.short == "24h" || $0.label.caseInsensitiveCompare("Day") == .orderedSame }) ?? false
        let share = UsageCost.quotaWeeklyShareUSD(vendorRaw: v.rawValue, plan: snap?.plan ?? "",
                                                  weeklyUsedPercent: weekWin?.used, hasDailyWindow: hasDaily)
        let dollarExtra = snap?.extras?.first(where: { $0.value.contains("$") })
        let nonDollarExtra = snap?.extras?.first(where: { !$0.value.contains("$") })

        let summaryParts: [String] = {
            var p: [String] = []
            if let plan = snap?.plan, !plan.isEmpty {
                p.append(plan)
            } else if let inferredTier = share?.inferredTierName {
                p.append("\(inferredTier) est.")
            }
            if let ws = snap?.windows, !ws.isEmpty {
                let winText = ws.prefix(2).compactMap { w -> String? in
                    guard !w.resetPassed, let u = w.used else { return nil }
                    let tag = w.short == "5h" ? "5h" : w.short == "24h" ? "day" : "wk"
                    return "\(percentText(u))% \(tag)"
                }.joined(separator: " · ")
                if !winText.isEmpty { p.append(winText) }
            }
            if let extra = nonDollarExtra { p.append(extra.value) }
            return p
        }()

        let primaryCost: String
        let secondaryCost: String?
        if let share {
            primaryCost = UsageCost.formatWholeUSD(share.usd)
            if let dollarExtra {
                secondaryCost = "estimated · \(dollarExtra.value)"
            } else if share.isFreeQuota {
                secondaryCost = "estimated · $\(Int(share.monthly))/mo eq."
            } else {
                secondaryCost = "estimated · $\(Int(share.monthly))/mo"
            }
        } else if let dollarExtra {
            primaryCost = dollarExtra.value
            secondaryCost = dollarExtra.label
        } else {
            primaryCost = "—"
            secondaryCost = snap?.state == .ok ? "Quota only" : "Unavailable"
        }

        return HStack(alignment: .center, spacing: 8) {
            VendorMark(vendor: v).frame(width: 16, height: 16)
            VStack(alignment: .leading, spacing: 1) {
                Text(v.name)
                    .font(.system(size: 12, weight: .semibold)).foregroundStyle(Ink.main)
                    .lineLimit(1)
                Text(summaryParts.isEmpty ? v.product : summaryParts.joined(separator: " · "))
                    .font(.system(size: 10.5)).foregroundStyle(Ink.detail)
                    .lineLimit(1).truncationMode(.tail)
            }
            Spacer(minLength: 6)
            VStack(alignment: .trailing, spacing: 1) {
                Text(primaryCost)
                    .font(.system(size: 14.5, weight: .semibold).monospacedDigit()).foregroundStyle(Ink.main)
                    .lineLimit(1).fixedSize()
                if let sub = secondaryCost {
                    Text(sub)
                        .font(.system(size: 10).monospacedDigit()).foregroundStyle(Ink.detail)
                        .lineLimit(1).fixedSize()
                }
            }
        }
        .padding(EdgeInsets(top: 6, leading: 12, bottom: 7, trailing: 12))
    }
}

/// Seven columns, oldest first; the last one is today. Days without use show a thin stub.
private struct DayBars: View {
    let values: [Int]
    let days: [UsageDay]
    let vendor: Vendor
    private let height: CGFloat = 32

    var body: some View {
        let top = max(values.max() ?? 0, 1)
        VStack(spacing: 3) {
            HStack(alignment: .bottom, spacing: 5) {
                ForEach(Array(values.enumerated()), id: \.offset) { i, v in
                    Group {
                        if v > 0 {
                            UnevenRoundedRectangle(topLeadingRadius: 2, topTrailingRadius: 2).fill(fill)
                                .frame(height: max(2, height * CGFloat(v) / CGFloat(top)))
                        } else {
                            Color.clear.frame(height: 0)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .help("\(compactTokens(v)) tokens")
                }
            }
            .frame(height: height, alignment: .bottom)
            HStack(spacing: 5) {
                ForEach(Array(days.enumerated()), id: \.offset) { i, d in
                    Text(i == days.count - 1 ? "today" : weekday(d.date))
                        .font(.system(size: 8))
                        .foregroundStyle(i == days.count - 1 ? Color.primary.opacity(0.8) : Ink.detail)
                        .frame(maxWidth: .infinity)
                }
            }
        }
    }

    private var fill: AnyShapeStyle {
        switch vendor {
        case .claude: AnyShapeStyle(Color.claude)
        case .gemini: AnyShapeStyle(LinearGradient(colors: [Color(red: 0x6A / 255, green: 0xA8 / 255, blue: 1),
                                                            Color(red: 0xB0 / 255, green: 0x6B / 255, blue: 0xDB / 255)],
                                                   startPoint: .top, endPoint: .bottom))
        case .codex: AnyShapeStyle(Color.codex)
        case .grok: AnyShapeStyle(Color.grokBar)
        default: AnyShapeStyle(Color.primary)
        }
    }

    private func weekday(_ d: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "EEE"
        return f.string(from: d)
    }
}

/// The vendor's mark in its colours: Claude orange, Gemini's gradient, Codex and Grok in the text colour.
private struct VendorMark: View {
    let vendor: Vendor
    var body: some View {
        let img = Image(nsImage: Marks.image(vendor)).renderingMode(vendor.markIsTemplate ? .template : .original).resizable().interpolation(.high)
            .frame(width: 16, height: 16)
        switch vendor {
        case .claude, .duet: img.foregroundStyle(Color.claude)
        case .gemini: img.foregroundStyle(Color.geminiGradient)
        default: img.foregroundStyle(Color.primary)
        }
    }
}

private struct Hairline: View {
    var body: some View { Rectangle().fill(Color.primary.opacity(0.12)).frame(height: 0.5) }
}

/// A round, filled sign-in button for a provider whose sign-in lapsed: red when the session expired, orange when
/// signed out. Icon only; the label and tooltip carry the words.
private struct SignInAlertButton: View {
    let title: String
    let tint: Color
    let action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            Image(systemName: "person.crop.circle.badge.exclamationmark")
                .font(.system(size: 12, weight: .semibold)).foregroundStyle(.white)
                .frame(width: 24, height: 24)
                .background(Circle().fill(tint.opacity(hover ? 1 : 0.88)))
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help("\(title): your session on this site ended")
        .accessibilityLabel(title)
    }
}

private func isDuetPromoExtra(_ x: Extra) -> Bool {
    x.label.trimmingCharacters(in: .whitespacesAndNewlines)
        .caseInsensitiveCompare("Promotional credit") == .orderedSame
}

private func isDuetLimitsHiddenNote(_ n: String) -> Bool {
    n.hasPrefix("Same 5-hour and weekly limits") || n.hasPrefix("Weekly promotional credit")
}

/// Combines Claude (CLI) and Claude Duet (shared quota + promo credit) into a single Claude card snapshot
/// for the Limits tab: shows 3 bars (`5-hour`, `Week`, `Duet`) while the Duet promotion is active, and
/// drops the `Duet` bar automatically once the promotion retires (`duetActive == false`). Promotional credit
/// dollar/refill text stays on the Usage tab.
func mergedClaudeSnapshot(claude: Snapshot?, duet: Snapshot?,
                          duetActive: Bool = ProviderSettings.duetPromoActive()) -> Snapshot? {
    let claudeUsable = claude.flatMap { $0.state == .disabled ? nil : $0 }
    guard duetActive else {
        guard var c = claudeUsable else { return nil }
        c.windows = c.windows.filter { $0.label.trimmingCharacters(in: .whitespacesAndNewlines).caseInsensitiveCompare("Duet") != .orderedSame }
        if c.bar?.label.trimmingCharacters(in: .whitespacesAndNewlines).caseInsensitiveCompare("Duet") == .orderedSame {
            c.bar = c.windows.first
        }
        return c
    }
    let duetUsable = duet.flatMap { $0.state == .disabled ? nil : $0 }
    guard claudeUsable != nil || duetUsable != nil else { return nil }
    if claudeUsable == nil, var d = duetUsable {
        d.vendor = .claude
        d.sharedWith = nil
        d.notes = d.notes.filter { !isDuetLimitsHiddenNote($0) }
        let keptExtras = (d.extras ?? []).filter { !isDuetPromoExtra($0) }
        d.extras = keptExtras.isEmpty ? nil : keptExtras
        return d
    }
    if duetUsable == nil { return claudeUsable }
    guard let c = claudeUsable, let d = duetUsable else { return claudeUsable ?? duetUsable }

    var windows: [Window] = []
    var seen = Set<String>()
    func appendUnique(_ list: [Window]) {
        for w in list {
            let key = w.label.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if seen.insert(key).inserted { windows.append(w) }
        }
    }
    appendUnique(c.windows)
    appendUnique(d.windows)

    var extras: [Extra] = []
    var seenExtras = Set<String>()
    for x in (c.extras ?? []) + (d.extras ?? []) {
        if isDuetPromoExtra(x) { continue }
        let key = x.label.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if seenExtras.insert(key).inserted { extras.append(x) }
    }

    let state: VendorState
    if c.state == .ok || d.state == .ok || !windows.isEmpty {
        state = .ok
    } else {
        state = c.state != .missing ? c.state : d.state
    }

    let measuredAt: Date? = [c.measuredAt, d.measuredAt].compactMap { $0 }.max()

    var notes: [String] = []
    var seenNotes = Set<String>()
    for n in c.notes + d.notes {
        if isDuetLimitsHiddenNote(n) { continue }
        if seenNotes.insert(n).inserted { notes.append(n) }
    }

    var merged = Snapshot(vendor: .claude,
                          state: state,
                          plan: !c.plan.isEmpty ? c.plan : d.plan,
                          bar: c.bar ?? windows.first,
                          windows: windows,
                          notes: notes,
                          measuredAt: measuredAt,
                          error: c.error ?? d.error,
                          extras: extras.isEmpty ? nil : extras,
                          sharedWith: nil)
    if merged.bar == nil { merged.bar = windows.first }
    return merged
}

/// Active-always AppKit tracking overlay so hover works inside a non-activating, non-key menu-bar panel
/// even while another application is frontmost. Never intercepts clicks.
private struct AlwaysHoverView: NSViewRepresentable {
    var onChange: (Bool) -> Void

    func makeNSView(context: Context) -> TrackingNSView { TrackingNSView(onChange: onChange) }
    func updateNSView(_ nsView: TrackingNSView, context: Context) { nsView.onChange = onChange }

    final class TrackingNSView: NSView {
        var onChange: (Bool) -> Void
        private var area: NSTrackingArea?
        private var inside = false

        init(onChange: @escaping (Bool) -> Void) {
            self.onChange = onChange
            super.init(frame: .zero)
        }
        required init?(coder: NSCoder) { fatalError("not used") }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            if let area { removeTrackingArea(area) }
            let a = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil)
            addTrackingArea(a)
            area = a
        }

        override func mouseEntered(with event: NSEvent) {
            if !inside { inside = true; onChange(true) }
        }

        override func mouseExited(with event: NSEvent) {
            if inside { inside = false; onChange(false) }
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window == nil, inside {
                inside = false
                DispatchQueue.main.async { self.onChange(false) }
            }
        }
    }
}

private extension View {
    func alwaysHover(_ perform: @escaping (Bool) -> Void) -> some View {
        background(AlwaysHoverView(onChange: perform))
    }
}

private struct FooterButton: View {
    let title: String
    let action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12))
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, 6)
                .padding(.vertical, 4)
                .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(hover ? 0.1 : 0)))
        }
        .buttonStyle(.plain)
        .fixedSize()
        .alwaysHover { hover = $0 }
    }
}

private extension BankedReset.Slot where Card == Vendor {
    var rowID: String {
        switch self {
        case .card(let v): return v.rawValue
        case .banked(let b): return b.id.uuidString
        }
    }
}

private extension BankedReset {
    /// Orange rather than yellow: the menu bar can be light.
    var barTint: Color {
        switch useTiming(at: Date()) {
        case .runningOut: return .hot
        case .startUsing: return .orange
        case .later: return .primary
        }
    }
}

private struct TightLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 3) { configuration.icon; configuration.title }
    }
}

/// Small circular Liquid Glass `+` button in a neutral clear/grey/black palette.
private struct ExpandableAddResetButton: View {
    let vendorName: String
    var prominent: Bool = false
    let action: () -> Void
    @State private var hover = false
    @State private var pressed = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let dark = scheme == .dark
        let size: CGFloat = prominent ? 18 : 16
        Button(action: action) {
            ZStack {
                Circle()
                    .fill(
                        LinearGradient(
                            colors: dark
                                ? [Color.white.opacity(hover ? 0.17 : 0.09), Color.black.opacity(hover ? 0.30 : 0.20)]
                                : [Color.white.opacity(hover ? 0.78 : 0.56), Color.black.opacity(hover ? 0.12 : 0.07)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .overlay(
                        Circle()
                            .strokeBorder(
                                LinearGradient(
                                    colors: dark
                                        ? [Color.white.opacity(hover ? 0.38 : 0.22), Color.white.opacity(0.06)]
                                        : [Color.black.opacity(hover ? 0.22 : 0.14), Color.black.opacity(0.05)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ),
                                lineWidth: 0.6
                            )
                    )
                    .shadow(color: Color.black.opacity(dark ? 0.26 : 0.10), radius: 1.5, y: 0.5)
                Image(systemName: "plus")
                    .font(.system(size: 8.5, weight: .bold))
                    .foregroundStyle(dark ? Color.white.opacity(hover ? 0.95 : 0.72) : Color.black.opacity(hover ? 0.85 : 0.62))
            }
            .frame(width: size, height: size)
            .scaleEffect(pressed ? 0.90 : (hover ? 1.08 : 1.0))
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .animation(.spring(response: 0.24, dampingFraction: 0.62), value: hover)
        .animation(.spring(response: 0.20, dampingFraction: 0.58), value: pressed)
        .alwaysHover { hover = $0 }
        .simultaneousGesture(
            DragGesture(minimumDistance: 0)
                .onChanged { _ in if !pressed { pressed = true } }
                .onEnded { _ in pressed = false }
        )
        .help("Add a banked \(vendorName) reset")
        .accessibilityLabel("Add \(vendorName) reset")
    }
}

/// Circular Liquid Glass tickbox replacing square macOS checkboxes across the panel.
private struct CircularCheckboxStyle: ToggleStyle {
    var size: CGFloat = 12.5

    func makeBody(configuration: Configuration) -> some View {
        CircularCheckboxBody(configuration: configuration, size: size)
    }

    private struct CircularCheckboxBody: View {
        let configuration: Configuration
        let size: CGFloat
        @Environment(\.colorScheme) private var scheme

        var body: some View {
            let dark = scheme == .dark
            let on = configuration.isOn
            Button {
                withAnimation(.spring(response: 0.24, dampingFraction: 0.62)) {
                    configuration.isOn.toggle()
                }
            } label: {
                HStack(spacing: 5) {
                    ZStack {
                        Circle()
                            .fill(
                                on
                                    ? Ink.accent.opacity(dark ? 0.88 : 0.92)
                                    : (dark ? Color.white.opacity(0.07) : Color.black.opacity(0.05))
                            )
                            .overlay(
                                Circle()
                                    .strokeBorder(
                                        on
                                            ? Color.white.opacity(dark ? 0.34 : 0.28)
                                            : (dark ? Color.white.opacity(0.28) : Color.black.opacity(0.24)),
                                        lineWidth: on ? 0.5 : 1.0
                                    )
                            )
                        if on {
                            Image(systemName: "checkmark")
                                .font(.system(size: size * 0.54, weight: .bold))
                                .foregroundStyle(.white)
                                .transition(.scale(scale: 0.5).combined(with: .opacity))
                        }
                    }
                    .frame(width: size, height: size)
                    configuration.label
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(on ? "Checked" : "Unchecked")
        }
    }
}

/// Bouncy Liquid Glass toggle switch with a refractive droplet thumb supporting both click and drag.
private struct LiquidGlassSwitch: View {
    @Binding var isOn: Bool
    var label: String = ""
    @Environment(\.colorScheme) private var scheme
    @State private var pressing = false
    @State private var dragging = false
    @State private var dragProgress: CGFloat? = nil

    private let trackWidth: CGFloat = 32
    private let trackHeight: CGFloat = 18
    private let inset: CGFloat = 2

    var body: some View {
        let dark = scheme == .dark
        let progress = dragProgress ?? (isOn ? 1 : 0)
        let active = pressing || dragging
        let thumbHeight: CGFloat = trackHeight - inset * 2
        let thumbWidth: CGFloat = active ? 17.5 : thumbHeight
        let travel = trackWidth - inset * 2 - thumbWidth
        let thumbX = inset + travel * progress
        let lit = progress > 0.5

        ZStack(alignment: .leading) {
            Capsule(style: .continuous)
                .fill(
                    lit
                        ? Ink.accent.opacity(dark ? 0.62 : 0.80)
                        : (dark ? Color.white.opacity(0.10) : Color.black.opacity(0.09))
                )
                .overlay(
                    Capsule(style: .continuous)
                        .strokeBorder(
                            lit
                                ? Color.white.opacity(dark ? 0.26 : 0.32)
                                : (dark ? Color.white.opacity(0.11) : Color.black.opacity(0.08)),
                            lineWidth: 0.5
                        )
                )
                .frame(width: trackWidth, height: trackHeight)

            Capsule(style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [Color.white.opacity(0.98), Color.white.opacity(0.84)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .overlay(
                    Capsule(style: .continuous)
                        .strokeBorder(
                            LinearGradient(
                                colors: [Color.white, Color.white.opacity(0.35)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            lineWidth: 0.5
                        )
                )
                .shadow(color: Color.black.opacity(dark ? 0.30 : 0.16), radius: active ? 2.5 : 1.5, y: 0.5)
                .frame(width: thumbWidth, height: thumbHeight)
                .scaleEffect(y: active ? 1.06 : 1.0)
                .offset(x: thumbX)
        }
        .frame(width: trackWidth, height: trackHeight)
        .contentShape(Capsule())
        .animation(dragging ? nil : .spring(response: 0.28, dampingFraction: 0.56), value: isOn)
        .animation(dragging ? nil : .spring(response: 0.28, dampingFraction: 0.56), value: dragProgress)
        .animation(.spring(response: 0.22, dampingFraction: 0.58), value: active)
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in
                    if !pressing { pressing = true }
                    if abs(value.translation.width) >= 3 || dragging {
                        dragging = true
                        let start: CGFloat = isOn ? 1 : 0
                        let delta = value.translation.width / max(1, trackWidth - inset * 2 - thumbHeight)
                        dragProgress = min(1, max(0, start + delta))
                    }
                }
                .onEnded { _ in
                    let finalValue: Bool
                    if dragging, let p = dragProgress {
                        finalValue = p >= 0.5
                    } else {
                        finalValue = !isOn
                    }
                    pressing = false
                    dragging = false
                    dragProgress = nil
                    if finalValue != isOn {
                        isOn = finalValue
                    }
                }
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(isOn ? "On" : "Off")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { isOn.toggle() }
    }
}

/// Type when a banked reset expires in plain words; the line below shows how it was understood before it is added.
private struct AddResetForm: View {
    let vendors: [Vendor]
    @State var vendor: Vendor
    let add: (BankedReset) -> Void
    let cancel: () -> Void
    @State private var text = ""
    @FocusState private var focused: Bool

    let account: (Vendor) -> ProviderAccountID
    let name: (Vendor) -> String

    init(vendors: [Vendor], vendor: Vendor, account: @escaping (Vendor) -> ProviderAccountID,
         name: @escaping (Vendor) -> String, add: @escaping (BankedReset) -> Void, cancel: @escaping () -> Void) {
        self.account = account
        self.name = name
        self.vendors = vendors
        self._vendor = State(initialValue: vendor)
        self.add = add
        self.cancel = cancel
        #if DEBUG
        if let i = CommandLine.arguments.firstIndex(of: "--fixture-reset-phrase"), i + 1 < CommandLine.arguments.count {
            self._text = State(initialValue: CommandLine.arguments[i + 1])
        }
        #endif
    }

    private var reading: Result<ResetPhrase, ResetPhrase.Failure> { ResetPhrase.parse(text) }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Menu {
                    ForEach(vendors, id: \.self) { v in Button(name(v)) { vendor = v } }
                } label: {
                    Text("\(name(vendor)) reset expires").font(.system(size: 12, weight: .semibold))
                }
                .menuStyle(.borderlessButton).fixedSize()
                Spacer(minLength: 4)
                FooterButton(title: "Cancel", action: cancel)
                FooterButton(title: "Add", action: submit).disabled((try? reading.get()) == nil)
            }
            TextField("Dec 15 at 11:59 PM, 2 resets", text: $text)
                .textFieldStyle(.plain).font(.system(size: 13)).focused($focused)
                .onSubmit(submit).onExitCommand(perform: cancel)
                .padding(.horizontal, 8).padding(.vertical, 5)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.primary.opacity(0.09)))
            Text(hint).font(.system(size: 11)).foregroundStyle(understood ? Ink.main : Ink.detail).lineLimit(1)
        }
        .padding(EdgeInsets(top: 8, leading: 12, bottom: 9, trailing: 12))
        .onAppear { DispatchQueue.main.async { focused = true } }
    }

    private var understood: Bool { (try? reading.get()) != nil }

    private var hint: String {
        switch reading {
        case .success(let p):
            let f = DateFormatter()
            f.setLocalizedDateFormatFromTemplate("EEEMMMd jmm")
            return (p.count > 1 ? "\(p.count) resets · " : "") + f.string(from: p.date)
                + (p.assumedEndOfDay ? " (no time typed, so end of day)" : "")
        case .failure(.alreadyPassed): return "That time has already passed"
        case .failure(.notUnderstood):
            return text.isEmpty ? "Also works: tomorrow at 5pm, in 3 days, 2d 4h" : "Try a date and time, like Dec 15 at 5pm"
        }
    }

    private func submit() {
        guard let p = try? reading.get() else { return }
        add(BankedReset(provider: name(vendor), accountID: account(vendor), count: p.count, date: p.date, includesTime: true, timeZone: .current))
    }
}

/// Four-color readiness dot for a banked reset:
/// white = far away, green = ok time to use it, yellow = start getting ready, red = use it now.
private struct ResetReadinessDot: View {
    let readiness: BankedReset.Readiness
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let dark = scheme == .dark
        let fill: Color = switch readiness {
        case .far: Color.white
        case .goodTime: Color(nsColor: .systemGreen)
        case .getReady: Color(nsColor: .systemYellow)
        case .useNow: Color.hot
        }
        Circle()
            .fill(fill)
            .overlay(
                Circle()
                    .strokeBorder(
                        readiness == .far
                            ? (dark ? Color.black.opacity(0.24) : Color.black.opacity(0.26))
                            : Color.white.opacity(dark ? 0.22 : 0.18),
                        lineWidth: 0.6
                    )
            )
            .shadow(color: readiness == .useNow ? Color.hot.opacity(0.45) : Color.black.opacity(0.14),
                    radius: readiness == .useNow ? 2.5 : 1.0, y: 0.5)
            .frame(width: 7.5, height: 7.5)
            .accessibilityLabel(readiness.accessibilityDescription)
    }
}

/// Interactive clock icon next to each banked reset title opening multi-select circular tickbox reminders.
private struct RemindMeClockButton: View {
    let reset: BankedReset
    var autoOpenForFixture: Bool = false
    @ObservedObject private var reminders = MacResetReminders.shared
    @State private var showPopover = false
    @State private var hover = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let dark = scheme == .dark
        let activeLeads = reminders.leads(for: reset.id)
        let active = !activeLeads.isEmpty

        Button {
            showPopover.toggle()
        } label: {
            ZStack {
                Circle()
                    .fill(
                        active
                            ? Ink.accent.opacity(dark ? 0.22 : 0.16)
                            : (hover ? Color.primary.opacity(0.10) : Color.clear)
                    )
                    .overlay(
                        Circle()
                            .strokeBorder(
                                active
                                    ? Ink.accent.opacity(dark ? 0.45 : 0.35)
                                    : (hover ? Color.primary.opacity(0.16) : Color.clear),
                                lineWidth: 0.6
                            )
                    )
                Image(systemName: active ? "clock.fill" : "clock")
                    .font(.system(size: 10.5, weight: active ? .semibold : .medium))
                    .foregroundStyle(active ? Ink.accent : (hover ? Ink.main : Ink.detail))
            }
            .frame(width: 19, height: 19)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .alwaysHover { hover = $0 }
        .help(active ? "Remind me (\(activeLeads.count) active)" : "Remind me")
        .accessibilityLabel("Remind me for \(reset.provider) reset")
        .accessibilityValue(active ? "\(activeLeads.count) selected" : "Off")
        .popover(isPresented: $showPopover, arrowEdge: .bottom) {
            RemindMePopover(reset: reset)
        }
        .onAppear {
            #if DEBUG
            if autoOpenForFixture && CommandLine.arguments.contains("--fixture-open-remind") {
                if CommandLine.arguments.contains("--fixture-remind-preset"), reminders.leads(for: reset.id).isEmpty {
                    reminders.toggle(.fifteenMin, for: reset)
                    reminders.toggle(.oneHour, for: reset)
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                    showPopover = true
                }
            }
            #endif
        }
    }
}

private struct RemindMePopover: View {
    let reset: BankedReset
    @ObservedObject private var reminders = MacResetReminders.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            VStack(alignment: .leading, spacing: 1) {
                Text("Remind me")
                    .font(.system(size: 12, weight: .semibold))
                Text("Before expiry")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }
            Divider()
            VStack(alignment: .leading, spacing: 6) {
                ForEach(ResetReminderLead.allCases, id: \.self) { lead in
                    Toggle(lead.title, isOn: Binding(
                        get: { reminders.isSelected(lead, for: reset.id) },
                        set: { _ in reminders.toggle(lead, for: reset) }
                    ))
                    .toggleStyle(CircularCheckboxStyle(size: 13))
                    .font(.system(size: 11.5))
                }
            }
        }
        .padding(11)
        .frame(width: 142, alignment: .leading)
    }
}

/// A banked reset as its own thin line in the list, matching the iPhone companion.
private struct BankedRow: View {
    let reset: BankedReset
    let now: Date
    var isFirstBanked: Bool = false
    /// Only for typed-in resets: a reported one goes away by itself once used.
    var use: (() -> Void)? = nil
    var remove: () -> Void = {}
    @State private var hover = false

    var body: some View {
        let readiness = reset.readiness(at: now)
        HStack(spacing: 6) {
            ResetReadinessDot(readiness: readiness)
            Text("\(reset.provider) \(reset.count == 1 ? "reset" : "×\(reset.count)")")
                .font(.system(size: 12, weight: .medium)).lineLimit(1).minimumScaleFactor(0.85).layoutPriority(1)
                .accessibilityLabel("\(reset.provider), \(reset.count == 1 ? "banked reset" : "\(reset.count) banked resets"), \(readiness.accessibilityDescription)")
            RemindMeClockButton(reset: reset, autoOpenForFixture: isFirstBanked)
            Spacer(minLength: 4)
            VStack(alignment: .trailing, spacing: 0) {
                Text(Self.format.string(from: reset.date)).foregroundStyle(Ink.detail)
                Text("\(reset.countdown(at: now) ?? "0 min") left")
                    .foregroundStyle(readiness == .useNow ? Ink.hot : Ink.detail)
            }
            .font(.system(size: 10).monospacedDigit()).lineLimit(1).fixedSize()
            if let use, hover {
                Button(action: use) {
                    Image(systemName: "checkmark.circle.fill").font(.system(size: 14)).foregroundStyle(Ink.detail)
                }
                .buttonStyle(.plain)
                .help("I used this reset")
            }
        }
        .padding(EdgeInsets(top: 5, leading: 12, bottom: 5, trailing: 12))
        .contentShape(Rectangle())
        .alwaysHover { hover = $0 }
        .contextMenu {
            if let use {
                Button("I used one", action: use)
                Button("Remove", role: .destructive, action: remove)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityActions { if let use { Button("I used one", action: use); Button("Remove", action: remove) } }
    }

    private static let format: DateFormatter = {
        let f = DateFormatter()
        f.setLocalizedDateFormatFromTemplate("EEEMMMd jmm")
        return f
    }()
}

private struct VendorSection: View {
    let vendor: Vendor
    let snap: Snapshot?
    let busy: Bool
    var accountName: String? = nil
    var signIn: () -> Void = {}
    /// Shown as a small button next to the name when this provider's resets have to be typed in.
    var addReset: (() -> Void)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 7) {
                VendorMark(vendor: vendor).frame(width: 18, height: 18)
                Text(accountName ?? vendor.name)
                    .font(.system(size: 14, weight: .semibold)).foregroundStyle(Ink.main)
                    .lineLimit(1)
                if let addReset {
                    ExpandableAddResetButton(vendorName: accountName ?? vendor.name, action: addReset)
                }
                Spacer(minLength: 4)
                Text(ageText)
                    .font(.system(size: 11))
                    .foregroundStyle(Ink.faint)
                    .lineLimit(1)
                    .fixedSize()
            }
            let windows = snap?.windows ?? []
            let showGeminiGroups = vendor == .gemini && AntigravityWindowDisplay.showsModelGroups(labels: windows.map(\.label))
            ForEach(Array(windows.enumerated()), id: \.offset) { i, w in
                let displayTitle = vendor == .gemini
                    ? AntigravityWindowDisplay.rowTitle(label: w.label, short: w.short, showGroups: showGeminiGroups)
                    : w.label
                let rowStyle: MeterRow.Style = i == 0 ? .primary
                    : (displayTitle == "5-hour" || displayTitle == "Week" || displayTitle == "Duet" || vendor == .gemini ? .normal : .quiet)
                MeterRow(window: w, vendor: vendor, style: rowStyle,
                         displayTitle: displayTitle,
                         showPeriodInReset: vendor == .gemini && showGeminiGroups)
                    .padding(.top, 7)
                    .opacity(isStale(snap) || snap?.state != .ok ? 0.48 : 1)
            }
            ForEach(Array((snap?.extras ?? []).enumerated()), id: \.offset) { _, x in
                ExtraRow(extra: x, vendor: vendor).padding(.top, 7).opacity(isStale(snap) || snap?.state != .ok ? 0.48 : 1)
            }
            if vendor.kind == .web, snap?.state == .signedOut || snap?.state == .expired {
                let expired = snap?.state == .expired
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.circle.fill")
                        .foregroundStyle(expired ? Color.red : Color.orange)
                    Text(expired ? "Session expired" : "Signed out")
                        .font(.system(size: 12, weight: .medium)).foregroundStyle(expired ? Color.red : Color.orange)
                    Spacer()
                    SignInAlertButton(title: expired ? "Sign in again" : "Sign in…", tint: expired ? .red : .orange,
                                      action: signIn)
                }
                .padding(.top, 6)
            } else if snap?.state == .signedOut {
                Text("Signed out — \(vendor.loginHint)").font(.system(size: 12)).foregroundStyle(Ink.detail)
                    .textSelection(.enabled).padding(.top, 7)
            } else if windows.isEmpty {
                Text(busy ? "Reading…" : "—").font(.system(size: 12)).foregroundStyle(Ink.detail).padding(.top, 7)
            }
            ForEach(snap?.notes ?? [], id: \.self) { n in
                Text(n).font(.system(size: 11)).foregroundStyle(Ink.faint).padding(.top, 6)
            }
            if let e = snap?.error, snap?.state != .expired {
                Text(e).font(.system(size: 11)).foregroundStyle(Ink.detail).padding(.top, 6)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(EdgeInsets(top: 8, leading: 12, bottom: 9, trailing: 12))
    }

    private var ageText: String {
        if busy && snap?.measuredAt == nil { return "reading…" }
        guard let m = snap?.measuredAt else { return "" }
        let raw = Date().timeIntervalSince(m)
        guard raw.isFinite else { return "" }
        let s = Int(min(max(0, raw), Double(365_000 * 86_400)))
        let t = s < 60 ? "just now" : s < 3600 ? "\(s / 60) min ago" : s < 86400 ? "\(s / 3600) h ago" : "\(s / 86400) d ago"
        return (snap?.state == .ok && !isStale(snap) ? "updated " : "last good ") + t
    }
}

/// Three-state readiness dot for Host Budget admission tier:
/// emerald = normal, amber = pressured, red = held; hollow neutral ring when stale so an outdated
/// snapshot never masquerades as live clearance.
private struct HostBudgetTierDot: View {
    let tier: HostBudgetTier
    var stale: Bool = false
    var size: CGFloat = 8
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let dark = scheme == .dark
        if stale {
            Circle()
                .strokeBorder(Ink.faint, lineWidth: 1.3)
                .frame(width: size, height: size)
                .accessibilityHidden(true)
        } else {
            let fill: Color = switch tier {
            case .normal: Color(nsColor: .systemGreen)
            case .pressured: Color(nsColor: .systemOrange)
            case .held: Color.hot
            }
            Circle()
                .fill(fill)
                .overlay(
                    Circle()
                        .strokeBorder(Color.white.opacity(dark ? 0.22 : 0.18), lineWidth: 0.5)
                )
                .frame(width: size, height: size)
                .accessibilityHidden(true)
        }
    }
}

/// Flat native menu-bar Host Budget item matching `TrayView`'s unboxed provider rhythm.
private struct HostBudgetTrayPill: View {
    let budget: HostBudgetSnapshot
    let now: Date
    var staleAfter: TimeInterval = HostBudgetContract.defaultStaleAfter

    var body: some View {
        let stale = budget.isStale(now: now, staleAfter: staleAfter)
        let browserPinned = budget.mcpPool?.hasActiveBrowserSession == true
        let crit = !stale && budget.tier == .held
        HStack(spacing: 3) {
            Image(systemName: "hammer.fill")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(crit ? Color.hot : Color.primary)
            Text(budget.traySlotLabel)
                .font(.system(size: 12.5, weight: crit ? .semibold : .regular).monospacedDigit())
                .foregroundStyle(crit ? Color.hot : Color.primary)
            if browserPinned {
                Image(systemName: "macwindow")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
            }
        }
        .opacity(stale ? 0.5 : 1.0)
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityIdentifier("tray-host-budget")
        .accessibilityLabel(budget.accessibilitySummary(now: now, staleAfter: staleAfter))
    }
}

/// Read-only Host Budget card on the Limits tab matching `VendorSection`'s exact alignment spine,
/// plain-English wording, and restrained neutral palette.
private struct HostBudgetPillCard: View {
    let budget: HostBudgetSnapshot
    let now: Date
    var staleAfter: TimeInterval = HostBudgetContract.defaultStaleAfter
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let dark = scheme == .dark
        let stale = budget.isStale(now: now, staleAfter: staleAfter)
        let heldLive = !stale && budget.tier == .held
        let swapTriggeredHold = heldLive && budget.host.swapUsedGiB.isFinite && budget.host.swapUsedGiB >= 16.0

        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 7) {
                HostBudgetTierDot(tier: budget.tier, stale: stale, size: 8.5)
                    .frame(width: 18, height: 18)
                Text("Host budget")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Ink.main)
                    .lineLimit(1)
                    .fixedSize()
                    .layoutPriority(2)
                if let stateBadge = budget.nonNormalBadgeLabel {
                    let isHeld = budget.tier == .held
                    Text(stateBadge)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(
                            stale
                                ? Ink.detail
                                : (isHeld
                                    ? Ink.hot
                                    : (dark ? Color(red: 1.0, green: 0.78, blue: 0.42) : Color(red: 0.72, green: 0.36, blue: 0.02)))
                        )
                        .lineLimit(1)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(
                            Capsule(style: .continuous)
                                .fill(
                                    stale
                                        ? Color.primary.opacity(0.07)
                                        : (isHeld ? Color.hot.opacity(dark ? 0.20 : 0.13) : Color.orange.opacity(dark ? 0.18 : 0.13))
                                )
                                .overlay(
                                    Capsule(style: .continuous)
                                        .strokeBorder(
                                            stale
                                                ? Color.primary.opacity(0.14)
                                                : (isHeld ? Color.hot.opacity(0.40) : Color.orange.opacity(0.36)),
                                            lineWidth: 0.5
                                        )
                                )
                        )
                }
                Spacer(minLength: 4)
                Text(budget.freshnessLabel(now: now, staleAfter: staleAfter))
                    .font(.system(size: 11))
                    .foregroundStyle(Ink.faint)
                    .lineLimit(1)
                    .fixedSize()
            }

            HStack(alignment: .firstTextBaseline, spacing: 8) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Builds")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Ink.main)
                        .lineLimit(1)
                    Text(budget.storageSubtitleLabel)
                        .font(.system(size: 11))
                        .foregroundStyle(Ink.detail)
                        .lineLimit(1)
                }
                Spacer(minLength: 6)
                VStack(alignment: .trailing, spacing: 1) {
                    Text(budget.slotsDetailLabel)
                        .font(.system(size: 12.5, weight: .semibold).monospacedDigit())
                        .foregroundStyle(heldLive ? Ink.hot : Ink.main)
                        .lineLimit(1)
                        .fixedSize()
                    Text(budget.swapSummaryLabel)
                        .font(.system(size: 11).monospacedDigit())
                        .foregroundStyle(swapTriggeredHold ? Ink.hot : Ink.detail)
                        .lineLimit(1)
                        .fixedSize()
                }
            }
            .padding(.top, 7)
            .opacity(stale ? 0.72 : 1.0)

            if let mcpText = budget.mcpHeadlineLabel {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("MCP pool")
                        .font(.system(size: 12))
                        .foregroundStyle(Ink.main)
                        .lineLimit(1)
                        .fixedSize()
                    Spacer(minLength: 6)
                    Text(mcpText)
                        .font(.system(size: 11).monospacedDigit())
                        .foregroundStyle(Ink.detail)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .padding(.top, 6)
                .opacity(stale ? 0.72 : 1.0)
            }

            if let gatewayText = budget.gatewayHeadlineLabel {
                let gatewaySaturated = !stale && budget.gatewaySessions?.isSaturated == true
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("Gateway")
                        .font(.system(size: 12))
                        .foregroundStyle(Ink.main)
                        .lineLimit(1)
                        .fixedSize()
                    Spacer(minLength: 6)
                    Text(gatewayText)
                        .font(.system(size: 11).monospacedDigit())
                        .foregroundStyle(gatewaySaturated ? Ink.hot : Ink.detail)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .padding(.top, 6)
                .opacity(stale ? 0.72 : 1.0)
            }
        }
        .padding(EdgeInsets(top: 8, leading: 12, bottom: 9, trailing: 12))
        .accessibilityElement(children: .ignore)
        .accessibilityIdentifier("panel-host-budget-pill")
        .accessibilityLabel(budget.accessibilitySummary(now: now, staleAfter: staleAfter))
    }
}

/// CLIs that aren't installed: one quiet line, so the panel says what limitbar can read once they are.
private struct MissingRow: View {
    let vendors: [Vendor]
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Not installed").font(.system(size: 11, weight: .medium)).foregroundStyle(Ink.detail)
            Text(vendors.map { "\($0.name) (\($0.product))" }.joined(separator: " · "))
                .font(.system(size: 11)).foregroundStyle(Ink.faint).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(EdgeInsets(top: 8, leading: 12, bottom: 9, trailing: 12))
    }
}

private struct MeterRow: View {
    enum Style { case primary, normal, quiet }
    let window: Window
    let vendor: Vendor
    let style: Style
    var displayTitle: String? = nil
    var showPeriodInReset: Bool = false

    var body: some View {
        let due = window.resetPassed
        let hot = !due && (window.used ?? 0) >= 90
        HStack(alignment: .center, spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text(displayTitle ?? window.label).lineLimit(1).truncationMode(.tail)
                    .font(.system(size: 12, weight: style == .primary ? .medium : .regular))
                    .foregroundStyle(style == .quiet ? Ink.detail : Ink.main)
                Text(resetText(due)).font(.system(size: 11)).foregroundStyle(Ink.detail)
                    .lineLimit(2).fixedSize(horizontal: false, vertical: true)    // the reset time is never cut off
            }
            .frame(width: 118, alignment: .leading)
            if !due {
                Track(fraction: (window.used ?? 0) / 100, height: style == .quiet ? 4 : 5, vendor: vendor, hot: hot)
            } else {
                Spacer()
            }
            Text(due || window.used == nil ? "—" : percentText(window.used) + "%")
                .font(.system(size: style == .primary ? 14 : style == .quiet ? 12 : 13,
                              weight: style == .primary ? .semibold : .medium).monospacedDigit())
                .foregroundStyle(hot ? Ink.hot : due ? Ink.detail : Ink.main)
                .lineLimit(1).fixedSize()
                .frame(width: 44, alignment: .trailing)
        }
    }

    private func resetText(_ due: Bool) -> String {
        if due { return "reset — awaiting update" }
        let kind = showPeriodInReset ? (window.short == "5h" ? "5-hour · " : "week · ") : ""
        guard let r = window.resetsAt else { return kind.isEmpty ? "" : String(kind.dropLast(3)) }
        let f = DateFormatter()
        if window.resetDateOnly == true {           // the vendor gave a day, not a time: never invent one
            f.dateFormat = "EEE d MMM"
            return "resets " + f.string(from: r)
        }
        f.dateFormat = Calendar.current.isDateInToday(r) ? "h:mm a" : "EEE h:mm a"
        return kind + (vendor == .grok ? "ends " : "resets ") + f.string(from: r)
    }
}

private struct Track: View {
    let fraction: Double
    let height: CGFloat
    let vendor: Vendor
    let hot: Bool

    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.primary.opacity(0.14))
                    .overlay(
                        Capsule()
                            .strokeBorder(Color.white.opacity(0.16), lineWidth: 0.5)
                    )
                fill
                    .overlay(
                        Capsule()
                            .strokeBorder(
                                LinearGradient(
                                    colors: [Color.white.opacity(0.38), Color.clear],
                                    startPoint: .top,
                                    endPoint: .bottom
                                ),
                                lineWidth: 0.5
                            )
                    )
                    .frame(width: max(fraction > 0 ? height : 0, g.size.width * min(1, max(0, fraction))))
                    .animation(.spring(response: 0.38, dampingFraction: 0.68), value: fraction)
            }
        }
        .frame(height: height)
    }

    @ViewBuilder private var fill: some View {
        if hot { Capsule().fill(Color.hot) }
        else {
            switch vendor {
            case .claude, .duet: Capsule().fill(Color.claude)
            case .gemini: Capsule().fill(Color.geminiGradient)
            default: Capsule().fill(Ink.vendor(vendor))
            }
        }
    }
}



/// A balance outside the quota windows: a bar only when the vendor gave both balance and total.
private struct ExtraRow: View {
    let extra: Extra
    let vendor: Vendor

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text(extra.label).font(.system(size: 11)).foregroundStyle(Ink.detail).lineLimit(1)
                Text([extra.value, extra.footnote].compactMap { $0 }.joined(separator: " · "))
                    .font(.system(size: 11)).foregroundStyle(Ink.detail).lineLimit(2).fixedSize(horizontal: false, vertical: true)
            }
            .frame(width: extra.used == nil ? nil : 118, alignment: .leading)
            if let u = extra.used {
                Track(fraction: u / 100, height: 4, vendor: vendor, hot: u >= 90)
                Text(percentText(u) + "%").font(.system(size: 12).monospacedDigit()).foregroundStyle(Ink.detail)
                    .frame(width: 40, alignment: .trailing)
            } else {
                Spacer(minLength: 0)
            }
        }
    }
}

/// Providers: turn each on or off, choose which show in the menu bar, sign in to the web providers.
private struct ProvidersPage: View {
    @ObservedObject var store: Store
    @ObservedObject var ui: PanelState
    private struct AccountRemoval: Identifiable {
        let vendor: Vendor
        let id: ProviderAccountID
    }
    @State private var removal: AccountRemoval?
    @State private var tick = 0          // redraw after a toggle (settings live in UserDefaults)

    var body: some View {
        let _ = tick
        VStack(spacing: PanelSurface.cardSpacing) {
            VStack(spacing: 0) {
                let providers = Vendor.allCases.filter { $0 != .duet }
                ForEach(providers, id: \.self) { v in
                    if v != providers.first { Hairline().padding(.leading, 36) }
                    if v.allowsAdditionalAccounts { webAccountRow(v) } else { row(v) }
                }
                if let issue = store.accountIssue {
                    Text(issue).font(.system(size: 11)).foregroundStyle(.orange).padding(8)
                }
            }
            .panelCard()
            VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text("In the menu bar").font(.system(size: 12, weight: .medium))
                Spacer(minLength: 4)
                Toggle("Reset times", isOn: $store.barResetTimes)
                    .frame(width: 82, alignment: .leading)
                    .help("Time until each limit in the menu bar resets")
                Toggle("Banked reset", isOn: $store.barBankedReset)
                    .frame(width: 88, alignment: .leading)
                    .help("Time until your next banked reset expires")
            }
            .toggleStyle(CircularCheckboxStyle(size: 12.5)).font(.system(size: 10.5))
            .padding(EdgeInsets(top: 7, leading: 12, bottom: 7, trailing: 12))
            Hairline()
            HStack(spacing: 8) {
                Text("Host budget").font(.system(size: 12, weight: .medium))
                Spacer(minLength: 4)
                Toggle("In Limits", isOn: $store.panelHostBudget)
                    .frame(width: 82, alignment: .leading)
                    .help("Read-only build slots, storage, swap pressure and heavy MCP pool state on Limits")
                Toggle("In menu bar", isOn: $store.barHostBudget)
                    .frame(width: 88, alignment: .leading)
                    .help("Compact build-slot and active-browser indicator in the menu bar")
            }
            .toggleStyle(CircularCheckboxStyle(size: 12.5)).font(.system(size: 10.5))
            .padding(EdgeInsets(top: 7, leading: 12, bottom: 7, trailing: 12))
            Hairline()
            HStack(spacing: 10) {
                Text("Panel look").font(.system(size: 12, weight: .medium))
                Spacer(minLength: 4)
                Segmented(items: [(PanelState.Look.clear, "Clear", nil),
                                  (PanelState.Look.glass, "Glass", nil),
                                  (PanelState.Look.solid, "Solid", nil)],
                          selection: $ui.look, height: 20, font: 11)
                    .fixedSize()
                    .help("Clear is ultra-transparent, Glass is frosted, Solid is opaque")
            }
            .padding(EdgeInsets(top: 5, leading: 12, bottom: 5, trailing: 10))
            Hairline()
            HStack(spacing: 10) {
                Text("Rainbow edge").font(.system(size: 12, weight: .medium))
                Spacer(minLength: 4)
                LiquidGlassSwitch(isOn: $ui.edgeGlow, label: "Rainbow edge")
                    .help("Optional prismatic rim around the panel perimeter")
            }
            .padding(EdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 10))
            Hairline()
            Text("Muse, Devin and Gemini are read from their own sites in a private Roomies web session; nothing is taken from your browser.")
                .font(.system(size: 10)).foregroundStyle(Ink.faint).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading).padding(EdgeInsets(top: 7, leading: 12, bottom: 7, trailing: 12))
            HStack {
                Spacer()
                FooterButton(title: "Acknowledgements…") { AcknowledgementsWindow.show() }
            }
            .padding(EdgeInsets(top: 0, leading: 12, bottom: 6, trailing: 8))
            }
            .panelCard()
        }
        .alert(item: $removal) { target in
            Alert(title: Text("Remove \(store.accountLabel(target.vendor, id: target.id))?"),
                  message: Text("This clears this account’s Roomies web session and quota."),
                  primaryButton: .destructive(Text("Remove")) { store.signOut(target.vendor, account: target.id, remove: true) },
                  secondaryButton: .cancel())
        }
    }

    private func webAccountRow(_ v: Vendor) -> some View {
        let id = store.accounts.selected(for: v)
        let entries = store.accounts.accounts(for: v)
        let on = ProviderSettings.enabled(v, account: id)
        let reading = store.snapshot(v, account: id)
        let signedIn = ProviderSettings.signedIn(v, account: id)
        let connected = signedIn && reading?.state != .expired && reading?.state != .signedOut
        let pool = entries.first { $0.id == id }?.sharedPool
        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                VendorMark(vendor: v).frame(width: 16, height: 16)
                VStack(alignment: .leading, spacing: 1) {
                    Text(store.accountLabel(v, id: id)).font(.system(size: 12, weight: .medium)).lineLimit(1)
                    Text(webAccountStatus(reading, enabled: on, signedIn: signedIn))
                        .font(.system(size: 10)).foregroundStyle(Ink.detail).lineLimit(1)
                }
                Spacer(minLength: 4)
                if !connected {
                    FooterButton(title: signedIn ? "Reconnect" : "Sign in…") { store.openAccount(v, id: id) }
                }
                Menu {
                    ForEach(entries) { account in
                        Button {
                            store.selectAccount(account.id, for: v)
                        } label: {
                            if account.id == id { Label(account.nickname, systemImage: "checkmark") }
                            else { Text(account.nickname) }
                        }
                    }
                    Divider()
                    Button("Add account…") { store.addAccount(for: v) }
                    if entries.count > 1 {
                        Menu("Billing pool") {
                            Button("Independent allowance") { store.setPool(v, id: id, sharedWith: nil) }
                            ForEach(entries.filter { $0.id != id }) { other in
                                Button {
                                    store.setPool(v, id: id, sharedWith: other.id)
                                } label: {
                                    if let pool, other.sharedPool == pool {
                                        Label("Shared with \(other.nickname)", systemImage: "checkmark")
                                    } else {
                                        Text("Share with \(other.nickname)")
                                    }
                                }
                            }
                        }
                    }
                    if signedIn { Button("Sign out", role: .destructive) { store.signOut(v, account: id) } }
                    if signedIn || on || id.slot != nil {
                        Button("Remove account…", role: .destructive) { removal = AccountRemoval(vendor: v, id: id) }
                    }
                } label: {
                    Image(systemName: "ellipsis.circle").font(.system(size: 14))
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .accessibilityLabel("\(v.name) accounts")
                LiquidGlassSwitch(isOn: Binding(get: { on }, set: {
                    ProviderSettings.setEnabled(v, $0, account: id)
                    store.settingsChanged(v, account: id)
                    tick += 1
                }), label: store.accountLabel(v, id: id))
            }
            if on {
                HStack(spacing: 14) {
                    Toggle("In menu bar", isOn: Binding(get: { ProviderSettings.inBar(v, account: id) }, set: {
                        ProviderSettings.setInBar(v, $0, account: id)
                        store.objectWillChange.send()
                        tick += 1
                    }))
                    Toggle("Gives resets?", isOn: Binding(get: { ProviderSettings.givesResets(v, account: id) }, set: {
                        ProviderSettings.setGivesResets(v, $0, account: id)
                        store.objectWillChange.send()
                        tick += 1
                    }))
                    if pool != nil, entries.filter({ $0.sharedPool == pool }).count > 1 {
                        Text("Shared pool").font(.system(size: 10)).foregroundStyle(Ink.detail)
                    }
                }
                .toggleStyle(CircularCheckboxStyle(size: 12.5))
                .font(.system(size: 10.5))
                .foregroundStyle(Ink.detail)
                .padding(.leading, 24)
            }
        }
        .padding(EdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 10))
    }

    private func webAccountStatus(_ snapshot: Snapshot?, enabled: Bool, signedIn: Bool) -> String {
        guard enabled else { return signedIn ? "Paused" : "Not signed in" }
        switch snapshot?.state {
        case .expired: return "Session expired"
        case .signedOut: return "Signed out"
        case .failed: return "Couldn’t read"
        case .ok: return snapshot.flatMap { $0.plan.isEmpty ? nil : $0.plan } ?? "Connected"
        default: return signedIn ? "Waiting for quota" : "Not signed in"
        }
    }

    private func row(_ v: Vendor) -> some View {
        let on = ProviderSettings.enabled(v)
        let showDuetAuth = v == .claude && ProviderSettings.duetPromoActive()
        let st = status(v)
        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                VendorMark(vendor: v).frame(width: 16, height: 16)
                VStack(alignment: .leading, spacing: 0) {
                    Text(v.name).font(.system(size: 12, weight: .medium)).lineLimit(1)
                    if !st.isEmpty {
                        Text(st).font(.system(size: 10)).foregroundStyle(Ink.detail).lineLimit(1)
                    }
                }
                Spacer(minLength: 4)
                if showDuetAuth {
                    let lapsed = store.snaps[.duet]?.state == .expired
                        || (ProviderSettings.signedIn(.duet) && store.snaps[.duet]?.state == .signedOut)
                    if lapsed && on {
                        SignInAlertButton(title: "Sign in again for Duet", tint: store.snaps[.duet]?.state == .expired ? .red : .orange) {
                            SignInWindow.show(.duet) { store.refreshOne(.duet); tick += 1 }
                        }
                    } else if ProviderSettings.signedIn(.duet) {
                        FooterButton(title: "Sign out Duet") { store.signOut(.duet); tick += 1 }
                            .help("Sign out of claude.ai (Duet promotional credit)")
                    } else {
                        FooterButton(title: "Duet sign in…") { SignInWindow.show(.duet) { store.refreshOne(.duet); tick += 1 } }
                            .help("Sign in to claude.ai to show the Duet promotional credit bar")
                    }
                }
                LiquidGlassSwitch(
                    isOn: Binding(get: { on }, set: { ProviderSettings.setEnabled(v, $0); store.settingsChanged(v); tick += 1 }),
                    label: v.name
                )
            }
            if on {
                HStack(spacing: 14) {
                    Toggle("In menu bar", isOn: Binding(get: { ProviderSettings.inBar(v) },
                                                        set: { ProviderSettings.setInBar(v, $0); store.settingsChanged(v); tick += 1 }))
                    Toggle("Gives resets?", isOn: Binding(get: { ProviderSettings.givesResets(v) },
                                                          set: { ProviderSettings.setGivesResets(v, $0); store.objectWillChange.send(); tick += 1 }))
                        .help("Shows a + button next to \(v.name) on Limits to add a banked reset")
                }
                .toggleStyle(CircularCheckboxStyle(size: 12.5))
                .font(.system(size: 10.5))
                .foregroundStyle(Ink.detail)
                .padding(.leading, 24)
            }
        }
        .padding(EdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 10))
    }

    private func status(_ v: Vendor) -> String {
        guard ProviderSettings.enabled(v) else { return "Off" }
        let base: String
        switch store.snaps[v]?.state {
        case .ok?: base = ""
        case .missing?: base = "\(v.cli) not installed"
        case .untrusted?: base = "Not run — unsafe install"
        case .signedOut?: base = "Signed out"
        case .expired?: base = "Session expired"
        case .failed?: base = "Couldn't read"
        case .disabled?: base = "Off"
        case nil: base = v.kind == .web && !ProviderSettings.signedIn(v) ? "Not signed in" : ""
        }
        if v == .claude, ProviderSettings.duetPromoActive(), store.snaps[.duet]?.state == .expired {
            return base.isEmpty ? "Duet session expired" : "\(base) · Duet expired"
        }
        return base
    }
}
