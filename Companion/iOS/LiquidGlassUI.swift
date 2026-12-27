import LimitBarKit
import PhotosUI
import SwiftUI
import UIKit

// MARK: - Brand colors matching Mac panel

extension Color {
    static let roomClaude = Color(red: 0xD9 / 255, green: 0x77 / 255, blue: 0x57 / 255)
    static let roomCodex = Color(red: 0x45 / 255, green: 0xA8 / 255, blue: 0x82 / 255)
    static let roomCopilot = Color(red: 0x2F / 255, green: 0x6F / 255, blue: 0xEB / 255)
    static let roomKiro = Color(red: 0x7C / 255, green: 0x3A / 255, blue: 0xED / 255)
    static let roomGrokBot = Color(red: 0x6D / 255, green: 0x28 / 255, blue: 0xD9 / 255)
    static let roomAmp = Color(red: 0xE1 / 255, green: 0x1D / 255, blue: 0x48 / 255)
    static let roomCursor = Color(red: 0x0D / 255, green: 0x94 / 255, blue: 0x88 / 255)
    static let roomOpenRouter = Color(red: 0x4F / 255, green: 0x46 / 255, blue: 0xE5 / 255)
    static let roomHot = Color(uiColor: .systemRed)
    static let roomGeminiGradient = LinearGradient(
        colors: [
            Color(red: 0x3D / 255, green: 0x8B / 255, blue: 1.0),
            Color(red: 0xB0 / 255, green: 0x6B / 255, blue: 0xDB / 255),
        ],
        startPoint: .leading,
        endPoint: .trailing
    )
}

// MARK: - Appearance & Home Screen Screenshot Overlay Store

@MainActor
final class PhoneAppearanceStore: ObservableObject {
    static let shared = PhoneAppearanceStore()

    enum Look: String, CaseIterable {
        case clear, glass, solid

        var title: String {
            switch self {
            case .clear: return "Clear"
            case .glass: return "Glass"
            case .solid: return "Solid"
            }
        }
    }

    @Published var look: Look {
        didSet { defaults.set(look.rawValue, forKey: "phone.glassLook") }
    }
    @Published var useHomeScreenshot: Bool {
        didSet { defaults.set(useHomeScreenshot, forKey: "phone.useHomeScreenshot") }
    }
    @Published var rainbowEdge: Bool {
        didSet { defaults.set(rainbowEdge, forKey: "phone.rainbowEdge") }
    }
    @Published private(set) var givesResetsIDs: Set<String>
    @Published private(set) var homeScreenshot: UIImage?

    private let defaults = UserDefaults.standard
    private let givesResetsKey = "phone.givesResets.v1"

    private static var screenshotURL: URL {
        CompanionConfig.sharedDirectory.appendingPathComponent("homescreen-overlay.jpg")
    }

    private init() {
        let savedLook = defaults.string(forKey: "phone.glassLook").flatMap(Look.init(rawValue:)) ?? .glass
        look = savedLook
        useHomeScreenshot = defaults.object(forKey: "phone.useHomeScreenshot") == nil
            ? true
            : defaults.bool(forKey: "phone.useHomeScreenshot")
        rainbowEdge = defaults.bool(forKey: "phone.rainbowEdge")
        if let saved = defaults.stringArray(forKey: givesResetsKey) {
            givesResetsIDs = Set(saved)
        } else {
            givesResetsIDs = [ProviderID.claude.rawValue, ProviderID.codex.rawValue]
        }

        if let data = try? Data(contentsOf: Self.screenshotURL), let img = UIImage(data: data) {
            homeScreenshot = img
        }

        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        if let idx = args.firstIndex(of: "-RoomiesLook"), idx + 1 < args.count,
           let overrideLook = Look(rawValue: args[idx + 1]) {
            look = overrideLook
        }
        if args.contains("-RoomiesRainbow") {
            rainbowEdge = true
        }
        if let idx = args.firstIndex(of: "-RoomiesHomeScreenshot"), idx + 1 < args.count {
            let path = args[idx + 1]
            if let data = try? Data(contentsOf: URL(fileURLWithPath: path)), let img = UIImage(data: data) {
                homeScreenshot = img
                useHomeScreenshot = true
            }
        }
        #endif
    }

    var isShowingHomeOverlay: Bool {
        useHomeScreenshot && homeScreenshot != nil && look != .solid
    }

    func givesResets(_ id: ProviderID) -> Bool {
        givesResetsIDs.contains(id.rawValue)
    }

    func setGivesResets(_ id: ProviderID, _ on: Bool) {
        if on {
            givesResetsIDs.insert(id.rawValue)
        } else {
            givesResetsIDs.remove(id.rawValue)
        }
        defaults.set(Array(givesResetsIDs).sorted(), forKey: givesResetsKey)
    }

    func saveHomeScreenshotData(_ data: Data) {
        guard let original = UIImage(data: data) else { return }
        let maxDim: CGFloat = 2622
        let size = original.size
        let scale = min(1.0, maxDim / max(size.width, size.height, 1))
        let rendered: UIImage
        if scale < 1.0 {
            let target = CGSize(width: floor(size.width * scale), height: floor(size.height * scale))
            let renderer = UIGraphicsImageRenderer(size: target)
            rendered = renderer.image { _ in original.draw(in: CGRect(origin: .zero, size: target)) }
        } else {
            rendered = original
        }
        if let jpeg = rendered.jpegData(compressionQuality: 0.88) {
            try? jpeg.write(to: Self.screenshotURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        }
        homeScreenshot = rendered
        useHomeScreenshot = true
    }

    func clearHomeScreenshot() {
        try? FileManager.default.removeItem(at: Self.screenshotURL)
        homeScreenshot = nil
        useHomeScreenshot = false
    }
}

// MARK: - Full-Screen Backdrop (Default Liquid Glass OR Home Screen Screenshot Overlay)

struct PhoneBackdropView: View {
    @ObservedObject var appearance = PhoneAppearanceStore.shared
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let dark = scheme == .dark
        let effectiveLook: PhoneAppearanceStore.Look = reduceTransparency ? .solid : appearance.look

        ZStack {
            if effectiveLook == .solid {
                Color(uiColor: .systemGroupedBackground)
            } else if appearance.useHomeScreenshot, let shot = appearance.homeScreenshot {
                GeometryReader { geo in
                    Image(uiImage: shot)
                        .resizable()
                        .scaledToFill()
                        .frame(width: geo.size.width, height: geo.size.height)
                        .clipped()
                }
                .overlay(
                    // Subtle optical tint so cards read like floating Liquid Glass directly over Home Screen icons
                    (dark ? Color.black : Color.white)
                        .opacity(effectiveLook == .clear ? (dark ? 0.16 : 0.10) : (dark ? 0.28 : 0.18))
                )
                .overlay(alignment: .top) {
                    // Gently mask the screenshot's baked-in status bar time/battery so the live status bar never doubles up
                    Rectangle()
                        .fill(.ultraThinMaterial)
                        .frame(height: 62)
                        .mask(
                            LinearGradient(
                                stops: [
                                    .init(color: .black, location: 0.0),
                                    .init(color: .black, location: 0.72),
                                    .init(color: .clear, location: 1.0),
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                }
            } else {
                // Default Liquid Glass ambient canvas
                ZStack {
                    LinearGradient(
                        colors: dark
                            ? [
                                Color(red: 0.06, green: 0.07, blue: 0.12),
                                Color(red: 0.09, green: 0.10, blue: 0.17),
                                Color(red: 0.05, green: 0.06, blue: 0.10),
                            ]
                            : [
                                Color(red: 0.90, green: 0.93, blue: 0.98),
                                Color(red: 0.94, green: 0.95, blue: 0.99),
                                Color(red: 0.88, green: 0.91, blue: 0.97),
                            ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                    // Soft optical refraction pools so Liquid Glass cards have depth even without a screenshot
                    RadialGradient(
                        colors: [
                            Color.roomClaude.opacity(dark ? 0.22 : 0.16),
                            Color.clear,
                        ],
                        center: .topLeading,
                        startRadius: 20,
                        endRadius: 340
                    )
                    RadialGradient(
                        colors: [
                            Color(red: 0.32, green: 0.56, blue: 1.0).opacity(dark ? 0.22 : 0.18),
                            Color.clear,
                        ],
                        center: .bottomTrailing,
                        startRadius: 20,
                        endRadius: 360
                    )
                    RadialGradient(
                        colors: [
                            Color.roomCodex.opacity(dark ? 0.14 : 0.10),
                            Color.clear,
                        ],
                        center: .center,
                        startRadius: 10,
                        endRadius: 300
                    )
                }
            }

            if appearance.rainbowEdge && effectiveLook != .solid {
                PhoneRainbowEdgeRim(dark: dark, reduceMotion: reduceMotion)
            }
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}

private struct PhoneRainbowEdgeRim: View {
    let dark: Bool
    let reduceMotion: Bool

    private static let prism: [Color] = [
        Color(red: 1.00, green: 0.38, blue: 0.54),
        Color(red: 0.72, green: 0.42, blue: 1.00),
        Color(red: 0.22, green: 0.74, blue: 0.98),
        Color(red: 0.20, green: 0.86, blue: 0.62),
        Color(red: 0.98, green: 0.76, blue: 0.18),
        Color(red: 1.00, green: 0.52, blue: 0.32),
        Color(red: 1.00, green: 0.38, blue: 0.54),
    ]

    var body: some View {
        if reduceMotion {
            rim(angle: 18)
        } else {
            TimelineView(.animation) { ctx in
                let angle = (ctx.date.timeIntervalSinceReferenceDate * 24.0).truncatingRemainder(dividingBy: 360)
                rim(angle: angle)
            }
        }
    }

    private func rim(angle: Double) -> some View {
        let shape = ContainerRelativeShape()
        let spectrum = AngularGradient(colors: Self.prism, center: .center, angle: .degrees(angle))
        return ZStack {
            shape.strokeBorder(spectrum, lineWidth: 7).opacity(dark ? 0.14 : 0.10)
            shape.strokeBorder(spectrum, lineWidth: 3.5).opacity(dark ? 0.32 : 0.24)
            shape.strokeBorder(spectrum, lineWidth: 1.6).opacity(dark ? 0.82 : 0.72)
        }
        .drawingGroup()
        .allowsHitTesting(false)
    }
}

// MARK: - Liquid Glass Card Surface

struct PhoneGlassCardModifier: ViewModifier {
    var cornerRadius: CGFloat = 20
    @ObservedObject private var appearance = PhoneAppearanceStore.shared
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
        let dark = scheme == .dark
        let effectiveLook: PhoneAppearanceStore.Look = reduceTransparency ? .solid : appearance.look
        let overHome = appearance.isShowingHomeOverlay
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)

        content
            .background {
                switch effectiveLook {
                case .solid:
                    shape
                        .fill(Color(uiColor: .secondarySystemGroupedBackground))
                        .overlay(
                            shape.strokeBorder(
                                dark ? Color.white.opacity(0.09) : Color.black.opacity(0.07),
                                lineWidth: 0.5
                            )
                        )
                        .shadow(color: Color.black.opacity(dark ? 0.18 : 0.04), radius: 4, y: 1.5)
                case .glass:
                    ZStack {
                        shape.fill(overHome ? .ultraThinMaterial : .thinMaterial)
                        shape.fill(
                            LinearGradient(
                                colors: dark
                                    ? [Color.white.opacity(overHome ? 0.10 : 0.08), Color.black.opacity(overHome ? 0.18 : 0.08)]
                                    : [Color.white.opacity(overHome ? 0.44 : 0.56), Color.white.opacity(overHome ? 0.18 : 0.28)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        shape.strokeBorder(
                            LinearGradient(
                                stops: [
                                    .init(color: Color.white.opacity(dark ? 0.36 : 0.85), location: 0),
                                    .init(color: Color.white.opacity(dark ? 0.08 : 0.24), location: 0.48),
                                    .init(color: Color.white.opacity(dark ? 0.20 : 0.52), location: 1),
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            lineWidth: 0.8
                        )
                    }
                    .shadow(color: Color.black.opacity(dark ? 0.28 : 0.10), radius: 10, y: 4)
                case .clear:
                    ZStack {
                        shape.fill(.ultraThinMaterial).opacity(overHome ? 0.72 : 0.68)
                        shape.fill(dark ? Color.black.opacity(overHome ? 0.34 : 0.18) : Color.white.opacity(overHome ? 0.34 : 0.24))
                        shape.strokeBorder(
                            LinearGradient(
                                stops: [
                                    .init(color: Color.white.opacity(dark ? 0.44 : 0.88), location: 0),
                                    .init(color: Color.white.opacity(dark ? 0.14 : 0.32), location: 0.5),
                                    .init(color: Color.white.opacity(dark ? 0.28 : 0.62), location: 1),
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            lineWidth: 0.85
                        )
                    }
                    .shadow(color: Color.black.opacity(dark ? 0.26 : 0.08), radius: 8, y: 3)
                }
            }
    }
}

extension View {
    func phoneGlassCard(cornerRadius: CGFloat = 20) -> some View {
        modifier(PhoneGlassCardModifier(cornerRadius: cornerRadius))
    }
}

// MARK: - 120 FPS Bouncy Liquid Glass Segmented Slider

private struct PhoneSegmentBoundsKey: PreferenceKey {
    static let defaultValue: [Int: Anchor<CGRect>] = [:]
    static func reduce(value: inout [Int: Anchor<CGRect>], nextValue: () -> [Int: Anchor<CGRect>]) {
        value.merge(nextValue(), uniquingKeysWith: { $1 })
    }
}

struct PhoneSegmented<T: Hashable>: View {
    let items: [(T, String, String?)]
    @Binding var selection: T
    var height: CGFloat = 34
    var font: CGFloat = 13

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
        let trackRadius: CGFloat = height / 2 + 3
        let pillRadius: CGFloat = height / 2
        let activeIdx = previewIndex ?? selectedIndex

        HStack(spacing: 2) {
            ForEach(Array(items.enumerated()), id: \.offset) { idx, item in
                let (value, title, symbol) = item
                let on = idx == activeIdx
                HStack(spacing: 5) {
                    if let s = symbol {
                        Image(systemName: s).font(.system(size: font - 1.5, weight: .semibold))
                    }
                    Text(title).font(.system(size: font, weight: on ? .semibold : .medium))
                }
                .foregroundStyle(on ? Color.primary : Color.secondary)
                .frame(maxWidth: symbol == nil ? nil : .infinity)
                .padding(.horizontal, symbol == nil ? 12 : 4)
                .frame(height: height)
                .contentShape(Rectangle())
                .anchorPreference(key: PhoneSegmentBoundsKey.self, value: .bounds) { [idx: $0] }
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
                .accessibilityAction {
                    withAnimation(.spring(response: 0.30, dampingFraction: 0.62)) { selection = value }
                }
            }
        }
        .backgroundPreferenceValue(PhoneSegmentBoundsKey.self) { anchors in
            GeometryReader { geo in
                if let anchor = anchors[selectedIndex] {
                    let rect = geo[anchor]
                    let active = pressing || dragging
                    let scaleX: CGFloat = active ? 1.04 : (stretching ? 1.05 : 1.0)
                    let scaleY: CGFloat = active ? 1.07 : (stretching ? 0.95 : 1.0)
                    let pill = RoundedRectangle(cornerRadius: pillRadius, style: .continuous)

                    ZStack {
                        pill.fill(
                            LinearGradient(
                                colors: dark
                                    ? [Color.white.opacity(active ? 0.30 : 0.22), Color.white.opacity(active ? 0.16 : 0.11)]
                                    : [Color.white.opacity(active ? 0.98 : 0.92), Color.white.opacity(active ? 0.82 : 0.72)],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                        pill.inset(by: 0.6).strokeBorder(
                            LinearGradient(
                                stops: [
                                    .init(color: Color.white.opacity(dark ? 0.50 : 0.96), location: 0),
                                    .init(color: Color.white.opacity(dark ? 0.12 : 0.30), location: 0.5),
                                    .init(color: Color.white.opacity(dark ? 0.28 : 0.70), location: 1),
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            lineWidth: 0.75
                        )
                    }
                    .shadow(color: Color.black.opacity(dark ? 0.26 : 0.10), radius: active ? 6 : 3, y: 1.5)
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
        .overlayPreferenceValue(PhoneSegmentBoundsKey.self) { anchors in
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
                                if abs(value.translation.width) >= 4 || dragging {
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
        .background {
            RoundedRectangle(cornerRadius: trackRadius, style: .continuous)
                .fill(.ultraThinMaterial)
                .overlay(
                    RoundedRectangle(cornerRadius: trackRadius, style: .continuous)
                        .fill(dark ? Color.white.opacity(0.06) : Color.black.opacity(0.05))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: trackRadius, style: .continuous)
                        .strokeBorder(Color.white.opacity(dark ? 0.18 : 0.45), lineWidth: 0.7)
                )
        }
        .accessibilityElement(children: .contain)
    }
}

// MARK: - Circular Liquid Glass Tickbox, Switch, Plus Button, Marks, Dots & Bars

struct PhoneCircularCheckboxStyle: ToggleStyle {
    var size: CGFloat = 18

    func makeBody(configuration: Configuration) -> some View {
        CircularBody(configuration: configuration, size: size)
    }

    private struct CircularBody: View {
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
                HStack(spacing: 8) {
                    ZStack {
                        Circle()
                            .fill(
                                on
                                    ? Color.accentColor.opacity(dark ? 0.90 : 0.95)
                                    : (dark ? Color.white.opacity(0.09) : Color.black.opacity(0.06))
                            )
                            .overlay(
                                Circle()
                                    .strokeBorder(
                                        on
                                            ? Color.white.opacity(0.32)
                                            : (dark ? Color.white.opacity(0.32) : Color.black.opacity(0.24)),
                                        lineWidth: on ? 0.6 : 1.1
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

struct PhoneLiquidGlassSwitch: View {
    @Binding var isOn: Bool
    var label: String = ""
    @Environment(\.colorScheme) private var scheme
    @State private var pressing = false
    @State private var dragging = false
    @State private var dragProgress: CGFloat? = nil

    private let trackWidth: CGFloat = 46
    private let trackHeight: CGFloat = 26
    private let inset: CGFloat = 2.5

    var body: some View {
        let dark = scheme == .dark
        let progress = dragProgress ?? (isOn ? 1 : 0)
        let active = pressing || dragging
        let thumbHeight: CGFloat = trackHeight - inset * 2
        let thumbWidth: CGFloat = active ? thumbHeight + 4.5 : thumbHeight
        let travel = trackWidth - inset * 2 - thumbWidth
        let thumbX = inset + travel * progress
        let lit = progress > 0.5

        ZStack(alignment: .leading) {
            Capsule(style: .continuous)
                .fill(
                    lit
                        ? Color.accentColor.opacity(dark ? 0.72 : 0.88)
                        : (dark ? Color.white.opacity(0.14) : Color.black.opacity(0.10))
                )
                .overlay(
                    Capsule(style: .continuous)
                        .strokeBorder(
                            lit
                                ? Color.white.opacity(0.30)
                                : (dark ? Color.white.opacity(0.16) : Color.black.opacity(0.10)),
                            lineWidth: 0.6
                        )
                )
                .frame(width: trackWidth, height: trackHeight)

            Capsule(style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [Color.white.opacity(0.98), Color.white.opacity(0.86)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .shadow(color: Color.black.opacity(dark ? 0.30 : 0.16), radius: active ? 3 : 2, y: 1)
                .frame(width: thumbWidth, height: thumbHeight)
                .scaleEffect(y: active ? 1.05 : 1.0)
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
                    if abs(value.translation.width) >= 4 || dragging {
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

/// Small circular clear/grey/black Liquid Glass `+` button matching Mac V22/V23.
struct PhoneGlassPlusButton: View {
    let providerName: String
    let action: () -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let dark = scheme == .dark
        Button(action: action) {
            ZStack {
                Circle()
                    .fill(
                        LinearGradient(
                            colors: dark
                                ? [Color.white.opacity(0.14), Color.black.opacity(0.28)]
                                : [Color.white.opacity(0.70), Color.black.opacity(0.10)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .overlay(
                        Circle()
                            .strokeBorder(
                                LinearGradient(
                                    colors: dark
                                        ? [Color.white.opacity(0.32), Color.white.opacity(0.08)]
                                        : [Color.black.opacity(0.18), Color.black.opacity(0.06)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ),
                                lineWidth: 0.65
                            )
                    )
                    .shadow(color: Color.black.opacity(dark ? 0.24 : 0.10), radius: 2, y: 1)
                Image(systemName: "plus")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(dark ? Color.white.opacity(0.84) : Color.black.opacity(0.70))
            }
            .frame(width: 22, height: 22)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Add \(providerName) reset")
    }
}

/// 4-color readiness status dot: white (far), green (ok time), yellow (get ready), red (use now).
struct PhoneReadinessDot: View {
    let readiness: BankedReset.Readiness
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let dark = scheme == .dark
        let fill: Color = switch readiness {
        case .far: Color.white
        case .goodTime: Color(uiColor: .systemGreen)
        case .getReady: Color(uiColor: .systemYellow)
        case .useNow: Color.roomHot
        }
        Circle()
            .fill(fill)
            .overlay(
                Circle()
                    .strokeBorder(
                        readiness == .far
                            ? Color.black.opacity(0.26)
                            : Color.white.opacity(dark ? 0.26 : 0.20),
                        lineWidth: 0.65
                    )
            )
            .shadow(color: readiness == .useNow ? Color.roomHot.opacity(0.45) : Color.black.opacity(0.14),
                    radius: readiness == .useNow ? 3 : 1, y: 0.5)
            .frame(width: 8.5, height: 8.5)
            .accessibilityLabel(readiness.accessibilityDescription)
    }
}

/// Crisp brand vector marks matching the Mac panel (orange Claude, Gemini gradient, Codex, Grok, Muse, Devin).
struct PhoneVendorMark: View {
    let id: ProviderID
    var size: CGFloat = 20

    var body: some View {
        Group {
            switch id {
            case .claude, .duet:
                Image("mark-claude")
                    .renderingMode(.template)
                    .resizable()
                    .scaledToFit()
                    .foregroundStyle(Color.roomClaude)
            case .codex:
                Image("mark-openai")
                    .renderingMode(.template)
                    .resizable()
                    .scaledToFit()
                    .foregroundStyle(Color.primary)
            case .gemini:
                Image("mark-gemini")
                    .renderingMode(.template)
                    .resizable()
                    .scaledToFit()
                    .foregroundStyle(Color.roomGeminiGradient)
            case .geminiApp:
                Image("mark-gemini-app")
                    .renderingMode(.original)
                    .resizable()
                    .scaledToFit()
            case .grok:
                Image("mark-xai")
                    .renderingMode(.template)
                    .resizable()
                    .scaledToFit()
                    .foregroundStyle(Color.primary)
            case .grokBot:
                Image("mark-grokbot")
                    .renderingMode(.template)
                    .resizable()
                    .scaledToFit()
                    .foregroundStyle(Color.roomGrokBot)
            case .copilot:
                Image("mark-copilot")
                    .renderingMode(.template)
                    .resizable()
                    .scaledToFit()
                    .foregroundStyle(Color.roomCopilot)
            case .kiro:
                Image("mark-kiro")
                    .renderingMode(.template)
                    .resizable()
                    .scaledToFit()
                    .foregroundStyle(Color.roomKiro)
            case .amp:
                Image("mark-amp")
                    .renderingMode(.template)
                    .resizable()
                    .scaledToFit()
                    .foregroundStyle(Color.roomAmp)
            case .cursor:
                Image("mark-cursor")
                    .renderingMode(.template)
                    .resizable()
                    .scaledToFit()
                    .foregroundStyle(Color.roomCursor)
            case .openRouter:
                Image("mark-openrouter")
                    .renderingMode(.template)
                    .resizable()
                    .scaledToFit()
                    .foregroundStyle(Color.roomOpenRouter)
            case .muse:
                Image("mark-muse")
                    .renderingMode(.template)
                    .resizable()
                    .scaledToFit()
                    .foregroundStyle(Color.primary)
            case .devin:
                Image("mark-devin")
                    .renderingMode(.template)
                    .resizable()
                    .scaledToFit()
                    .foregroundStyle(Color.primary)
            default:
                Image(systemName: "sparkles")
                    .resizable()
                    .scaledToFit()
                    .foregroundStyle(Color.primary)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// Liquid Glass progress track styled in each provider's Mac brand color (red when >= 90%).
struct PhoneQuotaTrack: View {
    let fraction: Double
    let providerID: ProviderID
    let hot: Bool
    var height: CGFloat = 6
    var dimmed: Bool = false

    var body: some View {
        GeometryReader { g in
            let clamped = min(1, max(0, fraction))
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.primary.opacity(0.14))
                    .overlay(
                        Capsule()
                            .strokeBorder(Color.white.opacity(0.16), lineWidth: 0.5)
                    )
                fillView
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
                    .frame(width: max(clamped > 0 ? height : 0, g.size.width * clamped))
                    .opacity(dimmed ? 0.45 : 1.0)
                    .animation(.spring(response: 0.36, dampingFraction: 0.68), value: clamped)
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }

    @ViewBuilder private var fillView: some View {
        if hot {
            Capsule().fill(Color.roomHot)
        } else {
            switch providerID {
            case .claude, .duet: Capsule().fill(Color.roomClaude)
            case .gemini, .geminiApp: Capsule().fill(Color.roomGeminiGradient)
            case .codex: Capsule().fill(Color.roomCodex)
            case .copilot: Capsule().fill(Color.roomCopilot)
            case .kiro: Capsule().fill(Color.roomKiro)
            case .grokBot: Capsule().fill(Color.roomGrokBot)
            case .amp: Capsule().fill(Color.roomAmp)
            case .cursor: Capsule().fill(Color.roomCursor)
            case .openRouter: Capsule().fill(Color.roomOpenRouter)
            default: Capsule().fill(Color.accentColor)
            }
        }
    }
}

/// Reusable Home Screen Screenshot Overlay & Liquid Glass look controls (used in both Providers tab and Settings).
struct HomeScreenOverlayControls: View {
    @ObservedObject private var appearance = PhoneAppearanceStore.shared
    @State private var pickedItem: PhotosPickerItem?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: "iphone.gen3.radiowaves.left.and.right")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Home Screen Overlay")
                        .font(.subheadline.weight(.semibold))
                    Text("Float Liquid Glass over a screenshot of your Home Screen")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            HStack(spacing: 12) {
                if let img = appearance.homeScreenshot {
                    Image(uiImage: img)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 40, height: 64)
                        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.35), lineWidth: 0.75)
                        )
                }

                VStack(alignment: .leading, spacing: 8) {
                    PhotosPicker(selection: $pickedItem, matching: .images, photoLibrary: .shared()) {
                        Label(
                            appearance.homeScreenshot == nil ? "Choose Home Screen Screenshot" : "Change Screenshot",
                            systemImage: "photo.on.rectangle.angled"
                        )
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(Capsule().fill(Color.accentColor.opacity(0.18)))
                        .overlay(Capsule().strokeBorder(Color.accentColor.opacity(0.36), lineWidth: 0.6))
                    }
                    .buttonStyle(.plain)

                    if appearance.homeScreenshot != nil {
                        HStack(spacing: 12) {
                            Toggle("Show overlay", isOn: $appearance.useHomeScreenshot)
                                .toggleStyle(PhoneCircularCheckboxStyle(size: 16))
                                .font(.caption)
                            Spacer()
                            Button("Remove", role: .destructive) {
                                withAnimation(.spring(response: 0.30, dampingFraction: 0.7)) {
                                    appearance.clearHomeScreenshot()
                                }
                            }
                            .font(.caption.weight(.medium))
                        }
                    }
                }
            }

            Divider().opacity(0.5)

            HStack {
                Text("Glass look")
                    .font(.subheadline.weight(.medium))
                Spacer()
                PhoneSegmented(
                    items: [
                        (PhoneAppearanceStore.Look.clear, "Clear", nil),
                        (PhoneAppearanceStore.Look.glass, "Glass", nil),
                        (PhoneAppearanceStore.Look.solid, "Solid", nil),
                    ],
                    selection: $appearance.look,
                    height: 28,
                    font: 12
                )
                .fixedSize()
            }

            HStack {
                Text("Rainbow edge")
                    .font(.subheadline.weight(.medium))
                Spacer()
                PhoneLiquidGlassSwitch(isOn: $appearance.rainbowEdge, label: "Rainbow edge")
            }
        }
        .onChange(of: pickedItem) { _, item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self) {
                    await MainActor.run {
                        withAnimation(.spring(response: 0.32, dampingFraction: 0.72)) {
                            appearance.saveHomeScreenshotData(data)
                        }
                    }
                }
            }
        }
    }
}
