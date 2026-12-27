import LimitBarKit
import SwiftUI
import WidgetKit

/// Ambient Intelligence & Live Widget Preview tab (`Pulse`) inside the iPhone Companion.
/// Uses the exact same `AmbientIntelligence` engine and shared widget surfaces as WidgetKit,
/// preserving strict verified / estimated / stale / unavailable separation and honest fixture labeling.
struct AmbientPulseView: View {
    @EnvironmentObject private var store: CompanionStore
    var bankedResets: [BankedReset]

    private var readings: [ProviderReading] {
        #if DEBUG
        if ScreenshotData.isOn {
            // Hard invariant #6: simulator fixtures are explicitly tagged `.fixture`, never presented as live verification.
            return store.trackedReadings.map { r in
                var copy = r
                copy.origin = .fixture
                return copy
            }
        }
        #endif
        return store.trackedReadings
    }

    private var fixtureOrigin: DataOrigin? {
        #if DEBUG
        if ScreenshotData.isOn { return .fixture }
        #endif
        return store.snapshot.nonRealOrigin
    }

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
            LazyVStack(spacing: 12) {
                if let origin = fixtureOrigin {
                    HStack(spacing: 8) {
                        SampleDataBadge(origin: origin)
                        Text("Simulator fixture — not live-account verification.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .phoneGlassCard(cornerRadius: 16)
                }

                sectionHeader("Core Widgets")

                AvailableNowSurface(report: available, family: .systemMedium, now: now)
                    .padding(14)
                    .frame(maxWidth: .infinity, minHeight: 146, alignment: .topLeading)
                    .phoneGlassCard(cornerRadius: 22)
                    .accessibilityIdentifier("pulse-available-now")

                NextResetSurface(events: events, family: .systemMedium, now: now)
                    .padding(14)
                    .frame(maxWidth: .infinity, minHeight: 152, alignment: .topLeading)
                    .phoneGlassCard(cornerRadius: 22)
                    .accessibilityIdentifier("pulse-next-reset")

                AIFleetSurface(fleet: fleet, family: .systemMedium, now: now)
                    .padding(14)
                    .frame(maxWidth: .infinity, minHeight: 154, alignment: .topLeading)
                    .phoneGlassCard(cornerRadius: 22)
                    .accessibilityIdentifier("pulse-ai-fleet")

                sectionHeader("Ambient Intelligence")

                QuotaGuardianSurface(alerts: alerts, family: .systemMedium)
                    .padding(14)
                    .frame(maxWidth: .infinity, minHeight: 144, alignment: .topLeading)
                    .phoneGlassCard(cornerRadius: 22)
                    .accessibilityIdentifier("pulse-quota-guardian")

                UsageForecastSurface(items: forecasts, family: .systemMedium, now: now)
                    .padding(14)
                    .frame(maxWidth: .infinity, minHeight: 136, alignment: .topLeading)
                    .phoneGlassCard(cornerRadius: 22)
                    .accessibilityIdentifier("pulse-usage-forecast")

                SubscriptionPulseSurface(report: subs, family: .systemMedium, now: now)
                    .padding(14)
                    .frame(maxWidth: .infinity, minHeight: 156, alignment: .topLeading)
                    .phoneGlassCard(cornerRadius: 22)
                    .accessibilityIdentifier("pulse-subscription-intelligence")

                UsageHistorySurface(report: history, family: .systemMedium)
                    .padding(14)
                    .frame(maxWidth: .infinity, minHeight: 144, alignment: .topLeading)
                    .phoneGlassCard(cornerRadius: 22)
                    .accessibilityIdentifier("pulse-usage-history")

                if !models.isEmpty {
                    ModelAvailabilitySurface(items: models, family: .systemMedium, now: now, origin: store.activeNonRealOrigin)
                        .padding(14)
                        .frame(maxWidth: .infinity, minHeight: 136, alignment: .topLeading)
                        .phoneGlassCard(cornerRadius: 22)
                        .accessibilityIdentifier("pulse-model-availability")
                }

                sectionHeader("Home Screen Small Previews")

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
                .accessibilityIdentifier("pulse-small-previews")

                Color.clear.frame(height: 88)
            }
            .padding(.horizontal, 16)
            .padding(.top, 6)
        }
        .refreshable { await store.sync(reason: "pull") }
    }

    private func sectionHeader(_ title: String) -> some View {
        HStack {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            Spacer()
        }
        .padding(.horizontal, 4)
        .padding(.top, 4)
    }
}
