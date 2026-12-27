#if canImport(WidgetKit)
import LimitBarKit
import SwiftUI
import WidgetKit

// MARK: - Shared Ambient Widget Primitives (used identically by WidgetKit AND the iPhone Widget Gallery)

struct WidgetConfidenceChip: View {
    var confidence: TelemetryConfidence
    var compact: Bool = false

    var body: some View {
        #if os(visionOS)
        HStack(spacing: 3) {
            Image(systemName: confidence.symbol)
                .font(.system(size: compact ? 8.5 : 9.5, weight: .bold))
            Text(confidence.label)
                .font(.system(size: compact ? 9.5 : 10.5, weight: .bold))
                .lineLimit(1)
                .fixedSize()
        }
        .padding(.horizontal, compact ? 7 : 8)
        .padding(.vertical, compact ? 2 : 3)
        .background(Capsule().fill(Color.black.opacity(0.45)))
        .overlay(Capsule().strokeBorder(confidence.tint.opacity(0.75), lineWidth: 0.7))
        .foregroundStyle(confidence.tint)
        #else
        HStack(spacing: 3) {
            Image(systemName: confidence.symbol)
                .font(.system(size: compact ? 8.5 : 9.5, weight: .semibold))
            Text(confidence.label)
                .font(.system(size: compact ? 9 : 10, weight: .semibold))
                .lineLimit(1)
        }
        .padding(.horizontal, compact ? 5 : 6)
        .padding(.vertical, compact ? 1.5 : 2)
        .background(Capsule().fill(confidence.tint.opacity(0.16)))
        .foregroundStyle(confidence.tint)
        #endif
    }
}

struct WidgetEventKindPill: View {
    var kind: LifecycleEventKind

    var body: some View {
        #if os(visionOS)
        Text(kind.shortTag)
            .font(.system(size: 9.5, weight: .bold))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Capsule().fill(Color.black.opacity(0.45)))
            .overlay(Capsule().strokeBorder(kind.tint.opacity(0.75), lineWidth: 0.7))
            .foregroundStyle(kind.tint)
            .lineLimit(1)
            .fixedSize()
        #else
        Text(kind.shortTag)
            .font(.system(size: 9, weight: .semibold))
            .padding(.horizontal, 5)
            .padding(.vertical, 1.5)
            .background(Capsule().fill(kind.tint.opacity(0.16)))
            .foregroundStyle(kind.tint)
            .lineLimit(1)
        #endif
    }
}

struct WidgetProviderDot: View {
    var id: ProviderID
    var size: CGFloat = 18

    var body: some View {
        ZStack {
            Circle()
                .fill(ProviderPalette.color(for: id).opacity(0.18))
            Image(systemName: ProviderPalette.symbol(for: id))
                .font(.system(size: size * 0.52, weight: .semibold))
                .foregroundStyle(ProviderPalette.color(for: id))
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

struct WidgetMiniBar: View {
    var fraction: Double
    var tint: Color
    var dimmed: Bool = false
    var height: CGFloat = 5

    var body: some View {
        GeometryReader { g in
            let clamped = min(1, max(0, fraction))
            ZStack(alignment: .leading) {
                Capsule().fill(tint.opacity(0.18))
                Capsule()
                    .fill(tint.opacity(dimmed ? 0.45 : 1))
                    .frame(width: clamped > 0 ? max(height, g.size.width * clamped) : 0)
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

// MARK: - 1. Core Widget: Available Now

struct AvailableNowSurface: View {
    var report: AvailableNowReport
    var family: WidgetFamily
    var now: Date

    var body: some View {
        switch family {
        #if os(watchOS)
        case .accessoryCorner:
            if let rec = report.recommended, let rem = rec.bindingRemainingPercent {
                Text("\(QuotaFormat.percent(rem))")
                    .font(.headline.monospacedDigit())
                    .widgetCurvesContent()
                    .widgetLabel {
                        Text(rec.reading.quota.name)
                    }
            } else {
                Text(report.staleUnverified.isEmpty ? "—" : "Stale")
                    .widgetCurvesContent()
                    .widgetLabel {
                        Text("Roomies")
                    }
            }
        #endif
        #if !os(visionOS)
        case .accessoryInline:
            if let rec = report.recommended, let rem = rec.bindingRemainingPercent {
                Text("Use \(rec.reading.quota.name) · \(QuotaFormat.percent(rem)) left")
            } else if !report.staleUnverified.isEmpty {
                Text("Roomies · stale data")
            } else {
                Text("Roomies · no verified AI")
            }
        #endif
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 2) {
                Text("AVAILABLE NOW").font(.system(size: 9, weight: .bold)).foregroundStyle(.secondary)
                if let rec = report.recommended, let rem = rec.bindingRemainingPercent {
                    Text(rec.reading.quota.name).font(.headline).widgetAccentable().lineLimit(1)
                    Text("\(QuotaFormat.percent(rem)) left · Verified").font(.caption2).lineLimit(1)
                } else if !report.staleUnverified.isEmpty {
                    Text("Unverified").font(.headline)
                    Text("\(report.staleUnverified.count) stale — recheck").font(.caption2)
                } else {
                    Text("No verified capacity").font(.headline)
                    Text("Open Roomies").font(.caption2)
                }
            }
        case .systemSmall:
            smallBody
        case .systemMedium:
            mediumBody
        #if os(iOS)
        case .systemExtraLarge:
            extraLargeBody
        #endif
        default:
            largeBody
        }
    }

    private var isFixtureOrSample: Bool {
        if let o = report.origin, !o.isReal { return true }
        return false
    }

    private var smallBody: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Available Now")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 2)
                if isFixtureOrSample, let origin = report.origin {
                    SampleDataBadge(origin: origin)
                } else if let rec = report.recommended {
                    WidgetConfidenceChip(confidence: rec.confidence, compact: true)
                } else if !report.staleUnverified.isEmpty {
                    WidgetConfidenceChip(confidence: .stale, compact: true)
                } else {
                    WidgetConfidenceChip(confidence: .unavailable, compact: true)
                }
            }
            if let rec = report.recommended, let rem = rec.bindingRemainingPercent {
                Spacer(minLength: 0)
                HStack(spacing: 6) {
                    WidgetProviderDot(id: rec.id, size: 22)
                    Text(rec.reading.quota.name)
                        .font(.headline.weight(.bold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                Text("\(QuotaFormat.percent(rem))")
                    .font(.system(size: 30, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(rec.capacityState == .verifiedLow ? Color.orange : Color.green)
                    .minimumScaleFactor(0.7)
                    .lineLimit(1)
                Text("left · \(rec.bindingWindow?.label ?? "quota")")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                WidgetMiniBar(
                    fraction: rem / 100.0,
                    tint: rec.capacityState == .verifiedLow ? .orange : ProviderPalette.color(for: rec.id),
                    height: 5
                )
            } else {
                Spacer(minLength: 0)
                Image(systemName: report.staleUnverified.isEmpty ? "questionmark.circle" : "clock.badge.exclamationmark")
                    .font(.title2)
                    .foregroundStyle(report.staleUnverified.isEmpty ? Color.secondary : Color.orange)
                Text(report.staleUnverified.isEmpty ? "No verified capacity" : "Telemetry stale")
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(2)
                Text(report.staleUnverified.isEmpty ? "Unknown is never shown as available" : "Last known only — recheck Mac")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }
    }

    private var mediumBody: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 5) {
                Text("Available Now")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                if let rec = report.recommended, let rem = rec.bindingRemainingPercent {
                    HStack(spacing: 6) {
                        WidgetProviderDot(id: rec.id, size: 22)
                        Text(rec.reading.quota.name)
                            .font(.headline.weight(.bold))
                            .lineLimit(1)
                    }
                    Text("\(QuotaFormat.percent(rem)) left")
                        .font(.system(size: 24, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(rec.capacityState == .verifiedLow ? Color.orange : Color.green)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                    Text(rec.bindingWindow.flatMap { QuotaFormat.reset($0, now: now) } ?? "Verified headroom")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    if isFixtureOrSample, let origin = report.origin {
                        SampleDataBadge(origin: origin)
                    } else {
                        WidgetConfidenceChip(confidence: .verified, compact: true)
                    }
                } else {
                    Spacer(minLength: 0)
                    Text(report.staleUnverified.isEmpty ? "Unavailable" : "Stale data")
                        .font(.headline)
                    Text("Not guaranteed available")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                    WidgetConfidenceChip(confidence: report.staleUnverified.isEmpty ? .unavailable : .stale, compact: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Divider().opacity(0.35)

            VStack(alignment: .leading, spacing: 6) {
                let runners = Array((report.verifiedReady.dropFirst() + report.verifiedLow).prefix(3))
                if runners.isEmpty && report.staleUnverified.isEmpty {
                    Text("No other ready pools")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(runners) { pool in
                        poolCompactRow(pool)
                    }
                    if let stale = report.staleUnverified.first, runners.count < 3 {
                        poolCompactRow(stale)
                    }
                }
                Spacer(minLength: 0)
                if report.staleUnverified.count + report.unavailable.count > 0 {
                    Text("\(report.staleUnverified.count) stale · \(report.unavailable.count) unavailable")
                        .font(.system(size: 9.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var largeBody: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Label("Available Now", systemImage: "bolt.circle.fill")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                if let origin = report.origin, !origin.isReal {
                    SampleDataBadge(origin: origin)
                } else {
                    WidgetConfidenceChip(confidence: report.recommended != nil ? .verified : (report.staleUnverified.isEmpty ? .unavailable : .stale))
                }
            }

            if let rec = report.recommended, let rem = rec.bindingRemainingPercent {
                HStack(spacing: 10) {
                    WidgetProviderDot(id: rec.id, size: 30)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(report.origin?.isReal == false ? "Best sample headroom" : "Best verified headroom")
                            .font(.caption2).foregroundStyle(.secondary)
                        Text("\(rec.reading.quota.name) · \(QuotaFormat.percent(rem)) left")
                            .font(.headline.weight(.bold))
                    }
                    Spacer()
                    if let win = rec.bindingWindow, let r = QuotaFormat.reset(win, now: now) {
                        Text(r)
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.green.opacity(0.10)))
            }

            let allShown = Array((report.verifiedReady + report.verifiedLow + report.staleUnverified + report.unavailable).prefix(6))
            ForEach(allShown) { pool in
                poolCompactRow(pool)
            }
            Spacer(minLength: 0)
            HStack {
                Text("\(report.verifiedReady.count) ready · \(report.verifiedLow.count) low · \(report.staleUnverified.count) stale · \(report.unavailable.count) unavailable")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }

    #if os(iOS)
    private var extraLargeBody: some View {
        HStack(spacing: 18) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label("Available Now", systemImage: "bolt.circle.fill")
                        .font(.headline)
                    Spacer()
                    if let origin = report.origin, !origin.isReal {
                        SampleDataBadge(origin: origin)
                    } else {
                        WidgetConfidenceChip(confidence: report.recommended != nil ? .verified : (report.staleUnverified.isEmpty ? .unavailable : .stale))
                    }
                }
                if let rec = report.recommended, let rem = rec.bindingRemainingPercent {
                    Spacer(minLength: 0)
                    HStack(spacing: 10) {
                        WidgetProviderDot(id: rec.id, size: 34)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(report.origin?.isReal == false ? "Best sample headroom" : "Best verified headroom")
                                .font(.caption).foregroundStyle(.secondary)
                            Text(rec.reading.quota.name)
                                .font(.title2.weight(.bold))
                        }
                    }
                    Text("\(QuotaFormat.percent(rem)) left")
                        .font(.system(size: 40, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(rec.capacityState == .verifiedLow ? Color.orange : Color.green)
                    if let win = rec.bindingWindow {
                        Text([win.label, QuotaFormat.reset(win, now: now)].compactMap { $0 }.joined(separator: " · "))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    WidgetMiniBar(fraction: rem / 100.0, tint: ProviderPalette.color(for: rec.id), height: 7)
                    Spacer(minLength: 0)
                } else {
                    Spacer()
                    Text(report.staleUnverified.isEmpty ? "No verified capacity" : "Telemetry stale")
                        .font(.title3.weight(.bold))
                    Text("Unknown and stale pools are never shown as available.")
                        .font(.footnote).foregroundStyle(.secondary)
                    Spacer()
                }
                Text("\(report.verifiedReady.count) ready · \(report.verifiedLow.count) low · \(report.staleUnverified.count) stale · \(report.unavailable.count) unavailable")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: 260, alignment: .leading)

            Divider().opacity(0.35)

            let allShown = Array((report.verifiedReady + report.verifiedLow + report.verifiedExhausted + report.staleUnverified + report.unavailable).prefix(8))
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)], spacing: 12) {
                ForEach(allShown) { pool in
                    poolCompactRow(pool)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }
    #endif

    private func poolCompactRow(_ pool: EvaluatedPool) -> some View {
        let isVerified = pool.confidence == .verified
        let rem = pool.bindingRemainingPercent
        return VStack(alignment: .leading, spacing: 2.5) {
            HStack(spacing: 5) {
                WidgetProviderDot(id: pool.id, size: 15)
                Text(pool.reading.quota.name)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                Spacer(minLength: 4)
                if isVerified, let rem {
                    Text("\(QuotaFormat.percent(rem)) left")
                        .font(.caption2.monospacedDigit().weight(.semibold))
                        .foregroundStyle(pool.capacityState == .verifiedLow ? Color.orange : Color.primary)
                } else if pool.confidence == .stale {
                    Text("Stale")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.orange)
                } else {
                    Text("—")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
            WidgetMiniBar(
                fraction: isVerified ? (rem ?? 0) / 100.0 : (pool.confidence == .stale ? (rem ?? 0) / 100.0 : 0),
                tint: isVerified ? ProviderPalette.color(for: pool.id) : (pool.confidence == .stale ? .orange : .secondary),
                dimmed: !isVerified,
                height: 4
            )
        }
    }
}

// MARK: - 2. Core Widget: Next Reset + Capacity Clock

struct NextResetSurface: View {
    var events: [LifecycleEvent]
    var family: WidgetFamily
    var now: Date

    var body: some View {
        switch family {
        #if os(watchOS)
        case .accessoryCorner:
            if let first = events.first {
                Text(first.countdown(at: now))
                    .font(.headline.monospacedDigit())
                    .widgetCurvesContent()
                    .widgetLabel {
                        Text("\(first.providerName) \(first.kind.shortTag)")
                    }
            } else {
                Image(systemName: "clock")
                    .widgetCurvesContent()
                    .widgetLabel { Text("Resets") }
            }
        #endif
        #if !os(visionOS)
        case .accessoryInline:
            if let first = events.first {
                Text("\(first.providerName) \(first.kind.shortTag.lowercased()) \(first.countdown(at: now))")
            } else {
                Text("No upcoming resets")
            }
        #endif
        case .accessoryCircular:
            if let first = events.first {
                Gauge(value: 1 - first.fractionRemaining(at: now), in: 0...1) {
                    Text(String(first.providerName.prefix(1)))
                } currentValueLabel: {
                    Text(first.countdown(at: now))
                        .font(.system(size: 10, weight: .bold).monospacedDigit())
                        .minimumScaleFactor(0.6)
                }
                .gaugeStyle(.accessoryCircular)
                .widgetAccentable()
            } else {
                Image(systemName: "clock")
            }
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 2) {
                Text("NEXT RESET").font(.system(size: 9, weight: .bold)).foregroundStyle(.secondary)
                if let first = events.first {
                    Text(first.title).font(.caption.weight(.semibold)).lineLimit(1).widgetAccentable()
                    Text("\(first.kind.badgeLabel) · \(first.countdown(at: now))").font(.caption2).lineLimit(1)
                } else {
                    Text("None scheduled").font(.caption)
                }
            }
        case .systemSmall:
            smallBody
        case .systemMedium:
            mediumBody
        #if os(iOS)
        case .systemExtraLarge:
            extraLargeBody
        #endif
        default:
            largeBody
        }
    }

    private var smallBody: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text("Next Reset").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Spacer()
                if let first = events.first { WidgetEventKindPill(kind: first.kind) }
            }
            if let first = events.first {
                Spacer(minLength: 0)
                Text(first.countdown(at: now))
                    .font(.system(size: 28, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(first.kind.tint)
                    .minimumScaleFactor(0.65)
                    .lineLimit(1)
                Text(first.title)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                Text(first.kind.badgeLabel)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                WidgetMiniBar(fraction: first.fractionRemaining(at: now), tint: first.kind.tint, height: 4)
            } else {
                Spacer(minLength: 0)
                Text("No upcoming resets").font(.subheadline.weight(.semibold))
                Text("Sync Mac to discover").font(.caption2).foregroundStyle(.secondary)
            }
        }
    }

    private var mediumBody: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Label("Capacity Clock", systemImage: "clock.arrow.2.circlepath")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Text("Reset · Promo · Renewal")
                    .font(.system(size: 9.5))
                    .foregroundStyle(.tertiary)
            }
            if events.isEmpty {
                Spacer()
                Text("No upcoming quota resets, promo expiries, or renewals.")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
            } else {
                // Visual Capacity Clock strip (next 7d chronological markers)
                CapacityClockStrip(events: Array(events.prefix(6)), now: now)
                let shown: [LifecycleEvent] = {
                    var rows = Array(events.prefix(3))
                    // If a promo expiry or renewal sits on the clock strip but fell past the first 3 quota resets,
                    // replace row 3 with the soonest non-reset event so plotted orange/purple dots are always explained.
                    if !rows.contains(where: { $0.kind != .quotaReset }),
                       let special = events.first(where: { $0.kind != .quotaReset }),
                       rows.count == 3 {
                        rows[2] = special
                    }
                    return rows
                }()
                ForEach(shown) { ev in
                    eventRow(ev)
                }
            }
        }
    }

    private var largeBody: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("Next Resets & Deadlines", systemImage: "clock.arrow.2.circlepath")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Text("\(events.count) upcoming").font(.caption2).foregroundStyle(.secondary)
            }
            CapacityClockStrip(events: Array(events.prefix(8)), now: now)
            ForEach(Array(events.prefix(7))) { ev in
                eventRow(ev)
            }
            Spacer(minLength: 0)
            HStack(spacing: 10) {
                Label("Reset", systemImage: LifecycleEventKind.quotaReset.symbol).foregroundStyle(LifecycleEventKind.quotaReset.tint)
                Label("Promo expiry", systemImage: LifecycleEventKind.promoCreditExpiry.symbol).foregroundStyle(LifecycleEventKind.promoCreditExpiry.tint)
                Label("Renewal", systemImage: LifecycleEventKind.subscriptionRenewal.symbol).foregroundStyle(LifecycleEventKind.subscriptionRenewal.tint)
            }
            .font(.system(size: 9.5, weight: .medium))
        }
    }

    #if os(iOS)
    private var extraLargeBody: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Capacity Clock & Deadlines", systemImage: "clock.arrow.2.circlepath")
                    .font(.headline)
                Spacer()
                HStack(spacing: 14) {
                    Label("Reset", systemImage: LifecycleEventKind.quotaReset.symbol).foregroundStyle(LifecycleEventKind.quotaReset.tint)
                    Label("Promo expiry", systemImage: LifecycleEventKind.promoCreditExpiry.symbol).foregroundStyle(LifecycleEventKind.promoCreditExpiry.tint)
                    Label("Renewal", systemImage: LifecycleEventKind.subscriptionRenewal.symbol).foregroundStyle(LifecycleEventKind.subscriptionRenewal.tint)
                }
                .font(.caption2.weight(.medium))
            }
            CapacityClockStrip(events: Array(events.prefix(12)), now: now)
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 18), GridItem(.flexible(), spacing: 18)], spacing: 9) {
                ForEach(Array(events.prefix(10))) { ev in
                    eventRow(ev)
                }
            }
            Spacer(minLength: 0)
        }
    }
    #endif

    private func eventRow(_ ev: LifecycleEvent) -> some View {
        HStack(spacing: 6) {
            Circle().fill(ev.kind.tint).frame(width: 6, height: 6)
            Text(ev.title)
                .font(.caption.weight(.medium))
                .lineLimit(1)
            WidgetEventKindPill(kind: ev.kind)
            Spacer(minLength: 4)
            Text(ev.countdown(at: now))
                .font(.caption.monospacedDigit().weight(.semibold))
                .foregroundStyle(ev.kind == .promoCreditExpiry ? Color.orange : Color.primary)
        }
    }
}

/// Chronological 7-day Capacity Clock strip plotting upcoming resets, promo expiries, and renewals
/// on a piecewise 3-zone scale (0–24h | 1–3d | 3–7d) so tick marks and labels align accurately.
struct CapacityClockStrip: View {
    var events: [LifecycleEvent]
    var now: Date

    private func normalizedPosition(for date: Date) -> Double {
        let dt = max(0, date.timeIntervalSince(now))
        let day: TimeInterval = 86_400
        if dt <= day {
            return (dt / day) * (1.0 / 3.0)
        } else if dt <= 3 * day {
            return (1.0 / 3.0) + ((dt - day) / (2 * day)) * (1.0 / 3.0)
        } else {
            return min(0.98, (2.0 / 3.0) + ((dt - 3 * day) / (4 * day)) * (1.0 / 3.0))
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.09)).frame(height: 6)
                    // Exact 24h (33.3%) and 3d (66.7%) ticks
                    Rectangle()
                        .fill(Color.primary.opacity(0.24))
                        .frame(width: 1, height: 10)
                        .offset(x: g.size.width * (1.0 / 3.0))
                    Rectangle()
                        .fill(Color.primary.opacity(0.24))
                        .frame(width: 1, height: 10)
                        .offset(x: g.size.width * (2.0 / 3.0))
                    ForEach(events) { ev in
                        let pos = max(0.02, normalizedPosition(for: ev.date))
                        Circle()
                            .fill(ev.kind.tint)
                            .frame(width: 8, height: 8)
                            .overlay(Circle().stroke(Color.white.opacity(0.85), lineWidth: 1))
                            .offset(x: g.size.width * pos - 4)
                    }
                }
            }
            .frame(height: 12)
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Text("Now")
                    Text("24h").position(x: g.size.width * (1.0 / 3.0), y: 5)
                    Text("3d").position(x: g.size.width * (2.0 / 3.0), y: 5)
                    HStack { Spacer(); Text("7d") }
                }
            }
            .frame(height: 11)
            .font(.system(size: 8.5).monospacedDigit())
            .foregroundStyle(.tertiary)
        }
    }
}

// MARK: - 3. Core Widget: AI Fleet + Fleet Health

struct AIFleetSurface: View {
    var fleet: FleetHealthReport
    var family: WidgetFamily
    var now: Date

    var body: some View {
        switch family {
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 2) {
                Text("AI FLEET").font(.system(size: 9, weight: .bold)).foregroundStyle(.secondary)
                Text(fleet.headlineSummary).font(.caption.weight(.bold)).widgetAccentable().lineLimit(1)
                if let avg = fleet.verifiedAverageRemainingPercent {
                    Text("Avg \(QuotaFormat.percent(avg)) verified left").font(.caption2)
                } else {
                    Text("No verified capacity").font(.caption2)
                }
            }
        case .systemSmall:
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Fleet Health").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    Spacer()
                    if let avg = fleet.verifiedAverageRemainingPercent {
                        Text(QuotaFormat.percent(avg))
                            .font(.caption.monospacedDigit().weight(.bold))
                            .foregroundStyle(.green)
                    }
                }
                Text(fleet.headlineSummary)
                    .font(.subheadline.weight(.bold))
                    .lineLimit(1)
                ForEach(Array(fleet.pools.prefix(3))) { pool in
                    fleetRow(pool, compact: true)
                }
                Spacer(minLength: 0)
            }
        case .systemMedium:
            VStack(alignment: .leading, spacing: 7) {
                fleetHeader
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 7) {
                    ForEach(Array(fleet.pools.prefix(6))) { pool in
                        fleetRow(pool, compact: true)
                    }
                }
                Spacer(minLength: 0)
                let hiddenCount = max(0, fleet.pools.count - 6)
                if hiddenCount > 0 || fleet.staleCount + fleet.unavailableCount > 0 {
                    let parts = [
                        hiddenCount > 0 ? "+\(hiddenCount) more" : nil,
                        fleet.staleCount > 0 ? "\(fleet.staleCount) stale" : nil,
                        fleet.unavailableCount > 0 ? "\(fleet.unavailableCount) unavailable" : nil,
                    ].compactMap { $0 }.joined(separator: " · ")
                    Text("\(parts) · unknowns excluded from avg")
                        .font(.system(size: 9.5))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
            }
        #if os(iOS)
        case .systemExtraLarge:
            VStack(alignment: .leading, spacing: 12) {
                fleetHeader
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)], spacing: 12) {
                    ForEach(Array(fleet.pools.prefix(12))) { pool in
                        fleetRow(pool, compact: false)
                    }
                }
                Spacer(minLength: 0)
                Text("Shared pools deduplicated · unknown and stale capacity excluded from fleet average")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
        #endif
        default:
            VStack(alignment: .leading, spacing: 9) {
                fleetHeader
                ForEach(Array(fleet.pools.prefix(8))) { pool in
                    fleetRow(pool, compact: false)
                }
                Spacer(minLength: 0)
                Text("Shared pools deduplicated · unknown capacity excluded from average")
                    .font(.system(size: 9.5))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }
        }
    }

    private var fleetHeader: some View {
        HStack(spacing: 6) {
            Label("AI Fleet", systemImage: "square.grid.2x2.fill")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            Text("· \(fleet.headlineSummary)")
                .font(.caption.weight(.semibold))
                .lineLimit(1)
            Spacer()
            if let origin = fleet.nonRealOrigin {
                SampleDataBadge(origin: origin)
            } else if let avg = fleet.verifiedAverageRemainingPercent {
                Text("\(QuotaFormat.percent(avg)) avg left")
                    .font(.caption2.monospacedDigit().weight(.semibold))
                    .foregroundStyle(.green)
            }
        }
    }

    private func fleetRow(_ pool: EvaluatedPool, compact: Bool) -> some View {
        let verified = pool.confidence == .verified
        let rem = pool.bindingRemainingPercent
        return VStack(alignment: .leading, spacing: 2.5) {
            HStack(spacing: 5) {
                WidgetProviderDot(id: pool.id, size: compact ? 15 : 18)
                Text(pool.reading.quota.name)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                if !compact, !pool.mergedSharedIDs.isEmpty {
                    Text("+shared")
                        .font(.system(size: 8.5, weight: .medium))
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 2)
                if verified, let rem {
                    Text(QuotaFormat.percent(rem))
                        .font(.caption2.monospacedDigit().weight(.bold))
                        .foregroundStyle(pool.capacityState == .verifiedExhausted ? Color.red
                                         : pool.capacityState == .verifiedLow ? Color.orange : Color.primary)
                } else {
                    Text(pool.confidence == .stale ? "Stale" : "—")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(pool.confidence == .stale ? Color.orange : Color.secondary)
                }
            }
            let barTint: Color = {
                if !verified { return pool.confidence == .stale ? .orange : .secondary }
                switch pool.capacityState {
                case .verifiedExhausted: return .red
                case .verifiedLow: return .orange
                default: return ProviderPalette.color(for: pool.id)
                }
            }()
            WidgetMiniBar(
                fraction: (verified || pool.confidence == .stale) ? (rem ?? 0) / 100.0 : 0,
                tint: barTint,
                dimmed: !verified,
                height: compact ? 3.5 : 4.5
            )
        }
    }
}

// MARK: - 4. Secondary Widget: Quota Guardian

struct QuotaGuardianSurface: View {
    var alerts: [GuardianAlert]
    var family: WidgetFamily

    var body: some View {
        switch family {
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 2) {
                Text("QUOTA GUARDIAN").font(.system(size: 9, weight: .bold)).foregroundStyle(.secondary)
                if let top = alerts.first {
                    Text(top.headline).font(.caption.weight(.semibold)).lineLimit(2).widgetAccentable()
                } else {
                    Text("All pools calm").font(.caption)
                }
            }
        case .systemSmall:
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Guardian").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    Spacer()
                    WidgetConfidenceChip(confidence: alerts.first?.confidence ?? .verified, compact: true)
                }
                if let top = alerts.first {
                    Spacer(minLength: 0)
                    Image(systemName: icon(for: top))
                        .font(.title3)
                        .foregroundStyle(tint(for: top))
                    Text(top.headline)
                        .font(.caption.weight(.bold))
                        .lineLimit(3)
                    Text(top.detail)
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                } else {
                    Spacer(minLength: 0)
                    Image(systemName: "checkmark.shield.fill").font(.title2).foregroundStyle(.green)
                    Text("No burn alerts").font(.subheadline.weight(.semibold))
                    Text("Pacing looks sustainable").font(.caption2).foregroundStyle(.secondary)
                }
            }
        default:
            #if os(watchOS)
            let cap = 2
            #else
            let cap = family == .systemLarge ? 5 : 3
            #endif
            VStack(alignment: .leading, spacing: 7) {
                HStack {
                    Label("Quota Guardian", systemImage: "shield.lefthalf.filled")
                        .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    Spacer()
                    WidgetConfidenceChip(confidence: alerts.first?.confidence ?? .verified, compact: true)
                }
                if alerts.isEmpty {
                    Spacer()
                    Label("No exhaustion risks or burn spikes detected.", systemImage: "checkmark.shield.fill")
                        .font(.caption).foregroundStyle(.green)
                    Spacer()
                } else {
                    ForEach(Array(alerts.prefix(cap))) { alert in
                        HStack(alignment: .top, spacing: 7) {
                            Image(systemName: icon(for: alert))
                                .font(.caption)
                                .foregroundStyle(tint(for: alert))
                                .frame(width: 14)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(alert.headline)
                                    .font(.caption.weight(.semibold))
                                    .lineLimit(1)
                                Text(alert.detail)
                                    .font(.system(size: 10))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 0)
                        }
                    }
                    Spacer(minLength: 0)
                }
            }
        }
    }

    private func icon(for a: GuardianAlert) -> String {
        switch a.category {
        case .exhaustionRisk: return "flame.fill"
        case .burnSpike: return "waveform.path.ecg"
        case .resetHarvest: return "leaf.fill"
        case .promoExpiring: return "hourglass.bottomhalf.filled"
        case .staleTelemetry: return "clock.badge.exclamationmark"
        }
    }

    private func tint(for a: GuardianAlert) -> Color {
        switch a.severity {
        case .critical: return .red
        case .warning: return .orange
        case .opportunity: return .teal
        case .info: return .secondary
        }
    }
}

// MARK: - 5. Secondary Widget: Usage Forecast

struct UsageForecastSurface: View {
    var items: [QuotaForecastItem]
    var family: WidgetFamily
    var now: Date

    var body: some View {
        #if os(watchOS)
        let cap = 2
        #else
        let cap = family == .systemLarge ? 6 : family == .systemMedium ? 3 : 2
        #endif
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Label("Usage Forecast", systemImage: "chart.line.uptrend.xyaxis")
                    .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Spacer()
                WidgetConfidenceChip(confidence: .estimated, compact: true)
            }
            if items.isEmpty {
                Spacer()
                Text("Need verified readings to project burn runway.")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
            } else {
                ForEach(Array(items.prefix(cap))) { item in
                    VStack(alignment: .leading, spacing: 2.5) {
                        HStack(spacing: 5) {
                            WidgetProviderDot(id: item.providerID, size: 15)
                            Text("\(item.providerName) · \(item.windowLabel)")
                                .font(.caption.weight(.semibold)).lineLimit(1)
                            Spacer(minLength: 4)
                            Text(item.paceSummary)
                                .font(.caption2.monospacedDigit().weight(.medium))
                                .foregroundStyle(item.estimatedExhaustionAt != nil ? Color.orange : Color.secondary)
                                .lineLimit(1)
                        }
                        WidgetMiniBar(
                            fraction: item.usedPercent / 100.0,
                            tint: item.estimatedExhaustionAt != nil ? .orange : ProviderPalette.color(for: item.providerID),
                            height: 4
                        )
                    }
                }
                Spacer(minLength: 0)
            }
        }
    }
}

// MARK: - 6. Secondary Widget: Subscription Intelligence / Subscription Pulse

struct SubscriptionPulseSurface: View {
    var report: SubscriptionIntelligenceReport
    var family: WidgetFamily
    var now: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Label("Subscription Pulse", systemImage: "creditcard.and.123")
                    .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Spacer()
                WidgetConfidenceChip(confidence: .estimated, compact: true)
            }

            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(UsageCost.formatWholeUSD(report.knownMonthlySpendUSD) + "/mo")
                        .font(.system(size: 20, weight: .bold, design: .rounded).monospacedDigit())
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                    Text("Known plans (excl. est.)").font(.system(size: 9.5)).foregroundStyle(.secondary)
                }
                Divider().frame(height: 28)
                VStack(alignment: .leading, spacing: 1) {
                    Text(UsageCost.formatWholeUSD(report.estimatedMonthlyValueUSD) + "/mo")
                        .font(.system(size: 20, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(.green)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                    Text("Est. value").font(.system(size: 9.5)).foregroundStyle(.secondary)
                }
                Spacer(minLength: 4)
                if report.underusedCount > 0 {
                    Text("\(report.underusedCount) underused")
                        .font(.caption2.weight(.semibold))
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Capsule().fill(Color.orange.opacity(0.16)))
                        .foregroundStyle(.orange)
                }
            }

            #if os(watchOS)
            let cap = 2
            #else
            let cap = family == .systemLarge ? 5 : 2
            #endif
            ForEach(Array(report.items.prefix(cap))) { item in
                HStack(spacing: 6) {
                    WidgetProviderDot(id: item.id, size: 15)
                    Text(item.providerName).font(.caption.weight(.semibold)).lineLimit(1)
                    Text(item.planName).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                    Spacer()
                    Text(item.tier.rawValue)
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(item.tier == .underused ? Color.orange
                                         : item.tier == .highValue ? Color.green : Color.secondary)
                }
            }

            Spacer(minLength: 0)
            if let renewal = report.nextRenewal {
                HStack(spacing: 4) {
                    WidgetEventKindPill(kind: .subscriptionRenewal)
                    Text("\(renewal.providerName) in \(renewal.countdown(at: now))")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            } else if let hint = report.redundancyHint {
                Text(hint).font(.system(size: 9.5)).foregroundStyle(.orange).lineLimit(1)
            }
        }
    }
}

// MARK: - 7. Secondary Widget: Usage History

struct UsageHistorySurface: View {
    var report: UsageHistoryReport
    var family: WidgetFamily

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label("Usage History", systemImage: "chart.bar.fill")
                    .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Spacer()
                WidgetConfidenceChip(confidence: .estimated, compact: true)
            }
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(UsageCost.formatWholeUSD(report.totalWeekUSD))
                    .font(.system(size: 24, weight: .bold, design: .rounded).monospacedDigit())
                Text("7d · \(UsageCost.formatWholeUSD(report.totalTodayUSD)) today")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            let maxUSD = max(1, report.items.compactMap(\.weekUSD).max() ?? 1)
            #if os(watchOS)
            let cap = 2
            let nameWidth: CGFloat = 54
            #else
            let cap = family == .systemSmall ? 2 : 4
            let nameWidth: CGFloat = family == .systemSmall ? 54 : 68
            #endif
            ForEach(Array(report.items.prefix(cap))) { item in
                let isStaleOrUnavailable = item.confidence == .stale || item.confidence == .unavailable
                HStack(spacing: 6) {
                    Text(item.providerName)
                        .font(.caption2.weight(.semibold))
                        .frame(width: nameWidth, alignment: .leading)
                        .lineLimit(1)
                    WidgetMiniBar(
                        fraction: isStaleOrUnavailable ? 0 : (item.weekUSD ?? 0) / maxUSD,
                        tint: isStaleOrUnavailable ? .orange : ProviderPalette.color(for: item.id),
                        dimmed: isStaleOrUnavailable || item.weekUSD == nil,
                        height: 5
                    )
                    Text(isStaleOrUnavailable ? item.confidence.label : (item.weekUSD.map(UsageCost.formatWholeUSD) ?? "—"))
                        .font(.caption2.monospacedDigit().weight(.semibold))
                        .foregroundStyle(isStaleOrUnavailable ? Color.orange : Color.primary)
                        .frame(width: 40, alignment: .trailing)
                }
            }
            if report.items.count > cap {
                Text("+\(report.items.count - cap) more included in total")
                    .font(.system(size: 9.5))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
    }
}

// MARK: - 8. Creative Widget: Model Availability (independently verifiable per-model buckets only)

struct ModelAvailabilitySurface: View {
    var items: [ModelAllowanceItem]
    var family: WidgetFamily
    var now: Date
    var origin: DataOrigin? = nil

    var body: some View {
        #if os(watchOS)
        let cap = 3
        #else
        let cap = family == .systemLarge ? 7 : 3
        #endif
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Label("Model Availability", systemImage: "cpu")
                    .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Spacer()
                if let origin, !origin.isReal {
                    SampleDataBadge(origin: origin)
                } else {
                    let headerConfidence: TelemetryConfidence = items.isEmpty
                        ? .unavailable
                        : (items.allSatisfy { $0.confidence == .verified } ? .verified
                           : (items.contains { $0.confidence == .stale } ? .stale : .unavailable))
                    WidgetConfidenceChip(confidence: headerConfidence, compact: true)
                }
            }
            if items.isEmpty {
                Spacer()
                Text("No independently verifiable per-model allowances reported.")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
            } else {
                ForEach(Array(items.prefix(cap))) { item in
                    VStack(alignment: .leading, spacing: 2.5) {
                        HStack(spacing: 5) {
                            WidgetProviderDot(id: item.providerID, size: 15)
                            Text("\(item.providerName) · \(item.modelLabel)")
                                .font(.caption.weight(.semibold)).lineLimit(1)
                            Spacer(minLength: 4)
                            if item.confidence == .verified, let rem = item.remainingPercent {
                                Text("\(QuotaFormat.percent(rem)) left")
                                    .font(.caption2.monospacedDigit().weight(.bold))
                            } else {
                                Text(item.confidence.label)
                                    .font(.caption2)
                                    .foregroundStyle(item.confidence.tint)
                            }
                        }
                        WidgetMiniBar(
                            fraction: item.confidence == .verified ? (item.remainingPercent ?? 0) / 100.0 : 0,
                            tint: ProviderPalette.color(for: item.providerID),
                            dimmed: item.confidence != .verified,
                            height: 4
                        )
                    }
                }
                Spacer(minLength: 0)
            }
        }
    }
}
#endif
