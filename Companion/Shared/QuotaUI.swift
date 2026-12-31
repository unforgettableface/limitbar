import LimitBarKit
import SwiftUI
#if canImport(WidgetKit)
import WidgetKit
#endif

// Shared by the iPhone app and its widgets: the same colours, ring and freshness wording everywhere.

extension QuotaLevel {
    var color: Color {
        switch self {
        case .normal: return .green
        case .elevated: return .yellow
        case .critical: return .orange
        case .exhausted: return .red
        }
    }
}

extension Freshness {
    var label: String {
        switch self {
        case .fresh: return "Live"
        case .aging: return "Delayed"
        case .stale: return "Last known"
        case .unavailable: return "No data"
        }
    }
    var symbol: String {
        switch self {
        case .fresh: return "dot.radiowaves.left.and.right"
        case .aging: return "clock"
        case .stale: return "clock.badge.exclamationmark"
        case .unavailable: return "slash.circle"
        }
    }
    var tint: Color {
        switch self {
        case .fresh: return .green
        case .aging: return .secondary
        case .stale: return .orange
        case .unavailable: return .secondary
        }
    }
}

/// Fitness-ring style gauge for one window. Stale numbers are drawn desaturated; a passed reset shows an
/// empty dashed track (the old % is obsolete, not 0 %).
struct QuotaRing: View {
    var used: Double?
    var freshness: Freshness
    var resetPassed: Bool = false
    var lineWidth: CGFloat = 10
    var showsText: Bool = true

    var body: some View {
        let level = QuotaLevel(usedPercent: used)
        let fraction = resetPassed ? 0 : min(1, max(0, (used ?? 0) / 100))
        let dimmed = freshness == .stale || freshness == .unavailable
        ZStack {
            Circle()
                .stroke(level.color.opacity(0.2), style: StrokeStyle(lineWidth: lineWidth, dash: resetPassed ? [3, 4] : []))
            Circle()
                .trim(from: 0, to: fraction)
                .stroke(level.color.opacity(dimmed ? 0.45 : 1), style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
            if showsText {
                VStack(spacing: 0) {
                    Text(resetPassed ? "—" : QuotaFormat.percent(used))
                        .font(.system(.title3, design: .rounded).weight(.semibold))
                        .monospacedDigit()
                        .minimumScaleFactor(0.5)
                        .lineLimit(1)
                    Text("used").font(.caption2).foregroundStyle(.secondary)
                }
                .padding(lineWidth)
                .opacity(dimmed ? 0.6 : 1)
            }
        }
        .accessibilityHidden(true)       // the containing row speaks the full sentence
    }
}

/// Thin linear bar for secondary windows.
struct QuotaBar: View {
    var used: Double?
    var freshness: Freshness
    var resetPassed: Bool = false

    var body: some View {
        let level = QuotaLevel(usedPercent: used)
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(level.color.opacity(0.18))
                Capsule().fill(level.color.opacity(freshness >= .stale ? 0.45 : 1))
                    .frame(width: resetPassed ? 0 : g.size.width * min(1, max(0, (used ?? 0) / 100)))
            }
        }
        .frame(height: 6)
        .accessibilityHidden(true)
    }
}

struct FreshnessBadge: View {
    var freshness: Freshness
    var measuredAt: Date?
    var now: Date

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: freshness.symbol)
            if let m = measuredAt, freshness != .fresh { Text("\(freshness.label) · \(QuotaFormat.age(m, now: now))") }
            else { Text(freshness.label) }
        }
        .font(.caption2.weight(.medium))
        .foregroundStyle(freshness.tint)
        .accessibilityElement(children: .combine)
    }
}

/// Banner for sample/fixture data: never mistaken for a real Mac reading.
struct SampleDataBadge: View {
    var origin: DataOrigin
    var body: some View {
        #if os(visionOS)
        Label(origin == .fixture ? "Test data" : "Sample data", systemImage: "flask")
            .font(.caption2.weight(.bold))
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(Capsule().fill(Color.purple.opacity(0.88)))
            .foregroundStyle(Color.white)
        #else
        Label(origin == .fixture ? "Test data" : "Sample data", systemImage: "flask")
            .font(.caption2.weight(.semibold))
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(Capsule().fill(Color.purple.opacity(0.2)))
            .foregroundStyle(.purple)
        #endif
    }
}

enum CompanionConfig {
    /// From Info.plist (set from build settings), so bundle prefixes live in one xcconfig.
    static var appGroup: String { Bundle.main.object(forInfoDictionaryKey: "LBAppGroup") as? String ?? "group.com.joseledea.roomies" }
    static var cloudContainer: String {
        Bundle.main.object(forInfoDictionaryKey: "LBCloudContainer") as? String ?? "iCloud.com.joseledea.roomies"
    }
    static var cloudEnvironment: CloudEnvironmentName {
        CloudEnvironmentName(infoPlistValue: Bundle.main.object(forInfoDictionaryKey: "LBCloudEnvironment") as? String)
    }
    static var appVersion: String {
        let short = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String
        if let short, let build, short != build { return "\(short) (\(build))" }
        return build ?? short ?? "unknown"
    }
    static var sharedDirectory: URL {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup)
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    }
    static var files: CompanionFiles { CompanionFiles(directory: sharedDirectory) }
    static let widgetKind = "LimitBarProviderWidget"
    static let resetsWidgetKind = "LimitBarResetsWidget"
    static let availableNowWidgetKind = "LimitBarAvailableNowWidget"
    static let nextResetWidgetKind = "LimitBarNextResetWidget"
    static let aiFleetWidgetKind = "LimitBarAIFleetWidget"
    static let quotaGuardianWidgetKind = "LimitBarQuotaGuardianWidget"
    static let usageForecastWidgetKind = "LimitBarUsageForecastWidget"
    static let subscriptionPulseWidgetKind = "LimitBarSubscriptionPulseWidget"
    static let usageHistoryWidgetKind = "LimitBarUsageHistoryWidget"
    static let customStackWidgetKind = "LimitBarCustomStackWidget"
    static let modelAvailabilityWidgetKind = "LimitBarModelAvailabilityWidget"
}

/// Rolling quota observation history shared between the iPhone app and widgets via App Group.
enum QuotaHistoryMirror {
    static var url: URL { CompanionConfig.sharedDirectory.appendingPathComponent("quota-history.v1.json") }

    static func load() -> QuotaHistoryStore {
        guard let d = try? Data(contentsOf: url) else { return QuotaHistoryStore() }
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        return (try? dec.decode(QuotaHistoryStore.self, from: d)) ?? QuotaHistoryStore()
    }

    static func save(_ store: QuotaHistoryStore) {
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601; enc.outputFormatting = [.sortedKeys]
        guard let data = try? enc.encode(store) else { return }
        guard (try? Data(contentsOf: url)) != data else { return }
        var opts: Data.WritingOptions = [.atomic]
        #if os(iOS) || os(watchOS) || os(tvOS) || os(visionOS)
        opts.insert(.completeFileProtectionUntilFirstUserAuthentication)
        #endif
        try? data.write(to: url, options: opts)
    }
}

extension TelemetryConfidence {
    var tint: Color {
        switch self {
        case .verified: return .green
        case .estimated: return .indigo
        case .stale: return .orange
        case .unavailable: return .secondary
        }
    }
}

extension LifecycleEventKind {
    var tint: Color {
        switch self {
        case .quotaReset: return .blue
        case .promoCreditExpiry: return .orange
        case .subscriptionRenewal: return .purple
        }
    }
}

enum ProviderPalette {
    static func color(for id: ProviderID) -> Color {
        switch id.vendorID {
        case .claude, .duet: return Color(red: 0xD9 / 255, green: 0x77 / 255, blue: 0x57 / 255)
        case .codex: return Color(red: 0x2F / 255, green: 0xA3 / 255, blue: 0x7C / 255)
        case .gemini, .geminiApp: return Color(red: 0x4A / 255, green: 0x67 / 255, blue: 0xE8 / 255)
        case .grok: return Color(red: 0x5C / 255, green: 0x6B / 255, blue: 0x7E / 255)
        case .grokBot: return Color(red: 0x7C / 255, green: 0x3A / 255, blue: 0xED / 255)
        case .copilot: return Color(red: 0x2F / 255, green: 0x6F / 255, blue: 0xEB / 255)
        case .kiro: return Color(red: 0x8B / 255, green: 0x5C / 255, blue: 0xF6 / 255)
        case .amp: return Color(red: 0xE1 / 255, green: 0x1D / 255, blue: 0x48 / 255)
        case .cursor: return Color(red: 0x0D / 255, green: 0x94 / 255, blue: 0x88 / 255)
        case .openRouter: return Color(red: 0x4F / 255, green: 0x46 / 255, blue: 0xE5 / 255)
        case .muse: return Color(red: 0x0E / 255, green: 0x67 / 255, blue: 0xDE / 255)
        case .devin: return Color(red: 0x0A / 255, green: 0x7A / 255, blue: 0x89 / 255)
        case .hark: return .secondary
        default: return .accentColor
        }
    }

    static func symbol(for id: ProviderID) -> String {
        switch id.vendorID {
        case .claude, .duet: return "sparkle"
        case .codex: return "terminal.fill"
        case .gemini, .geminiApp: return "sparkles"
        case .grok: return "bolt.fill"
        case .grokBot: return "bubble.left.and.exclamationmark.bubble.right.fill"
        case .copilot: return "chevron.left.forwardslash.chevron.right"
        case .kiro: return "wand.and.stars"
        case .amp: return "bolt.circle.fill"
        case .cursor: return "cube.fill"
        case .openRouter: return "point.3.connected.trianglepath.dotted"
        case .muse: return "waveform"
        case .devin: return "cpu.fill"
        case .hark: return "waveform.bubble"
        default: return "circle.grid.2x2.fill"
        }
    }
}

/// Banked resets live in the app's own defaults; this copy in the App Group lets the widgets read them.
enum BankedResetMirror {
    static var url: URL { CompanionConfig.sharedDirectory.appendingPathComponent("banked-resets.v1.json") }

    static func load() -> [BankedReset] {
        guard let d = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([BankedReset].self, from: d)) ?? []
    }

    static func save(_ data: Data) {
        guard (try? Data(contentsOf: url)) != data else { return }
        var opts: Data.WritingOptions = [.atomic]
        #if os(iOS) || os(watchOS) || os(tvOS) || os(visionOS)
        opts.insert(.completeFileProtectionUntilFirstUserAuthentication)
        #endif
        try? data.write(to: url, options: opts)
        #if canImport(WidgetKit)
        WidgetCenter.shared.reloadTimelines(ofKind: CompanionConfig.resetsWidgetKind)
        WidgetCenter.shared.reloadTimelines(ofKind: CompanionConfig.nextResetWidgetKind)
        WidgetCenter.shared.reloadTimelines(ofKind: CompanionConfig.quotaGuardianWidgetKind)
        #endif
    }
}

/// Pro comes from the Roomies Pro App Store subscription (checked by ProStore in the app, mirrored into the shared
/// settings file so widgets see it too). DEBUG builds may still force a tier in Settings.
struct LocalEntitlements: EntitlementSource {
    var settings: CompanionSettings
    // Explicit opt-in for locally signed, owner-operated development builds only.
    // This is separate from the StoreKit entitlement and never sets storeEntitled.
    static var isInternalTestBuild: Bool {
        #if ROOMIES_INTERNAL_TEST
        return true
        #else
        return false
        #endif
    }
    var tier: CompanionTier {
        #if ROOMIES_INTERNAL_TEST
        return .pro
        #else
        #if DEBUG
        if let forced = settings.debugTier { return forced }
        #endif
        return settings.storeEntitled == true ? .pro : .free
        #endif
    }
}

// MARK: - Reset deadlines: every upcoming reset, from any provider or banked, as one list

struct ResetDeadline: Identifiable {
    var id: String
    var title: String
    var detail: String
    var date: Date
    /// The span the thin bar is drawn against: full bar = this much time left.
    var horizon: TimeInterval
    var tint: Color

    func fraction(at now: Date) -> Double { min(1, max(0, date.timeIntervalSince(now) / horizon)) }

    func countdown(at now: Date) -> String {
        let s = max(0, Int(date.timeIntervalSince(now)))
        let d = s / 86_400, h = (s % 86_400) / 3600, m = (s % 3600) / 60
        if d >= 2 { return h > 0 ? "\(d) d \(h) h" : "\(d) d" }
        if s >= 3600 { return "\(s / 3600) h" + (s < 10 * 3600 && m > 0 ? " \(m) m" : "") }
        return "\(max(1, m)) m"
    }

    static func upcoming(readings: [ProviderReading], banked: [BankedReset], now: Date) -> [ResetDeadline] {
        var out: [ResetDeadline] = []
        var seen = Set<String>()
        for r in readings {
            for w in r.quota.windows {
                guard let d = w.effectiveReset, d > now else { continue }
                // One provider often reports several windows that reset together: show that moment once.
                let key = "\(r.id.rawValue)|\(Int(d.timeIntervalSince1970 / 60))"
                guard seen.insert(key).inserted else { continue }
                let left = d.timeIntervalSince(now)
                let horizon: TimeInterval = left <= 5 * 3600 ? 5 * 3600 : left <= 86_400 ? 86_400 : 7 * 86_400
                out.append(ResetDeadline(id: "w|" + key + "|" + w.id, title: r.quota.name, detail: w.label,
                                         date: d, horizon: horizon, tint: .accentColor))
            }
        }
        for b in BankedReset.active(banked, at: now) {
            let tint: Color = switch b.useTiming(at: now) {
            case .runningOut: .red
            case .startUsing: .yellow
            case .later: .green
            }
            out.append(ResetDeadline(id: "b|\(b.id)", title: b.count > 1 ? "\(b.provider) ×\(b.count)" : b.provider,
                                     detail: "banked", date: b.expiryBoundary, horizon: 7 * 86_400, tint: tint))
        }
        return out.sorted { $0.date < $1.date }
    }
}

struct ResetDeadlineRow: View {
    var deadline: ResetDeadline
    var now: Date
    var compact = false

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 2 : 3) {
            HStack(spacing: 4) {
                Text(deadline.title).font(compact ? .caption2.weight(.semibold) : .subheadline.weight(.semibold)).lineLimit(1)
                if !compact {
                    Text(deadline.detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 4)
                Text(deadline.countdown(at: now)).font((compact ? Font.caption2 : .caption).monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(deadline.tint.opacity(0.18))
                    Capsule().fill(deadline.tint).frame(width: g.size.width * deadline.fraction(at: now))
                }
            }
            .frame(height: compact ? 2 : 3)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(deadline.title) \(deadline.detail) resets in \(deadline.countdown(at: now))")
    }
}
