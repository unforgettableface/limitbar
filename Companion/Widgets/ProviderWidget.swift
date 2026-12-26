import AppIntents
import LimitBarKit
import SwiftUI
import WidgetKit

// MARK: - Configuration: which provider

/// A provider as offered in the widget's configuration, from the synced state (App Group file).
struct ProviderEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Provider"
    static let defaultQuery = ProviderEntityQuery()
    var id: String
    var name: String
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }
}

struct ProviderEntityQuery: EntityQuery {
    private func all() -> [ProviderEntity] {
        let state = CompanionConfig.files.loadState()
        let readings = state.isEmpty ? SampleData.snapshot().readings : state.readings
        return readings.map { ProviderEntity(id: $0.id.rawValue, name: $0.quota.name) }
    }
    func entities(for identifiers: [String]) async throws -> [ProviderEntity] {
        let known = all()
        return identifiers.map { id in known.first { $0.id == id } ?? ProviderEntity(id: id, name: id.capitalized) }
    }
    func suggestedEntities() async throws -> [ProviderEntity] { all() }
    func defaultResult() async -> ProviderEntity? {
        let state = CompanionConfig.files.loadState(), settings = CompanionConfig.files.loadSettings()
        let first = settings.selection.tracked(available: state.readings, tier: LocalEntitlements(settings: settings).tier).first
        return first.flatMap { id in all().first { $0.id == id.rawValue } } ?? all().first
    }
}

struct SelectProviderIntent: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Provider"
    static let description = IntentDescription("Choose which AI provider's quota to show.")
    @Parameter(title: "Provider") var provider: ProviderEntity?
    init() {}
    init(provider: ProviderEntity?) { self.provider = provider }
}

// MARK: - Timeline

struct ProviderEntry: TimelineEntry {
    enum Content {
        case reading(ProviderReading)
        case locked(String)           // chosen provider is beyond the free limit
        case noData                   // no Mac has synced
        case missing(String)          // chosen provider no longer published
    }
    var date: Date
    var content: Content
    var macSilent: Bool
}

struct ProviderTimelineProvider: AppIntentTimelineProvider {
    func placeholder(in _: Context) -> ProviderEntry {
        ProviderEntry(date: Date(), content: .reading(SampleData.snapshot().readings[0]), macSilent: false)
    }

    func snapshot(for config: SelectProviderIntent, in context: Context) async -> ProviderEntry {
        if context.isPreview, CompanionConfig.files.loadState().isEmpty { return placeholder(in: context) }
        return entry(config, at: Date())
    }

    func timeline(for config: SelectProviderIntent, in _: Context) async -> Timeline<ProviderEntry> {
        let now = Date()
        var dates = [now]
        // Entries at the moments the display changes by itself (freshness steps, resets), no new data needed.
        if case .reading(let r) = entry(config, at: now).content {
            dates += FreshnessPolicy.standard.transitions(for: r.quota, generatedAt: r.generatedAt, after: now, limit: 6)
        }
        // New data arrives through the app (CloudKit push/background refresh → reloadAllTimelines); this
        // fallback only re-reads the shared file.
        return Timeline(entries: dates.map { entry(config, at: $0) }, policy: .after(now.addingTimeInterval(30 * 60)))
    }

    private func entry(_ config: SelectProviderIntent, at date: Date) -> ProviderEntry {
        let files = CompanionConfig.files
        let state = files.loadState(), settings = files.loadSettings()
        let silent = state.hasRealData && FreshnessPolicy.standard.macIsSilent(lastGeneratedAt: state.latestGeneratedAt, now: date)
        guard !state.isEmpty else { return ProviderEntry(date: date, content: .noData, macSilent: false) }
        let readings = state.readings
        let tracked = settings.selection.tracked(available: readings, tier: LocalEntitlements(settings: settings).tier)
        let id = config.provider.map { ProviderID($0.id) } ?? tracked.first ?? readings.first?.id
        guard let id else { return ProviderEntry(date: date, content: .noData, macSilent: silent) }
        guard tracked.contains(id) else {
            let name = readings.first { $0.id == id }?.quota.name ?? id.rawValue
            return ProviderEntry(date: date, content: .locked(name), macSilent: silent)
        }
        guard let r = readings.first(where: { $0.id == id }) else {
            return ProviderEntry(date: date, content: .missing(config.provider?.name ?? id.rawValue), macSilent: silent)
        }
        return ProviderEntry(date: date, content: .reading(r), macSilent: silent)
    }
}

// MARK: - Views (small, explicitly typed pieces: keeps the type checker fast)

struct ProviderWidgetView: View {
    @Environment(\.widgetFamily) private var family
    var entry: ProviderEntry

    var body: some View {
        switch entry.content {
        case .reading(let r):
            ReadingView(reading: r, family: family, now: entry.date, freshness: freshness(r))
        case .locked(let name):
            MessageView(symbol: "lock.fill", title: "\(name) isn't tracked", subtitle: "Free tracks 2 providers", family: family)
        case .noData:
            MessageView(symbol: "laptopcomputer.and.iphone", title: "No Mac synced", subtitle: "Open Roomies", family: family)
        case .missing(let name):
            MessageView(symbol: "questionmark.circle", title: name, subtitle: "Not published by your Mac", family: family)
        }
    }

    /// A Mac that stopped publishing never shows a reading as live.
    private func freshness(_ r: ProviderReading) -> Freshness {
        let f: Freshness = r.freshness(now: entry.date)
        return (entry.macSilent && f == .fresh) ? Freshness.aging : f
    }
}

struct ReadingView: View {
    var reading: ProviderReading
    var family: WidgetFamily
    var now: Date
    var freshness: Freshness

    private var quota: ProviderQuota { reading.quota }
    private var headline: QuotaWindow? { reading.quota.headline }
    private var headlineText: String {
        guard let h = headline else { return "—" }
        if h.resetPassed(at: now) { return "—" }
        return String(QuotaFormat.percentNumber(h.usedPercent ?? 0))
    }
    private var headlinePercentText: String {
        guard let h = headline, !h.resetPassed(at: now) else { return "—" }
        return QuotaFormat.percent(h.usedPercent)
    }
    private var accessibilityText: String {
        guard let h = headline else { return "\(quota.name): \(QuotaFormat.status(quota))" }
        return QuotaFormat.accessibility(quota, h, freshness: freshness, now: now)
    }
    private var resetText: String? { headline.flatMap { QuotaFormat.reset($0, now: now) } }

    var body: some View {
        content
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(accessibilityText)
    }

    @ViewBuilder private var content: some View {
        switch family {
        case .accessoryCircular: circular
        case .accessoryRectangular: rectangular
        case .accessoryInline: Text("\(quota.name) \(headlinePercentText)")
        case .systemMedium: medium
        default: small
        }
    }

    private var circular: some View {
        let passed = headline?.resetPassed(at: now) ?? false
        let value: Double = passed ? 0 : min(100, headline?.usedPercent ?? 0)
        return Gauge(value: value, in: 0...100) {
            Text(String(quota.name.prefix(1)))
        } currentValueLabel: {
            Text(headlineText)
        }
        .gaugeStyle(.accessoryCircular)
        .widgetAccentable()
    }

    private var rectangular: some View {
        let line: String = headline.map { h in
            h.resetPassed(at: now) ? "\(h.label) —" : "\(h.label) \(QuotaFormat.percent(h.usedPercent))"
        } ?? QuotaFormat.status(quota)
        let foot: String = freshness == .fresh ? (resetText ?? "") : freshness.label
        return VStack(alignment: .leading, spacing: 1) {
            Text(quota.name).font(.headline).widgetAccentable()
            Text(line)
            Text(foot).font(.caption2)
        }
    }

    private var ring: some View {
        QuotaRing(used: headline?.usedPercent, freshness: freshness,
                  resetPassed: headline?.resetPassed(at: now) ?? false, lineWidth: 9)
    }

    private var small: some View {
        VStack(alignment: .leading, spacing: 4) {
            WidgetHeader(reading: reading, freshness: freshness, now: now)
            ring.frame(maxWidth: .infinity, maxHeight: .infinity)
            if let r = resetText, freshness == .fresh || freshness == .aging {
                Text(r).font(.caption2).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.7)
            }
        }
    }

    private var medium: some View {
        HStack(spacing: 14) {
            ring.frame(width: 96, height: 96)
            VStack(alignment: .leading, spacing: 6) {
                WidgetHeader(reading: reading, freshness: freshness, now: now)
                ForEach(Array(quota.windows.prefix(2))) { w in
                    WidgetWindowRow(window: w, freshness: freshness, now: now)
                }
            }
        }
    }
}

struct WidgetWindowRow: View {
    var window: QuotaWindow
    var freshness: Freshness
    var now: Date

    var body: some View {
        let passed: Bool = window.resetPassed(at: now)
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(window.label).font(.caption)
                Spacer()
                Text(passed ? "—" : QuotaFormat.percent(window.usedPercent)).font(.caption.monospacedDigit().bold())
            }
            QuotaBar(used: window.usedPercent, freshness: freshness, resetPassed: passed)
        }
    }
}

struct WidgetHeader: View {
    var reading: ProviderReading
    var freshness: Freshness
    var now: Date

    private var statusLine: String {
        if freshness == .unavailable { return QuotaFormat.status(reading.quota) }
        let taken: Date = reading.quota.measuredAt ?? reading.generatedAt
        return "\(freshness.label) · \(QuotaFormat.age(taken, now: now))"
    }

    var body: some View {
        let isSample: Bool = reading.origin != .collector
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 4) {
                Text(reading.quota.name).font(.caption.weight(.semibold)).lineLimit(1)
                if isSample { Image(systemName: "flask").font(.caption2).foregroundStyle(.purple) }
            }
            if freshness != .fresh {
                Label(statusLine, systemImage: freshness.symbol)
                    .font(.caption2).foregroundStyle(freshness.tint).lineLimit(1).minimumScaleFactor(0.7)
            } else if isSample {
                Text("Sample data").font(.caption2).foregroundStyle(.purple)
            }
        }
    }
}

struct MessageView: View {
    var symbol: String
    var title: String
    var subtitle: String
    var family: WidgetFamily

    var body: some View {
        let compact: Bool = family == .accessoryCircular || family == .accessoryInline
        VStack(spacing: 4) {
            Image(systemName: symbol).font(.title3)
            Text(title).font(.caption.weight(.semibold)).multilineTextAlignment(.center)
            if !compact {
                Text(subtitle).font(.caption2).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

struct ProviderWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: CompanionConfig.widgetKind, intent: SelectProviderIntent.self,
                               provider: ProviderTimelineProvider()) { entry in
            ProviderWidgetView(entry: entry).containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Provider Glance")
        .description("One AI provider's limit as a ring, synced from Roomies on your Mac.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}

// MARK: - Expiring Soon (banked free resets + promotional credits approaching expiration)

struct ResetsEntry: TimelineEntry {
    var date: Date
    var deadlines: [ResetDeadline]
}

struct ResetsTimelineProvider: TimelineProvider {
    private static func deadlines(at now: Date) -> [ResetDeadline] {
        let state = CompanionConfig.files.loadState()
        let banked = BankedResetMirror.load()
        var out = ResetDeadline.upcoming(readings: [], banked: banked, now: now)
        // Include temporary promotional credit expirations (e.g., Duet promo, Kiro bonus credits),
        // strictly separated from normal recurring quota resets.
        let expiringPromos = AmbientIntelligence.expiringSoon(readings: state.readings, banked: [], now: now)
        for ev in expiringPromos {
            let left = ev.date.timeIntervalSince(now)
            let tint: Color = left <= 86_400 ? .red : left <= 3 * 86_400 ? .orange : .yellow
            out.append(ResetDeadline(id: ev.id, title: ev.title, detail: "promo expiry",
                                     date: ev.date, horizon: ev.horizon, tint: tint))
        }
        return out.sorted { $0.date < $1.date }
    }

    func placeholder(in _: Context) -> ResetsEntry {
        let now = Date()
        return ResetsEntry(date: now, deadlines: ResetDeadline.upcoming(readings: [], banked: [
            BankedReset(provider: "Codex", count: 1, date: now.addingTimeInterval(30 * 3600), includesTime: true, timeZone: .current),
            BankedReset(provider: "Claude", count: 2, date: now.addingTimeInterval(5 * 86_400), includesTime: false, timeZone: .current),
        ], now: now))
    }

    func getSnapshot(in context: Context, completion: @escaping (ResetsEntry) -> Void) {
        let now = Date(), list = Self.deadlines(at: now)
        completion(context.isPreview && list.isEmpty ? placeholder(in: context) : ResetsEntry(date: now, deadlines: list))
    }

    func getTimeline(in _: Context, completion: @escaping (Timeline<ResetsEntry>) -> Void) {
        let now = Date()
        // Redraw every 15 minutes so bars shrink and countdowns tick; passed resets drop off on their own.
        let dates = (0..<16).map { now.addingTimeInterval(Double($0) * 900) }
        completion(Timeline(entries: dates.map { ResetsEntry(date: $0, deadlines: Self.deadlines(at: $0)) },
                            policy: .after(now.addingTimeInterval(4 * 3600))))
    }
}

struct ResetsWidgetView: View {
    @Environment(\.widgetFamily) private var family
    var entry: ResetsEntry

    private var limit: Int {
        switch family {
        case .systemMedium: return 4
        case .systemLarge: return 8
        case .accessoryRectangular: return 2
        default: return 3
        }
    }

    var body: some View {
        if entry.deadlines.isEmpty {
            MessageView(symbol: "clock.arrow.circlepath", title: "No banked resets",
                        subtitle: "Add them in the app", family: family)
        } else if family == .accessoryInline, let r = entry.deadlines.first {
            Text("\(r.title) resets in \(r.countdown(at: entry.date))")
        } else {
            VStack(alignment: .leading, spacing: family == .accessoryRectangular ? 3 : 7) {
                if family != .accessoryRectangular {
                    Label("Reset deadlines", systemImage: "clock.arrow.circlepath")
                        .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                }
                ForEach(entry.deadlines.prefix(limit)) { r in
                    ResetDeadlineRow(deadline: r, now: entry.date, compact: true)
                }
                if family != .accessoryRectangular { Spacer(minLength: 0) }
            }
        }
    }
}

struct ResetsWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: CompanionConfig.resetsWidgetKind, provider: ResetsTimelineProvider()) { entry in
            ResetsWidgetView(entry: entry).containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Expiring Soon")
        .description("Banked free resets and promotional credits approaching expiration, distinct from normal resets.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .accessoryRectangular, .accessoryInline])
    }
}

@main
struct LimitBarWidgets: WidgetBundle {
    var body: some Widget {
        CoreWidgetsBundle().body
        IntelligenceWidgetsBundle().body
    }
}
