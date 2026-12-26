import LimitBarKit
import SwiftUI
import WidgetKit

/// Ambient Intelligence & Live Widget Preview tab (`Pulse`) inside the iPhone Companion.
/// Uses the exact same `AmbientIntelligence` engine and shared widget surfaces as WidgetKit,
/// preserving strict verified / estimated / stale / unavailable separation.
struct AmbientPulseView: View {
    @EnvironmentObject private var store: CompanionStore
    var bankedResets: [BankedReset]

    private var readings: [ProviderReading] { store.trackedReadings }
    private var now: Date { store.now }
    private var macSilent: Bool { store.macIsSilent && store.snapshot.hasRealData }

    var body: some View {
        let available = AmbientIntelligence.availableNow(readings: readings, now: now, macSilent: macSilent)
        let events = AmbientIntelligence.lifecycleEvents(readings: readings, banked: bankedResets, now: now, macSilent: macSilent)
        let fleet = AmbientIntelligence.fleetHealth(readings: readings, now: now, macSilent: macSilent)
        let alerts = AmbientIntelligence.quotaGuardian(readings: readings, banked: bankedResets, history: store.quotaHistory, now: now, macSilent: macSilent)
        let forecasts = AmbientIntelligence.usageForecast(readings: readings, history: store.quotaHistory, now: now, macSilent: macSilent)
        let subs = AmbientIntelligence.subscriptionIntelligence(readings: readings, banked: bankedResets, now: now, macSilent: macSilent)
        let history = AmbientIntelligence.usageHistory(readings: readings, now: now, macSilent: macSilent)
        let models = AmbientIntelligence.modelAvailability(readings: readings, now: now, macSilent: macSilent)

        ScrollView {
            LazyVStack(spacing: 14) {
                if let origin = store.snapshot.nonRealOrigin {
                    HStack(spacing: 8) {
                        SampleDataBadge(origin: origin)
                        Text("Fixture / demo preview — not live account verification.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .phoneGlassCard(cornerRadius: 16)
                }

                // Core 1: Available Now
                widgetTile(title: "Available Now", subtitle: "Core widget · Verified vs Stale / Unavailable", height: 158) {
                    AvailableNowSurface(report: available, family: .systemMedium, now: now)
                }
                .accessibilityIdentifier("pulse-available-now")

                // Core 2: Next Reset & Capacity Clock
                widgetTile(title: "Next Reset · Capacity Clock", subtitle: "Quota reset vs Promo expiry vs Plan renewal", height: 166) {
                    NextResetSurface(events: events, family: .systemMedium, now: now)
                }
                .accessibilityIdentifier("pulse-next-reset")

                // Core 3: AI Fleet & Fleet Health
                widgetTile(title: "AI Fleet · Fleet Health", subtitle: "Shared pools deduplicated · unknowns excluded", height: 168) {
                    AIFleetSurface(fleet: fleet, family: .systemMedium, now: now)
                }
                .accessibilityIdentifier("pulse-ai-fleet")

                // Secondary: Quota Guardian
                widgetTile(title: "Quota Guardian", subtitle: "Calibrated burn alerts & expiring credits", height: 156) {
                    QuotaGuardianSurface(alerts: alerts, family: .systemMedium)
                }
                .accessibilityIdentifier("pulse-quota-guardian")

                // Secondary: Usage Forecast
                widgetTile(title: "Usage Forecast", subtitle: "Estimated runway before reset", height: 156) {
                    UsageForecastSurface(items: forecasts, family: .systemMedium, now: now)
                }
                .accessibilityIdentifier("pulse-usage-forecast")

                // Secondary: Subscription Intelligence
                widgetTile(title: "Subscription Intelligence", subtitle: "Discovered spend, estimated value & renewals", height: 176) {
                    SubscriptionPulseSurface(report: subs, family: .systemMedium, now: now)
                }
                .accessibilityIdentifier("pulse-subscription-intelligence")

                // Secondary: Usage History
                widgetTile(title: "Usage History", subtitle: "7-day & today estimated activity", height: 156) {
                    UsageHistorySurface(report: history, family: .systemMedium)
                }
                .accessibilityIdentifier("pulse-usage-history")

                // Creative: Model Availability (only when independently verifiable model pools exist)
                if !models.isEmpty {
                    widgetTile(title: "Model Availability", subtitle: "Independently verifiable per-model pools", height: 156) {
                        ModelAvailabilitySurface(items: models, family: .systemMedium, now: now)
                    }
                    .accessibilityIdentifier("pulse-model-availability")
                }

                // Compact Small Widget Pair Preview (Available Now Small + Next Reset Small)
                VStack(alignment: .leading, spacing: 6) {
                    Text("Home Screen Small Previews")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 4)
                    HStack(spacing: 12) {
                        AvailableNowSurface(report: available, family: .systemSmall, now: now)
                            .padding(14)
                            .frame(maxWidth: .infinity, minHeight: 156, maxHeight: 156, alignment: .topLeading)
                            .phoneGlassCard(cornerRadius: 22)
                        NextResetSurface(events: events, family: .systemSmall, now: now)
                            .padding(14)
                            .frame(maxWidth: .infinity, minHeight: 156, maxHeight: 156, alignment: .topLeading)
                            .phoneGlassCard(cornerRadius: 22)
                    }
                }
                .accessibilityIdentifier("pulse-small-previews")

                Color.clear.frame(height: 64)
            }
            .padding(.horizontal, 16)
            .padding(.top, 6)
        }
        .refreshable { await store.sync(reason: "pull") }
    }

    private func widgetTile<Content: View>(
        title: String,
        subtitle: String,
        height: CGFloat,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Spacer()
                Text(subtitle).font(.system(size: 10)).foregroundStyle(.tertiary).lineLimit(1)
            }
            .padding(.horizontal, 4)

            content()
                .padding(14)
                .frame(maxWidth: .infinity, minHeight: height, alignment: .topLeading)
                .phoneGlassCard(cornerRadius: 22)
        }
    }
}
