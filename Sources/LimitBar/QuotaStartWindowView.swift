#if DEBUG
import Foundation
import LimitBarKit
import SwiftUI

struct QuotaStartWindowView: View {
    enum Fixture: String, CaseIterable, Identifiable {
        case normal = "On-time refill", delayed = "Delayed refill", stale = "Stale telemetry"
        var id: Self { self }
    }
    @State private var fixture: Fixture
    @State private var job = QuotaTask.coding
    @State private var holdEarlierJob = true
    private let at = Date(timeIntervalSince1970: 1_800_000_000)

    init(fixture: Fixture = .normal) {
        _fixture = State(initialValue: fixture)
    }

    private var result: QuotaStartWindow.Result {
        let source = SourceDevice(id: "timeline-fixture", name: "Fixture")
        func time(_ minutes: Double) -> Date { at.addingTimeInterval(minutes * 60) }
        func observed(_ minute: Double, _ used: Double, reset: Double) -> ProviderReading {
            let windows = [
                QuotaWindow(id: "session", label: "Session", shortLabel: "5h", period: .fiveHour,
                            usedPercent: used, resetsAt: time(reset)),
                QuotaWindow(id: "weekly", label: "Weekly", shortLabel: "w", period: .week,
                            usedPercent: 44, resetsAt: time(900))
            ]
            let quota = ProviderQuota(id: .codex, name: "Fixture", kind: .cli, status: .ok,
                                       windows: windows, measuredAt: time(minute))
            return ProviderReading(quota: quota, source: source, generatedAt: time(minute), origin: .fixture)
        }
        let observedRollover = fixture == .normal ? 40.0 : 88.0
        let baseline = observed(0, 96, reset: observedRollover)
        let later: ProviderReading? = switch fixture {
        case .normal: observed(44, 2, reset: 340)
        case .delayed: observed(44, 99, reset: observedRollover)
        case .stale: observed(3, 97, reset: observedRollover)
        }
        let atDeadline: ProviderReading? = switch fixture {
        case .normal: observed(74, 5, reset: 340)
        case .delayed: observed(74, 100, reset: observedRollover)
        case .stale: nil
        }
        return QuotaStartWindow.evaluate([
            .init(at: time(0), reading: baseline), .init(at: time(45), reading: later),
            .init(at: time(75), reading: atDeadline),
            .init(at: time(90), reading: observed(89, 3, reset: observedRollover + 300))
        ], baseline: baseline, decisionAt: at,
        history: [observed(-60, 78, reset: observedRollover), observed(-30, 87, reset: observedRollover), baseline],
        deadline: time(75), heldJobs: holdEarlierJob ? [.research] : [], candidate: job)
    }

    var body: some View {
        let forecast = result
        VStack(alignment: .leading, spacing: 10) {
            Text("Job start window").font(.headline)
            Text("Synthetic timeline · launch by +75 min").font(.caption).foregroundStyle(.secondary)
            Picker("Timeline", selection: $fixture) {
                ForEach(Fixture.allCases) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.menu)
            Picker("Queued job", selection: $job) {
                Text("Coding").tag(QuotaTask.coding); Text("Overnight").tag(QuotaTask.overnight)
            }.pickerStyle(.segmented)
            Toggle("Keep the earlier research hold", isOn: $holdEarlierJob)
            if let earliest = forecast.earliest, let slack = forecast.slack {
                Text("First conditional start: \(label(earliest.at)) · \(Int(slack / 60)) min before deadline")
                    .font(.subheadline.bold()).foregroundStyle(.green)
            } else {
                Text("No evidenced start before the deadline").font(.subheadline.bold()).foregroundStyle(.orange)
            }
            ForEach(forecast.rows) { row in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(label(row.at)).monospacedDigit()
                        Spacer()
                        Text(title(row.state))
                    }.font(.caption.weight(.semibold))
                    Text(row.reason).font(.caption)
                    if let receipt = row.calibration {
                        if let error = receipt.error {
                            Text("Same-window forecast error: \(Int(error.rounded())) pp (forecast minus observed).")
                                .font(.caption2).foregroundStyle(.secondary)
                        } else if receipt.status == .resetBoundary {
                            Text("Old forecast not scored after refill. This row uses a new fixture reading.")
                                .font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                }.padding(7).frame(maxWidth: .infinity, alignment: .leading)
                    .background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
            }
            Text("Each row is a separate scenario, not a booking. Recheck real limits before starting.")
                .font(.caption2).foregroundStyle(.secondary)
        }
    }

    private func label(_ time: Date) -> String {
        time == at ? "Now" : "+\(Int(time.timeIntervalSince(at) / 60)) min"
    }
    private func title(_ state: QuotaStartWindow.State) -> String {
        switch state {
        case .conditional: "Would fit"
        case .blocked: "Hold"
        case .unobserved: "Unknown"
        case .missedDeadline: "Too late"
        }
    }
}
#endif
