#if DEBUG
import Foundation
import LimitBarKit
import SwiftUI

struct AutopilotBacktestView: View {
    enum Example: String, CaseIterable, Identifiable {
        case steady = "Steady pace", burst = "Surprise burst", reset = "Crossed refill", unavailable = "Missing observation"
        var id: Self { self }
    }
    @State private var example = Example.burst

    private var results: [QuotaBacktest.Receipt] {
        let cutoff = Date(timeIntervalSince1970: 1_800_000_000)
        let source = SourceDevice(id: "synthetic", name: "Synthetic")
        func reading(_ minute: Double, _ used: Double, reset: Double = 60) -> ProviderReading {
            let time = cutoff.addingTimeInterval(minute * 60)
            let window = QuotaWindow(id: "session", label: "Session", shortLabel: "5h", period: .fiveHour,
                                     usedPercent: used, resetsAt: cutoff.addingTimeInterval(reset * 60))
            let quota = ProviderQuota(id: .codex, name: "Codex", kind: .cli, status: .ok,
                                       windows: [window], measuredAt: time)
            return ProviderReading(quota: quota, source: source, generatedAt: time, origin: .fixture)
        }
        let baseline = reading(0, 40)
        let later: ProviderReading? = switch example {
        case .steady: reading(30, 50)
        case .burst: reading(30, 75)
        case .reset: reading(75, 10, reset: 360)
        case .unavailable: nil
        }
        return QuotaBacktest.replay(history: [reading(-90, 10), reading(-60, 20), reading(-30, 30), baseline],
                                    baseline: baseline, cutoff: cutoff, later: later)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            Text("Forecast receipts").font(.headline)
            Text("Would the advice have held up? Only readings available at the decision inform the forecast.")
                .font(.callout).foregroundStyle(.secondary)
            Picker("Observation", selection: $example) {
                ForEach(Example.allCases) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.menu)
            ForEach(results) { receipt in
                VStack(alignment: .leading, spacing: 12) {
                    Label(receipt.window, systemImage: "chart.bar.xaxis").font(.headline)
                    if let forecast = receipt.forecast, let observed = receipt.observed, let error = receipt.error {
                        meter("Forecast", forecast, .blue)
                        meter("Observed later", observed, .teal)
                        Text(error == 0 ? "Matched at +30 minutes" :
                                error > 0 ? "Forecast was too optimistic by \(Int(error.rounded())) percentage points" :
                                "Forecast was too cautious by \(Int((-error).rounded())) percentage points")
                            .font(.subheadline.weight(.semibold))
                        if let confidence = receipt.confidence {
                            Text("\(confidence.title) confidence at the decision").font(.caption).foregroundStyle(.secondary)
                        }
                    } else {
                        Text(explanation(receipt.status)).font(.callout)
                    }
                }.padding(12).frame(maxWidth: .infinity, alignment: .leading)
                    .background(.quaternary, in: RoundedRectangle(cornerRadius: 9))
            }
            Text("Synthetic examples, not provider benchmarks. One receipt scores headroom, not job success.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func meter(_ name: String, _ value: Double, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack { Text(name); Spacer(); Text("\(Int(value.rounded()))%").monospacedDigit() }.font(.subheadline)
            ProgressView(value: value, total: 100).tint(color).accessibilityLabel("\(name) \(Int(value.rounded())) percent")
        }
    }

    private func explanation(_ status: QuotaBacktest.Status) -> String {
        switch status {
        case .resetBoundary: "Not scored: the original window reset before the later reading."
        case .seriesChanged: "Not scored: the observed series changed."
        case .insufficientEvidence: "Not scored: too little evidence at the decision."
        case .observationUnavailable: "Not scored: no comparable later reading."
        case .comparable: "No numeric comparison available."
        }
    }
}
#endif
