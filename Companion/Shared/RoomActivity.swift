#if canImport(ActivityKit)
import ActivityKit
import LimitBarKit
import SwiftUI

/// Ring colours a user can give a provider. They tint only the Live Activity / Dynamic Island ring, so a model can
/// be told apart at a glance; in-app rings and bars keep their level colours.
enum RingColor: String, Codable, CaseIterable, Hashable, Sendable {
    case orange, blue, green, purple, pink, teal, yellow, red, indigo, white

    var color: Color {
        switch self {
        case .orange: return .orange
        case .blue: return .blue
        case .green: return .green
        case .purple: return .purple
        case .pink: return .pink
        case .teal: return .teal
        case .yellow: return .yellow
        case .red: return .red
        case .indigo: return .indigo
        case .white: return .white
        }
    }
    var name: String { rawValue.capitalized }

    /// A stable default per provider, so two live providers rarely start out the same colour.
    static func `default`(for id: ProviderID) -> RingColor {
        let all = RingColor.allCases
        return all[Int(id.rawValue.unicodeScalars.reduce(0) { ($0 &* 31 &+ $1.value) } % UInt32(all.count - 1))]
    }
}

/// One Live Activity for all live-tracked providers. iOS shows at most one activity in the compact Dynamic
/// Island (others shrink to minimal), so several providers share one activity: up to two rings each side.
struct RoomActivityAttributes: ActivityAttributes {
    struct Ring: Codable, Hashable, Identifiable, Sendable {
        var id: String              // provider id (or account-scoped key)
        var name: String
        var window: String          // "5-hour", "Week", …
        /// Stable window ID when a specific window is pinned (e.g. "5-hour"); nil for legacy activities.
        var windowID: String? = nil
        var usedPercent: Double?
        /// Operational expiry boundary. For a date-only reset this is the end of the raw provider day.
        var resetsAt: Date?
        /// Ready-formatted raw provider day for a date-only reset; nil for timed resets and older payloads.
        var resetText: String? = nil
        var color: RingColor
        var stale: Bool
        /// When the provider was last read (nil in activities started by older builds).
        var takenAt: Date? = nil

        /// The ring as it should look at `now`, without the app running: a window whose reset has passed shows
        /// no stale percentage and never falsely claims verified replenishment before a fresh reading arrives.
        func asOf(_ now: Date, systemStale: Bool = false, policy: FreshnessPolicy = .standard) -> Ring {
            var r = self
            if let reset = resetsAt, reset <= now {
                r.usedPercent = nil
                r.resetsAt = nil
                r.resetText = nil
                r.window = "Reset"
            }
            let skewed = takenAt.map { policy.isFutureSkewed($0, now: now) } ?? false
            let old = takenAt.map { now.timeIntervalSince($0) > policy.freshFor } ?? false
            r.stale = stale || old || skewed || systemStale
            return r
        }
    }
    struct ContentState: Codable, Hashable, Sendable {
        var rings: [Ring]

        /// When iOS should next redraw on its own: the first moment a ring's look changes (a reading stops being
        /// Live, or a window resets), no later than `fallback` from now and no sooner than a minute.
        func nextChange(after now: Date, fallback: TimeInterval = 45 * 60,
                        policy: FreshnessPolicy = .standard) -> Date {
            var moments = [now.addingTimeInterval(fallback)]
            for r in rings {
                if let t = r.takenAt {
                    if policy.isFutureSkewed(t, now: now), t.addingTimeInterval(-policy.maxFutureSkew) > now {
                        moments.append(t.addingTimeInterval(-policy.maxFutureSkew))
                    }
                    if t.addingTimeInterval(policy.freshFor) > now { moments.append(t.addingTimeInterval(policy.freshFor)) }
                }
                if let reset = r.resetsAt, reset > now { moments.append(reset) }
            }
            return max(now.addingTimeInterval(60), moments.min()!)
        }
    }
    static let maxRings = 4
}

/// A small coloured progress ring for the Live Activity and Dynamic Island: the fraction used, in the user's colour.
struct ActivityRing: View {
    var ring: RoomActivityAttributes.Ring
    var lineWidth: CGFloat = 3
    var showsPercent = false

    var body: some View {
        let fraction = min(1, max(0, (ring.usedPercent ?? 0) / 100))
        ZStack {
            Circle().stroke(ring.color.color.opacity(0.25), lineWidth: lineWidth)
            Circle().trim(from: 0, to: fraction)
                .stroke(ring.color.color.opacity(ring.stale ? 0.5 : 1),
                        style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
            if showsPercent {
                Text(QuotaFormat.percent(ring.usedPercent))
                    .font(.system(.callout, design: .rounded).weight(.semibold)).monospacedDigit()
                    .minimumScaleFactor(0.5).lineLimit(1)
                    .padding(lineWidth + 2)
            }
        }
        .accessibilityElement()
        .accessibilityLabel("\(ring.name) \(ring.window): \(QuotaFormat.percent(ring.usedPercent)) used")
    }
}
#endif
