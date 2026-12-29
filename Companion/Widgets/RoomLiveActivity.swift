import ActivityKit
import LimitBarKit
import SwiftUI
import WidgetKit

/// Lock Screen card and Dynamic Island for the live-tracked providers (one shared activity, up to 4 rings).
struct RoomLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: RoomActivityAttributes.self) { context in
            LockScreenRings(rings: Self.shown(context.state.rings, stale: context.isStale))
                .padding(16)
                .activityBackgroundTint(Color.clear)
                .activitySystemActionForegroundColor(.primary)
        } dynamicIsland: { context in
            let rings = Self.shown(context.state.rings, stale: context.isStale)
            let (lead, trail) = Self.split(rings)
            let singleRing = rings.count == 1 ? rings.first : nil
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    if let first = singleRing {
                        HStack(spacing: 6) {
                            ActivityRing(ring: first, lineWidth: 3)
                                .frame(width: 22, height: 22)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(first.name).font(.caption.weight(.semibold)).lineLimit(1)
                                Text(first.window).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                            }
                        }
                    }
                }
                DynamicIslandExpandedRegion(.trailing) {
                    if let first = singleRing {
                        if first.resetText == nil, let reset = first.resetsAt, reset > Date(), !first.stale {
                            VStack(alignment: .trailing, spacing: 1) {
                                Text("Refills in").font(.system(size: 9)).foregroundStyle(.secondary)
                                Text(timerInterval: Date()...reset, countsDown: true)
                                    .font(.caption.weight(.semibold).monospacedDigit())
                                    .foregroundStyle(first.color.color)
                                    .frame(maxWidth: 68, alignment: .trailing)
                            }
                        } else if let text = first.resetText, !first.stale {
                            Text(text)
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(.secondary)
                        } else if first.window == "Reset" {
                            Text("Pending sync")
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                DynamicIslandExpandedRegion(.bottom) {
                    LockScreenRings(rings: rings).padding(.top, 4)
                }
            } compactLeading: {
                CompactRings(rings: lead)
            } compactTrailing: {
                if let first = singleRing, first.resetText == nil, let reset = first.resetsAt, reset > Date(), !first.stale {
                    Text(timerInterval: Date()...reset, countsDown: true)
                        .font(.caption2.weight(.semibold).monospacedDigit())
                        .foregroundStyle(first.color.color)
                        .frame(maxWidth: 48, alignment: .trailing)
                } else {
                    CompactRings(rings: trail)
                }
            } minimal: {
                if let first = rings.first { ActivityRing(ring: first, lineWidth: 3).padding(2) }
            }
            .keylineTint(rings.first?.color.color ?? .primary)
        }
    }

    /// Re-evaluated whenever iOS draws the activity, so resets and ageing show even if the app never runs.
    static func shown(_ rings: [RoomActivityAttributes.Ring], stale: Bool) -> [RoomActivityAttributes.Ring] {
        let now = Date()
        return rings.map { $0.asOf(now, systemStale: stale) }
    }

    /// One ring: leading only. Two: one each side. Three or four: two leading, the rest trailing.
    static func split(_ rings: [RoomActivityAttributes.Ring]) -> ([RoomActivityAttributes.Ring], [RoomActivityAttributes.Ring]) {
        let r = Array(rings.prefix(RoomActivityAttributes.maxRings))
        switch r.count {
        case 0, 1: return (r, [])
        case 2: return ([r[0]], [r[1]])
        default: return (Array(r.prefix(2)), Array(r.dropFirst(2)))
        }
    }
}

private struct CompactRings: View {
    var rings: [RoomActivityAttributes.Ring]
    var body: some View {
        HStack(spacing: 4) {
            ForEach(rings) { r in
                ActivityRing(ring: r, lineWidth: rings.count > 1 ? 2.5 : 3)
                    .frame(width: rings.count > 1 ? 17 : 22, height: rings.count > 1 ? 17 : 22)
            }
        }
        .padding(.horizontal, 1.5)   // half the stroke lies outside the frame, and the island clips it
    }
}

/// A clear, glass-like disc behind the ring: a faint fill and a hairline edge, no blur. (`glassEffect` is not
/// drawn in Live Activities, and it hid the rings.)
private struct ClearGlass: ViewModifier {
    func body(content: Content) -> some View {
        content.padding(4)
            .background(Circle().fill(Color.white.opacity(0.08)))
            .overlay(Circle().stroke(Color.white.opacity(0.22), lineWidth: 0.5))
    }
}

/// No panels: each ring sits on clear glass, the percentage inside and the provider's name below.
private struct LockScreenRings: View {
    var rings: [RoomActivityAttributes.Ring]
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            ForEach(rings) { r in
                VStack(spacing: 6) {
                    ActivityRing(ring: r, lineWidth: 6, showsPercent: true)
                        .frame(width: 58, height: 58)
                        .modifier(ClearGlass())
                    Text(r.name).font(.caption.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7)
                    if let text = r.resetText {
                        Text(text)
                            .font(.caption2).foregroundStyle(.secondary)
                            .lineLimit(2).minimumScaleFactor(0.75)
                            .multilineTextAlignment(.center).frame(maxWidth: 70)
                    } else if let reset = r.resetsAt, reset > Date() {
                        Text(timerInterval: Date()...reset, countsDown: true)
                            .font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                            .multilineTextAlignment(.center).frame(maxWidth: 70)
                    } else {
                        Text(r.window).font(.caption2).foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity)
            }
        }
    }
}
