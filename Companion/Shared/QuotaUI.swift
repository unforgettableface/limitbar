import LimitBarKit
import SwiftUI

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
        Label(origin == .fixture ? "Test data" : "Sample data", systemImage: "flask")
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(Capsule().fill(Color.purple.opacity(0.2)))
            .foregroundStyle(.purple)
    }
}

enum CompanionConfig {
    /// From Info.plist (set from build settings), so bundle prefixes live in one xcconfig.
    static var appGroup: String { Bundle.main.object(forInfoDictionaryKey: "LBAppGroup") as? String ?? "group.local.limitbar" }
    static var cloudContainer: String {
        Bundle.main.object(forInfoDictionaryKey: "LBCloudContainer") as? String ?? "iCloud.local.limitbar"
    }
    static var sharedDirectory: URL {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup)
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    }
    static var files: CompanionFiles { CompanionFiles(directory: sharedDirectory) }
    static let widgetKind = "LimitBarProviderWidget"
}

/// Phase 1: no purchases yet. Release builds are always free; DEBUG builds may override in Settings.
struct LocalEntitlements: EntitlementSource {
    var settings: CompanionSettings
    var tier: CompanionTier {
        #if DEBUG
        return settings.debugTier ?? .free
        #else
        return .free
        #endif
    }
}
