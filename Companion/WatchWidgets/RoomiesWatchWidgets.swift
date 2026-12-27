import AppIntents
import LimitBarKit
import SwiftUI
import WidgetKit

// MARK: - Shared Watch Timeline Loader

struct WatchWidgetEntry: TimelineEntry {
    var date: Date
    var readings: [ProviderReading]
    var banked: [BankedReset]
    var macSilent: Bool
    var isEmpty: Bool
    var origin: DataOrigin?
}

enum WatchWidgetLoader {
    static func placeholder(at now: Date = Date()) -> WatchWidgetEntry {
        let sample = SampleData.snapshot(now: now)
        let banked = [
            BankedReset(provider: "Codex", count: 1, date: now.addingTimeInterval(24 * 3600), includesTime: true, timeZone: .current),
        ]
        return WatchWidgetEntry(date: now, readings: sample.readings, banked: banked, macSilent: false, isEmpty: false, origin: .sample)
    }

    static func load(at date: Date) -> WatchWidgetEntry {
        let files = CompanionConfig.files
        let state = files.loadState()
        let settings = files.loadSettings()
        let banked = BankedResetMirror.load()
        let silent = state.hasRealData && FreshnessPolicy.standard.macIsSilent(lastGeneratedAt: state.latestGeneratedAt, now: date)
        guard !state.isEmpty else {
            return WatchWidgetEntry(date: date, readings: [], banked: banked, macSilent: false, isEmpty: true, origin: nil)
        }
        let all = ClaudeDuetMerge.apply(state.readings, now: date)
        let tier = LocalEntitlements(settings: settings).tier
        let tracked = Set(ClaudeDuetMerge.tracked(settings.selection.tracked(available: all, tier: tier)))
        let visible = all.filter { tracked.contains($0.id) }
        return WatchWidgetEntry(date: date, readings: visible, banked: banked, macSilent: silent,
                                isEmpty: visible.isEmpty && banked.isEmpty, origin: state.nonRealOrigin ?? .collector)
    }
}

struct WatchTimelineProvider: TimelineProvider {
    func placeholder(in _: Context) -> WatchWidgetEntry { WatchWidgetLoader.placeholder() }
    func getSnapshot(in context: Context, completion: @escaping (WatchWidgetEntry) -> Void) {
        let entry = WatchWidgetLoader.load(at: Date())
        completion(context.isPreview && entry.isEmpty ? WatchWidgetLoader.placeholder() : entry)
    }
    func getTimeline(in _: Context, completion: @escaping (Timeline<WatchWidgetEntry>) -> Void) {
        let now = Date()
        let dates = [now, now.addingTimeInterval(15 * 60), now.addingTimeInterval(30 * 60)]
        completion(Timeline(entries: dates.map { WatchWidgetLoader.load(at: $0) }, policy: .after(now.addingTimeInterval(30 * 60))))
    }
}

// MARK: - 1. Watch Available Now

struct WatchAvailableNowWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "LimitBarWatchAvailableNow", provider: WatchTimelineProvider()) { entry in
            WatchAvailableNowView(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Available Now")
        .description("Best verified AI capacity right on your wrist.")
        .supportedFamilies([.accessoryRectangular, .accessoryCircular, .accessoryInline, .accessoryCorner])
    }
}

private struct WatchAvailableNowView: View {
    @Environment(\.widgetFamily) private var family
    var entry: WatchWidgetEntry

    var body: some View {
        let report = AmbientIntelligence.availableNow(readings: entry.readings, now: entry.date, macSilent: entry.macSilent)
        if family == .accessoryCircular {
            if let rec = report.recommended, let rem = rec.bindingRemainingPercent {
                Gauge(value: rem, in: 0...100) {
                    Text(String(rec.reading.quota.name.prefix(1)))
                } currentValueLabel: {
                    Text(String(QuotaFormat.percentNumber(rem)))
                }
                .gaugeStyle(.accessoryCircular)
                .widgetAccentable()
            } else {
                Image(systemName: report.staleUnverified.isEmpty ? "questionmark.circle" : "clock.badge.exclamationmark")
            }
        } else {
            AvailableNowSurface(report: report, family: family, now: entry.date)
        }
    }
}

// MARK: - 2. Watch Next Reset

struct WatchNextResetWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "LimitBarWatchNextReset", provider: WatchTimelineProvider()) { entry in
            WatchNextResetView(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Next Reset")
        .description("Countdown to your soonest quota reset, promo expiry, or renewal.")
        .supportedFamilies([.accessoryCircular, .accessoryRectangular, .accessoryInline, .accessoryCorner])
    }
}

private struct WatchNextResetView: View {
    @Environment(\.widgetFamily) private var family
    var entry: WatchWidgetEntry

    var body: some View {
        let events = AmbientIntelligence.lifecycleEvents(readings: entry.readings, banked: entry.banked, now: entry.date, macSilent: entry.macSilent)
        NextResetSurface(events: events, family: family, now: entry.date)
    }
}

// MARK: - 3. Watch Provider Glance

struct WatchProviderGlanceWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "LimitBarWatchProviderGlance", provider: WatchTimelineProvider()) { entry in
            WatchProviderGlanceView(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Provider Glance")
        .description("Remaining quota for your top tracked AI provider.")
        .supportedFamilies([.accessoryCircular, .accessoryRectangular, .accessoryInline, .accessoryCorner])
    }
}

private struct WatchProviderGlanceView: View {
    @Environment(\.widgetFamily) private var family
    var entry: WatchWidgetEntry

    var body: some View {
        if let r = entry.readings.first, let h = r.quota.headline ?? r.quota.windows.first {
            let passed = h.resetPassed(at: entry.date)
            let rem = passed ? nil : h.remainingPercent
            switch family {
            case .accessoryCorner:
                Text(rem.map { QuotaFormat.percent($0) } ?? "—")
                    .font(.headline.monospacedDigit())
                    .widgetCurvesContent()
                    .widgetLabel { Text(r.quota.name) }
            case .accessoryCircular:
                Gauge(value: passed ? 0 : min(100, h.usedPercent ?? 0), in: 0...100) {
                    Text(String(r.quota.name.prefix(1)))
                } currentValueLabel: {
                    Text(passed ? "—" : String(QuotaFormat.percentNumber(h.usedPercent ?? 0)))
                }
                .gaugeStyle(.accessoryCircular)
                .widgetAccentable()
            case .accessoryInline:
                Text("\(r.quota.name) \(rem.map { QuotaFormat.percent($0) + " left" } ?? "—")")
            default:
                VStack(alignment: .leading, spacing: 2) {
                    Text(r.quota.name).font(.headline).widgetAccentable().lineLimit(1)
                    Text(rem.map { "\(QuotaFormat.percent($0)) left · \(h.label)" } ?? "Reset passed — recheck")
                        .font(.caption2).lineLimit(1)
                    if let reset = QuotaFormat.reset(h, now: entry.date) {
                        Text(reset).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
            }
        } else {
            Text("Roomies · no data").font(.caption2)
        }
    }
}

// MARK: - 4. Watch Expiring Soon

struct WatchExpiringSoonWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "LimitBarWatchExpiringSoon", provider: WatchTimelineProvider()) { entry in
            WatchExpiringSoonView(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Expiring Soon")
        .description("Banked free resets and promotional credits nearing expiry.")
        .supportedFamilies([.accessoryRectangular, .accessoryInline])
    }
}

private struct WatchExpiringSoonView: View {
    @Environment(\.widgetFamily) private var family
    var entry: WatchWidgetEntry

    var body: some View {
        let events = AmbientIntelligence.expiringSoon(readings: entry.readings, banked: entry.banked, now: entry.date)
        if let first = events.first {
            if family == .accessoryInline {
                Text("\(first.providerName) expires \(first.countdown(at: entry.date))")
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    Text("EXPIRING SOON").font(.system(size: 9, weight: .bold)).foregroundStyle(.secondary)
                    Text(first.title).font(.caption.weight(.semibold)).lineLimit(1).widgetAccentable()
                    Text("\(first.kind.badgeLabel) · \(first.countdown(at: entry.date))").font(.caption2)
                }
            }
        } else {
            Text("No expiring credits").font(.caption2)
        }
    }
}

@main
struct LimitBarWatchWidgetsBundle: WidgetBundle {
    var body: some Widget {
        WatchAvailableNowWidget()
        WatchNextResetWidget()
        WatchProviderGlanceWidget()
        WatchExpiringSoonWidget()
    }
}
