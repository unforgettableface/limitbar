import SwiftUI
import LimitBarKit

/// Shared content. Each app supplies its existing brand marks, panel material and state ownership.
public struct AutopilotCard<Mark: View>: View {
    let plan: QuotaPlan
    @Binding var task: QuotaTask
    @Binding var expanded: Bool
    let mark: (ProviderID) -> Mark
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var textSize

    public init(plan: QuotaPlan, task: Binding<QuotaTask>, expanded: Binding<Bool>,
                @ViewBuilder mark: @escaping (ProviderID) -> Mark) {
        self.plan = plan
        _task = task
        _expanded = expanded
        self.mark = mark
    }

    private var accent: Color { scheme == .dark ? Color(red: 0.44, green: 0.89, blue: 0.82) :
        Color(red: 0, green: 0.37, blue: 0.34) }
    private var muted: Color { Color.primary.opacity(scheme == .dark ? 0.76 : 0.70) }
    private var inset: CGFloat {
        #if os(macOS)
        11
        #else
        14
        #endif
    }
    private var smallFont: Font {
        #if os(macOS)
        .system(size: 11)
        #else
        .caption
        #endif
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: inset - 2) {
            header
            picker
            recommendation
            if expanded { reasoning }
            if !plan.timeline.isEmpty {
                Divider().opacity(0.7)
                forecast
            }
            if expanded && !plan.alternatives.isEmpty {
                Divider().opacity(0.7)
                alternatives
            }
        }
        .font(smallFont)
        .fixedSize(horizontal: false, vertical: true)
        .padding(inset)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(LinearGradient(colors: [accent.opacity(0.10), .clear],
                                   startPoint: .topLeading, endPoint: .bottomTrailing))
        .clipShape(RoundedRectangle(cornerRadius: inset, style: .continuous))
    }

    private var header: some View {
        HStack(spacing: 6) {
            Image(systemName: "location.north.fill").rotationEffect(.degrees(40))
                .foregroundStyle(accent).accessibilityHidden(true)
            Text("Use next").font(.headline)
            if !plan.origin.isReal {
                Text(plan.origin == .sample ? "Sample" : "Demo")
                    .font(smallFont.weight(.semibold)).foregroundStyle(muted)
                    .accessibilityIdentifier("autopilot-demo")
            }
            Spacer(minLength: 2)
            Button {
                expanded.toggle()
            } label: {
                HStack(spacing: 4) {
                    Text(expanded ? "Less" : "Why?")
                    Image(systemName: expanded ? "chevron.up" : "chevron.down").imageScale(.small)
                }
                .font(smallFont.weight(.semibold)).foregroundStyle(accent)
                .padding(.vertical, 4).padding(.leading, 8)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("autopilot-explain")
            .accessibilityLabel(expanded ? "Hide forecast details" : "Explain the recommendation")
        }
    }

    private var picker: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 2) {
                ForEach(QuotaTask.allCases, id: \.self) { choice in
                    taskButton(choice)
                }
            }
            Grid(horizontalSpacing: 2, verticalSpacing: 2) {
                GridRow { taskButton(.tiny); taskButton(.coding) }
                GridRow { taskButton(.research); taskButton(.overnight) }
            }
        }
        .padding(3)
        .background(.primary.opacity(0.075), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func taskButton(_ choice: QuotaTask) -> some View {
        Button {
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.16)) { task = choice }
        } label: {
            Text(choice.title)
                .font(smallFont.weight(choice == task ? .bold : .medium))
                .fixedSize(horizontal: true, vertical: false)
                .padding(.horizontal, 3)
                .frame(minHeight: inset * 2 + 2)
                .frame(maxWidth: .infinity)
                .foregroundStyle(choice == task ? accent : Color.primary)
                .background(choice == task ? accent.opacity(0.16) : .clear,
                            in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("autopilot-\(choice.rawValue)")
        .accessibilityAddTraits(choice == task ? .isSelected : [])
    }

    @ViewBuilder private var recommendation: some View {
        if let pick = plan.recommendation, let limit = pick.limiting, let measured = pick.measuredAt {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 7) {
                    mark(pick.provider).accessibilityHidden(true)
                    Text(pick.name).font(.title3.bold())
                        .accessibilityIdentifier("autopilot-pick")
                    if let model = pick.model {
                        Text(model).font(smallFont.weight(.semibold)).foregroundStyle(muted)
                            .lineLimit(2)
                    }
                }
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 4) {
                        headroom(limit)
                        Text("·")
                        Text(QuotaFormat.age(measured, now: plan.now))
                        Spacer(minLength: 4)
                        confidence(pick)
                    }.fixedSize(horizontal: false, vertical: true)
                    VStack(alignment: .leading, spacing: 4) {
                        headroom(limit)
                        Text(QuotaFormat.age(measured, now: plan.now))
                        confidence(pick)
                    }
                }
                .foregroundStyle(muted)
                if let risk = plan.wasteRisk {
                    Text("\(risk.subject) could reset with \(QuotaFormat.percent(risk.unused)) unused.")
                        .foregroundStyle(.primary)
                        .accessibilityIdentifier("autopilot-risk")
                } else if pick.windows.allSatisfy({ $0.unusedAtReset == nil }) {
                    Text("Too early to estimate unused quota at reset.").foregroundStyle(muted)
                }
            }
        } else {
            VStack(alignment: .leading, spacing: 4) {
                Label("No reliable pick", systemImage: "pause.circle")
                    .font(.headline).accessibilityIdentifier("autopilot-wait")
                Text(plan.alternatives.isEmpty ? "Waiting for a provider with quota readings." :
                        "Check limits or refresh before starting \(task.rawValue) work.")
                    .foregroundStyle(muted)
            }
        }
    }

    private func headroom(_ w: WindowForecast) -> some View {
        Text("\(QuotaFormat.percent(w.remaining)) left · \(w.label)")
            .fontWeight(.semibold).fixedSize(horizontal: true, vertical: false)
    }

    private func confidence(_ pick: QuotaRoute) -> some View {
        HStack(alignment: .center, spacing: 4) {
            HStack(alignment: .bottom, spacing: 1.5) {
                ForEach(0..<3, id: \.self) { i in
                    Capsule().fill(i <= pick.confidence.rawValue ? accent : muted.opacity(0.25))
                        .frame(width: 3, height: CGFloat(i + 1) * 3 + 2)
                }
            }
            Text("\(pick.confidence.title) confidence")
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    private var forecast: some View {
        let events = expanded ? plan.timeline : plan.highlights
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Forecast").fontWeight(.bold)
                Spacer()
                Text("If pace holds").foregroundStyle(muted)
            }
            Grid(alignment: .leading, horizontalSpacing: 6, verticalSpacing: 6) {
                ForEach(events) { event in
                    GridRow {
                        Text(event.when(now: plan.now))
                            .monospacedDigit().foregroundStyle(muted)
                            .gridColumnAlignment(.trailing)
                        Image(systemName: icon(event)).foregroundStyle(color(event)).accessibilityHidden(true)
                        Text(event.subject).frame(maxWidth: .infinity, alignment: .leading)
                        Text(event.outcome).foregroundStyle(color(event)).fontWeight(.semibold)
                            .multilineTextAlignment(.trailing).gridColumnAlignment(.trailing)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            if expanded && events.contains(where: { $0.kind == .bankedExpiry }) {
                Text("Banked resets expire separately. Check the provider before using one. They add no headroom here.")
                    .foregroundStyle(muted)
            }
        }
    }

    private func icon(_ event: QuotaEvent) -> String {
        switch event.kind {
        case .exhaustion: "arrow.down.to.line"
        case .reset: "arrow.clockwise"
        case .bankedExpiry: "ticket"
        }
    }

    private func color(_ event: QuotaEvent) -> Color {
        switch event.kind {
        case .exhaustion: scheme == .dark ? Color(red: 1, green: 0.61, blue: 0.59) : Color(red: 0.68, green: 0.13, blue: 0.16)
        case .reset: event.urgency > 0 ? accent : muted
        case .bankedExpiry: scheme == .dark ? Color(red: 1, green: 0.79, blue: 0.42) : Color(red: 0.56, green: 0.32, blue: 0)
        }
    }

    private var reasoning: some View {
        VStack(alignment: .leading, spacing: 6) {
            Divider().opacity(0.7)
            Text("\(task.title) · \(task.reserve)% minimum · \(QuotaFormat.duration(task.duration)) horizon")
                .fontWeight(.bold).accessibilityIdentifier("autopilot-reason")
            if let pick = plan.recommendation, let score = pick.score {
                Text(score.summary).foregroundStyle(muted)
                ForEach(pick.windows) { window in
                    Text(window.detail(now: plan.now)).monospacedDigit()
                }
                Text(pick.modelExplanation).foregroundStyle(muted)
            }
            Text("Checks each current limit up to its reset. Pace is in percentage points per hour.")
                .foregroundStyle(muted)
        }
    }

    private var alternatives: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(plan.recommendation == nil ? "What’s blocking a pick" : "Why not the others?")
                .fontWeight(.bold).accessibilityIdentifier("autopilot-alternatives")
            ForEach(plan.alternatives) { other in
                VStack(alignment: .leading, spacing: 2) {
                    Text(other.title).fontWeight(.semibold)
                    Text(other.whyNot(plan.recommendation)).foregroundStyle(muted)
                    if let w = other.limiting, let measured = other.measuredAt {
                        Text("\(QuotaFormat.percent(w.remaining)) left · \(w.label) · \(QuotaFormat.age(measured, now: plan.now)) · \(other.confidence.title.lowercased()) confidence")
                            .foregroundStyle(muted)
                    }
                }
                .accessibilityElement(children: .combine)
            }
        }
    }
}

#if DEBUG
#Preview("Expiring capacity") {
    AutopilotCard(plan: AutopilotFixture.surplus.make().plan(.coding), task: .constant(.coding),
                  expanded: .constant(false)) { _ in Image(systemName: "sparkles") }
        .frame(width: 316)
}

#Preview("Waiting for readings") {
    AutopilotCard(plan: AutopilotFixture.offline.make().plan(.overnight), task: .constant(.overnight),
                  expanded: .constant(true)) { _ in Image(systemName: "sparkles") }
        .frame(width: 316)
}
#endif
