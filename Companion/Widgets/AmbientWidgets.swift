import AppIntents
import LimitBarKit
import SwiftUI
import WidgetKit

// MARK: - Shared Timeline Snapshot Loader for Ambient Widgets

struct AmbientWidgetEntry: TimelineEntry {
    var date: Date
    var readings: [ProviderReading]
    var banked: [BankedReset]
    var history: QuotaHistoryStore
    var macSilent: Bool
    var isEmpty: Bool
    var origin: DataOrigin?
}

enum AmbientWidgetLoader {
    static func placeholder(at now: Date = Date()) -> AmbientWidgetEntry {
        let sample = SampleData.snapshot(now: now)
        let banked = [
            BankedReset(provider: "Codex", count: 1, date: now.addingTimeInterval(26 * 3600), includesTime: true, timeZone: .current),
            BankedReset(provider: "Claude", count: 2, date: now.addingTimeInterval(4 * 86_400), includesTime: false, timeZone: .current),
        ]
        return AmbientWidgetEntry(
            date: now,
            readings: sample.readings,
            banked: banked,
            history: QuotaHistoryStore(),
            macSilent: false,
            isEmpty: false,
            origin: .sample
        )
    }

    static func load(at date: Date, filterIDs: [ProviderID]? = nil) -> AmbientWidgetEntry {
        let files = CompanionConfig.files
        let state = files.loadState()
        let settings = files.loadSettings()
        let banked = BankedResetMirror.load()
        let history = QuotaHistoryMirror.load()
        let silent = state.hasRealData && FreshnessPolicy.standard.macIsSilent(lastGeneratedAt: state.latestGeneratedAt, now: date)

        guard !state.isEmpty else {
            return AmbientWidgetEntry(date: date, readings: [], banked: banked, history: history,
                                      macSilent: false, isEmpty: true, origin: nil)
        }

        let all = ClaudeDuetMerge.apply(state.readings, now: date)
        let tier = LocalEntitlements(settings: settings).tier
        let tracked = Set(ClaudeDuetMerge.tracked(settings.selection.tracked(available: all, tier: tier)))
        var visible = all.filter { tracked.contains($0.id) }
        if let filterIDs, !filterIDs.isEmpty {
            let wanted = filterIDs.map { $0 == .duet ? ProviderID.claude : $0 }
            var seen = Set<ProviderID>()
            visible = wanted.filter { seen.insert($0).inserted }.compactMap { id in
                visible.first { $0.id == id }
            }
        }
        return AmbientWidgetEntry(
            date: date,
            readings: visible,
            banked: banked,
            history: history,
            macSilent: silent,
            isEmpty: visible.isEmpty && banked.isEmpty,
            origin: state.nonRealOrigin ?? (state.hasRealData ? .collector : nil)
        )
    }

    static func transitionDates(for entry: AmbientWidgetEntry, after now: Date, limit: Int = 8) -> [Date] {
        var dates: [Date] = [now]
        for r in entry.readings {
            dates += FreshnessPolicy.standard.transitions(for: r.quota, generatedAt: r.generatedAt, after: now, limit: 3)
        }
        for b in BankedReset.active(entry.banked, at: now) {
            if b.expiryBoundary > now { dates.append(b.expiryBoundary) }
        }
        let sorted = Array(Set(dates.filter { $0 >= now }).sorted().prefix(limit))
        return sorted.isEmpty ? [now] : sorted
    }
}

struct AmbientStaticTimelineProvider: TimelineProvider {
    func placeholder(in _: Context) -> AmbientWidgetEntry {
        AmbientWidgetLoader.placeholder()
    }

    func getSnapshot(in context: Context, completion: @escaping (AmbientWidgetEntry) -> Void) {
        let now = Date()
        let current = AmbientWidgetLoader.load(at: now)
        completion(context.isPreview && current.isEmpty ? AmbientWidgetLoader.placeholder(at: now) : current)
    }

    func getTimeline(in _: Context, completion: @escaping (Timeline<AmbientWidgetEntry>) -> Void) {
        let now = Date()
        let base = AmbientWidgetLoader.load(at: now)
        let dates = AmbientWidgetLoader.transitionDates(for: base, after: now, limit: 8)
        let entries = dates.map { AmbientWidgetLoader.load(at: $0) }
        completion(Timeline(entries: entries, policy: .after(now.addingTimeInterval(20 * 60))))
    }
}

// MARK: - Core Widget 1: Available Now

struct AvailableNowWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: CompanionConfig.availableNowWidgetKind, provider: AmbientStaticTimelineProvider()) { entry in
            AvailableNowWidgetView(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Available Now")
        .description("Verified AI capacity you can use right now, separating stale and unavailable telemetry.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .systemExtraLarge, .accessoryRectangular, .accessoryInline])
    }
}

private struct AvailableNowWidgetView: View {
    @Environment(\.widgetFamily) private var family
    var entry: AmbientWidgetEntry

    var body: some View {
        if entry.isEmpty {
            MessageView(symbol: "laptopcomputer.and.iphone", title: "No Mac synced", subtitle: "Open Roomies", family: family)
        } else {
            let report = AmbientIntelligence.availableNow(readings: entry.readings, now: entry.date, macSilent: entry.macSilent)
            AvailableNowSurface(report: report, family: family, now: entry.date)
        }
    }
}

// MARK: - Core Widget 2: Next Reset & Capacity Clock

struct NextResetWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: CompanionConfig.nextResetWidgetKind, provider: AmbientStaticTimelineProvider()) { entry in
            NextResetWidgetView(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Next Reset")
        .description("Capacity Clock showing upcoming quota resets, promo credit expiries, and plan renewals.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .systemExtraLarge, .accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}

private struct NextResetWidgetView: View {
    @Environment(\.widgetFamily) private var family
    var entry: AmbientWidgetEntry

    var body: some View {
        if entry.isEmpty {
            MessageView(symbol: "clock.arrow.2.circlepath", title: "No resets yet", subtitle: "Open Roomies", family: family)
        } else {
            let events = AmbientIntelligence.lifecycleEvents(
                readings: entry.readings, banked: entry.banked, now: entry.date, macSilent: entry.macSilent
            )
            NextResetSurface(events: events, family: family, now: entry.date)
        }
    }
}

// MARK: - Core Widget 3: AI Fleet & Fleet Health

struct AIFleetWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: CompanionConfig.aiFleetWidgetKind, provider: AmbientStaticTimelineProvider()) { entry in
            AIFleetWidgetView(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("AI Fleet")
        .description("Deduplicated multi-provider capacity board and Fleet Health summary.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .systemExtraLarge, .accessoryRectangular])
    }
}

private struct AIFleetWidgetView: View {
    @Environment(\.widgetFamily) private var family
    var entry: AmbientWidgetEntry

    var body: some View {
        if entry.isEmpty {
            MessageView(symbol: "square.grid.2x2", title: "No Mac synced", subtitle: "Open Roomies", family: family)
        } else {
            let fleet = AmbientIntelligence.fleetHealth(readings: entry.readings, now: entry.date, macSilent: entry.macSilent)
            AIFleetSurface(fleet: fleet, family: family, now: entry.date)
        }
    }
}

// MARK: - Secondary Widget 1: Quota Guardian

struct QuotaGuardianWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: CompanionConfig.quotaGuardianWidgetKind, provider: AmbientStaticTimelineProvider()) { entry in
            QuotaGuardianWidgetView(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Quota Guardian")
        .description("Calibrated burn spikes, exhaustion warnings, and expiring credit alerts.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .systemExtraLarge, .accessoryRectangular])
    }
}

private struct QuotaGuardianWidgetView: View {
    @Environment(\.widgetFamily) private var family
    var entry: AmbientWidgetEntry

    var body: some View {
        if entry.isEmpty {
            MessageView(symbol: "shield", title: "No Mac synced", subtitle: "Open Roomies", family: family)
        } else {
            let alerts = AmbientIntelligence.quotaGuardian(
                readings: entry.readings, banked: entry.banked, history: entry.history,
                now: entry.date, macSilent: entry.macSilent
            )
            QuotaGuardianSurface(alerts: alerts, family: family)
        }
    }
}

// MARK: - Secondary Widget 2: Usage Forecast

struct UsageForecastWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: CompanionConfig.usageForecastWidgetKind, provider: AmbientStaticTimelineProvider()) { entry in
            UsageForecastWidgetView(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Usage Forecast")
        .description("Estimated exhaustion runway and projected unused quota before reset.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

private struct UsageForecastWidgetView: View {
    @Environment(\.widgetFamily) private var family
    var entry: AmbientWidgetEntry

    var body: some View {
        if entry.isEmpty {
            MessageView(symbol: "chart.line.uptrend.xyaxis", title: "No Mac synced", subtitle: "Open Roomies", family: family)
        } else {
            let items = AmbientIntelligence.usageForecast(
                readings: entry.readings, history: entry.history, now: entry.date, macSilent: entry.macSilent
            )
            UsageForecastSurface(items: items, family: family, now: entry.date)
        }
    }
}

// MARK: - Secondary Widget 3: Subscription Intelligence

struct SubscriptionPulseWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: CompanionConfig.subscriptionPulseWidgetKind, provider: AmbientStaticTimelineProvider()) { entry in
            SubscriptionPulseWidgetView(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Subscription Intelligence")
        .description("Discovered monthly plan spend, estimated API value, underused tools, and renewals.")
        .supportedFamilies([.systemMedium, .systemLarge, .systemExtraLarge])
    }
}

private struct SubscriptionPulseWidgetView: View {
    @Environment(\.widgetFamily) private var family
    var entry: AmbientWidgetEntry

    var body: some View {
        if entry.isEmpty {
            MessageView(symbol: "creditcard", title: "No plans synced", subtitle: "Open Roomies", family: family)
        } else {
            let report = AmbientIntelligence.subscriptionIntelligence(
                readings: entry.readings, banked: entry.banked, now: entry.date, macSilent: entry.macSilent
            )
            SubscriptionPulseSurface(report: report, family: family, now: entry.date)
        }
    }
}

// MARK: - Secondary Widget 4: Usage History

struct UsageHistoryWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: CompanionConfig.usageHistoryWidgetKind, provider: AmbientStaticTimelineProvider()) { entry in
            UsageHistoryWidgetView(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Usage History")
        .description("7-day and today estimated API value and activity across your AI tools.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

private struct UsageHistoryWidgetView: View {
    @Environment(\.widgetFamily) private var family
    var entry: AmbientWidgetEntry

    var body: some View {
        if entry.isEmpty {
            MessageView(symbol: "chart.bar", title: "No usage yet", subtitle: "Open Roomies", family: family)
        } else {
            let report = AmbientIntelligence.usageHistory(readings: entry.readings, now: entry.date, macSilent: entry.macSilent)
            UsageHistorySurface(report: report, family: family)
        }
    }
}

// MARK: - Secondary Widget 5: Custom Stack (user-configurable 2–4 provider stack)

struct CustomStackIntent: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Custom Stack"
    static let description = IntentDescription("Choose up to four providers to watch together.")
    @Parameter(title: "First provider") var first: ProviderEntity?
    @Parameter(title: "Second provider") var second: ProviderEntity?
    @Parameter(title: "Third provider") var third: ProviderEntity?
    @Parameter(title: "Fourth provider") var fourth: ProviderEntity?
    init() {}
}

struct CustomStackTimelineProvider: AppIntentTimelineProvider {
    func placeholder(in _: Context) -> AmbientWidgetEntry {
        AmbientWidgetLoader.placeholder()
    }

    func snapshot(for config: CustomStackIntent, in context: Context) async -> AmbientWidgetEntry {
        let now = Date()
        let entry = load(config, at: now)
        return (context.isPreview && entry.isEmpty) ? AmbientWidgetLoader.placeholder(at: now) : entry
    }

    func timeline(for config: CustomStackIntent, in _: Context) async -> Timeline<AmbientWidgetEntry> {
        let now = Date()
        let base = load(config, at: now)
        let dates = AmbientWidgetLoader.transitionDates(for: base, after: now, limit: 6)
        return Timeline(entries: dates.map { load(config, at: $0) }, policy: .after(now.addingTimeInterval(20 * 60)))
    }

    private func load(_ config: CustomStackIntent, at date: Date) -> AmbientWidgetEntry {
        let picks = [config.first, config.second, config.third, config.fourth]
            .compactMap { $0.map { ProviderID($0.id) } }
        return AmbientWidgetLoader.load(at: date, filterIDs: picks.isEmpty ? nil : picks)
    }
}

struct CustomStackWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: CompanionConfig.customStackWidgetKind, intent: CustomStackIntent.self,
                               provider: CustomStackTimelineProvider()) { entry in
            CustomStackWidgetView(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Custom Stack")
        .description("Pin your chosen AI stack together with deduplicated verified headroom.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

private struct CustomStackWidgetView: View {
    @Environment(\.widgetFamily) private var family
    var entry: AmbientWidgetEntry

    var body: some View {
        if entry.isEmpty {
            MessageView(symbol: "square.stack.3d.up", title: "Choose your stack", subtitle: "Edit widget to pick providers", family: family)
        } else {
            let fleet = AmbientIntelligence.fleetHealth(readings: entry.readings, now: entry.date, macSilent: entry.macSilent)
            AIFleetSurface(fleet: fleet, family: family, now: entry.date)
        }
    }
}

// MARK: - Creative Widget: Model Availability

struct ModelAvailabilityWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: CompanionConfig.modelAvailabilityWidgetKind, provider: AmbientStaticTimelineProvider()) { entry in
            ModelAvailabilityWidgetView(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Model Availability")
        .description("Independently verifiable per-model quota pools where providers report them.")
        .supportedFamilies([.systemMedium, .systemLarge])
    }
}

private struct ModelAvailabilityWidgetView: View {
    @Environment(\.widgetFamily) private var family
    var entry: AmbientWidgetEntry

    var body: some View {
        if entry.isEmpty {
            MessageView(symbol: "cpu", title: "No model pools", subtitle: "Open Roomies", family: family)
        } else {
            let items = AmbientIntelligence.modelAvailability(readings: entry.readings, now: entry.date, macSilent: entry.macSilent)
            ModelAvailabilitySurface(items: items, family: family, now: entry.date)
        }
    }
}

// MARK: - Composed Widget Bundles

struct CoreWidgetsBundle: WidgetBundle {
    var body: some Widget {
        AvailableNowWidget()
        NextResetWidget()
        AIFleetWidget()
        ProviderWidget()
        RoomLiveActivity()
    }
}

struct IntelligenceWidgetsBundle: WidgetBundle {
    var body: some Widget {
        QuotaGuardianWidget()
        UsageForecastWidget()
        SubscriptionPulseWidget()
        UsageHistoryWidget()
        CustomStackWidget()
        ResetsWidget()
        ModelAvailabilityWidget()
    }
}
