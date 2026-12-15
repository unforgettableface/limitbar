#if DEBUG
import Foundation
import LimitBarKit
import SwiftUI

struct BankedResetRehearsalView: View {
    enum Fixture: String, CaseIterable, Identifiable {
        case full = "Both limits full", partial = "Session full only", stale = "Old reading", headroom = "Room to run", expired = "First voucher expired"
        var id: Self { self }
    }

    @State private var fixture = Fixture.full
    @State private var job = QuotaTask.coding
    @State private var usefulWork = true
    @State private var refillBeforeExpiry = false
    private let time = Date(timeIntervalSince1970: 1_800_000_000)

    private var report: BankedResetRehearsal.Report {
        let numbers: (Double, Double, TimeInterval) = switch fixture {
        case .full, .expired: (100, 100, 0)
        case .partial: (100, 74, 0)
        case .stale: (100, 100, -600)
        case .headroom: (50, 50, 0)
        }
        return BankedResetRehearsal.compare(
            now: time,
            reading: .init(sessionUsed: numbers.0, weeklyUsed: numbers.1, at: time.addingTimeInterval(numbers.2)),
            first: .init("Voucher 1", expiresAt: time.addingTimeInterval(fixture == .expired ? -900 : 45 * 60)),
            second: .init("Voucher 2", expiresAt: time.addingTimeInterval(3 * 3600)),
            recurring: time.addingTimeInterval((refillBeforeExpiry ? 15 : 90) * 60),
            job: usefulWork ? job : nil
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Banked reset rehearsal").font(.headline)
            Text("Try both options without touching your account. This uses a both-full policy and synthetic values.")
                .font(.callout).foregroundStyle(.secondary)
            Picker("Reading", selection: $fixture) {
                ForEach(Fixture.allCases) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.menu)
            Toggle("A useful job is queued", isOn: $usefulWork)
            Picker("Job type", selection: $job) {
                ForEach(QuotaTask.allCases, id: \.self) { Text($0.title).tag($0) }
            }.pickerStyle(.menu).disabled(!usefulWork)
            Toggle("Routine refill before first expiry", isOn: $refillBeforeExpiry)
            Text(report.disposition).font(.subheadline.bold()).padding(.top, 6)
            option("Use now", report.nowCase, "clock")
            option("Wait", report.waitCase, "hourglass")
            Text(report.evidence).font(.caption).foregroundStyle(.secondary)
        }
    }

    private func option(_ title: String, _ detail: String, _ icon: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Label(title, systemImage: icon).font(.subheadline.weight(.semibold))
            Text(detail).font(.caption)
        }.padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.quaternary, in: RoundedRectangle(cornerRadius: 9))
    }
}
#endif
