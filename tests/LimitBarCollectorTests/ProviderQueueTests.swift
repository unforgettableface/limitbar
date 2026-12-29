import Combine
import Foundation
import LimitBarKit
import Testing
@testable import LimitBar

struct ProviderQueueTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func everyOrderProjectsTheSameVisibleMenuBarProviders() {
        let queue = ProviderQueue(
            installed: [.claude, .gemini, .codex, .grok, .duet],
            snapshots: [
                .claude: reading(.claude, shortHours: 2, weekHours: 24, weekUsed: 10),
                .codex: reading(.codex, shortHours: 1, weekHours: 2, weekUsed: 100),
                .grok: reading(.grok, shortHours: -1, weekHours: -1, weekUsed: 10),
            ],
            duetActive: true
        )
        let orders: [ProviderSort: [Vendor]] = [
            .standard: [.claude, .gemini, .codex, .grok],
            .fiveHourSoonest: [.codex, .claude, .gemini, .grok],
            .weekSoonest: [.codex, .claude, .gemini, .grok],
            .useFirst: [.claude, .codex, .gemini, .grok],
        ]
        for sort in ProviderSort.allCases {
            let ordered = queue.orderedVendors(sort: sort, now: now)
            #expect(ordered == orders[sort])
            #expect(queue.menuBarVendors(in: ordered, includes: { _ in true }) == ordered)
            #expect(queue.menuBarVendors(in: ordered, includes: { $0 != .claude && $0 != .grok })
                    == ordered.filter { $0 != .claude && $0 != .grok })
            #expect(queue.menuBarVendors(in: ordered, includes: { _ in false }).isEmpty)
        }
        let afterReset = now.addingTimeInterval(1.5 * 3600)
        #expect(queue.orderedVendors(sort: .fiveHourSoonest, now: afterReset) == [.claude, .gemini, .codex, .grok])
        #expect(queue.quota(for: .gemini).status == .unknown)
        #expect(queue.quota(for: .gemini).windows.isEmpty)
    }

    @Test func duetKeepsOneClaudeCardAndExistingMenuBarVisibility() {
        let duet = reading(.duet, shortHours: 1, weekHours: 2, weekUsed: 10)
        let queue = ProviderQueue(installed: [.codex, .duet], snapshots: [.duet: duet], duetActive: true)
        let ordered = queue.orderedVendors(sort: .fiveHourSoonest, now: now)
        #expect(ordered == [.claude, .codex])
        #expect(queue.snapshot(for: .claude)?.vendor == .claude)
        #expect(queue.menuBarVendors(in: ordered, includes: { _ in true }) == [.codex])
    }

    @Test func multiAccountBarCandidatesPreservePoolFallbackAndSharedSortRank() {
        // Simulates a shared pool where Grok is shown in Limits (`installed`) with inBar=false,
        // while its pool sibling Grok Bot has inBar=true (`barCandidates`).
        let queue = ProviderQueue(
            installed: [.claude, .codex, .grok],
            snapshots: [
                .claude: reading(.claude, shortHours: 3, weekHours: 48, weekUsed: 20),
                .codex: reading(.codex, shortHours: 2, weekHours: 24, weekUsed: 80),
                .grok: reading(.grok, shortHours: 1, weekHours: 12, weekUsed: 30),
                .grokBot: reading(.grokBot, shortHours: 1, weekHours: 12, weekUsed: 30),
            ],
            duetActive: false,
            barCandidates: [.claude, .codex, .grokBot]
        )
        let ordered = queue.orderedVendors(sort: .fiveHourSoonest, now: now)
        #expect(ordered == [.grok, .codex, .claude])
        let bar = queue.menuBarVendors(in: ordered, sort: .fiveHourSoonest, now: now, includes: { _ in true })
        #expect(bar == [.grokBot, .codex, .claude])
        let filteredBar = queue.menuBarVendors(in: ordered, sort: .fiveHourSoonest, now: now, includes: { $0 != .codex })
        #expect(filteredBar == [.grokBot, .claude])
    }

    @Test @MainActor func selectionPublishesImmediatelyAndReloadsFromTheExistingKey() throws {
        let suite = "local.roomies.queue-test.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let state = PanelState(defaults: defaults)
        #expect(state.sort == .standard)
        var changes: [ProviderSort] = []
        let subscription = state.$sort.dropFirst().sink { changes.append($0) }
        for (index, sort) in ProviderSort.allCases.enumerated() {
            state.sort = sort
            #expect(changes.count == index + 1)
            #expect(changes.last == sort)
            #expect(defaults.string(forKey: "limitsSort") == sort.rawValue)
            let reopened = try #require(UserDefaults(suiteName: suite))
            #expect(PanelState(defaults: reopened).sort == sort)
        }
        subscription.cancel()
        defaults.set("obsoleteSort", forKey: "limitsSort")
        #expect(PanelState(defaults: defaults).sort == .standard)
    }

    private func reading(_ vendor: Vendor, shortHours: Double, weekHours: Double, weekUsed: Double) -> Snapshot {
        let short = Window(label: "5-hour", short: "5h", used: 10, resetsAt: now.addingTimeInterval(shortHours * 3600))
        let week = Window(label: "Week", short: "w", used: weekUsed, resetsAt: now.addingTimeInterval(weekHours * 3600))
        return Snapshot(vendor: vendor, bar: short, windows: [short, week], measuredAt: now)
    }
}
