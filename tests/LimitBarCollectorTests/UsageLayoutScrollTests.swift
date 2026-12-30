import AppKit
import Combine
import Foundation
import SwiftUI
import Testing
@testable import LimitBar
import LimitBarKit

/// Subclasses `NSHostingView` to count every actual `fittingSize` measurement pass triggered on the panel host.
private final class CountingPanelHostingView: NSHostingView<PanelView> {
    var fittingSizeCalls = 0

    override var fittingSize: NSSize {
        fittingSizeCalls += 1
        return super.fittingSize
    }
}

@Suite("UsagePage Persistent ScrollView & Structural Layout Key Benchmark", .serialized)
struct UsageLayoutScrollTests {

    private static func findScrollView(in view: NSView) -> NSScrollView? {
        if let sv = view as? NSScrollView { return sv }
        for sub in view.subviews {
            if let found = findScrollView(in: sub) { return found }
        }
        return nil
    }

    private static func makeUsageSummary(
        days: [UsageDay],
        tokenScale: Int,
        includeExtraModel: Bool = false,
        swapClaudeModelOrder: Bool = false,
        codexReported: Bool = true
    ) -> UsageSummary {
        let todayKey = days.last!.key
        let prevKey = days[days.count - 2].key

        let primaryTokens = swapClaudeModelOrder ? (200_000 + tokenScale * 1_000) : (900_000 + tokenScale * 5_000)
        let secondaryTokens = swapClaudeModelOrder ? (1_400_000 + tokenScale * 5_000) : (350_000 + tokenScale * 2_000)

        var claudeToday: [String: ModelTotal] = [
            "claude-sonnet-4-6": ModelTotal(
                tokens: primaryTokens,
                calls: 24 + tokenScale,
                inputTokens: primaryTokens / 2,
                cacheWriteTokens: primaryTokens / 10,
                cacheReadTokens: primaryTokens / 5,
                outputTokens: primaryTokens / 5
            ),
            "claude-opus-4-6": ModelTotal(
                tokens: secondaryTokens,
                calls: 12 + tokenScale,
                inputTokens: secondaryTokens / 2,
                cacheWriteTokens: secondaryTokens / 10,
                cacheReadTokens: secondaryTokens / 5,
                outputTokens: secondaryTokens / 5
            ),
        ]
        if includeExtraModel {
            claudeToday["claude-haiku-4-5"] = ModelTotal(
                tokens: 80_000 + tokenScale * 500,
                calls: 8,
                inputTokens: 50_000,
                cacheWriteTokens: 0,
                cacheReadTokens: 10_000,
                outputTokens: 20_000
            )
        }

        let codexBuckets: DayBuckets = codexReported ? [
            todayKey: [
                "gpt-5-codex": ModelTotal(
                    tokens: 620_000 + tokenScale * 4_000,
                    calls: 19 + tokenScale,
                    inputTokens: 400_000 + tokenScale * 2_000,
                    cacheWriteTokens: 0,
                    cacheReadTokens: 120_000 + tokenScale * 1_000,
                    outputTokens: 100_000 + tokenScale * 1_000
                ),
            ],
            prevKey: [
                "o3-mini": ModelTotal(
                    tokens: 180_000,
                    calls: 9,
                    inputTokens: 120_000,
                    cacheWriteTokens: 0,
                    cacheReadTokens: 20_000,
                    outputTokens: 40_000
                ),
            ],
        ] : [:]

        let geminiBuckets: DayBuckets = [
            todayKey: [
                "gemini-4-pro": ModelTotal(
                    tokens: 510_000 + tokenScale * 3_000,
                    calls: 15 + tokenScale,
                    inputTokens: 300_000 + tokenScale * 2_000,
                    cacheWriteTokens: 0,
                    cacheReadTokens: 110_000,
                    outputTokens: 100_000 + tokenScale * 1_000
                ),
            ],
        ]

        let grokBuckets: DayBuckets = [
            todayKey: [
                "grok-4": ModelTotal(
                    tokens: 290_000 + tokenScale * 1_500,
                    calls: 10 + tokenScale,
                    inputTokens: 200_000 + tokenScale * 1_000,
                    cacheWriteTokens: 0,
                    cacheReadTokens: 30_000,
                    outputTokens: 60_000 + tokenScale * 500
                ),
            ],
        ]

        return UsageSummary(
            days: days,
            vendors: [
                .claude: VendorUsage(vendor: .claude, reported: true, buckets: [todayKey: claudeToday]),
                .codex: VendorUsage(vendor: .codex, reported: codexReported, buckets: codexBuckets),
                .gemini: VendorUsage(vendor: .gemini, reported: true, buckets: geminiBuckets),
                .grok: VendorUsage(vendor: .grok, reported: true, buckets: grokBuckets),
            ],
            readAt: Date()
        )
    }

    private static func baseAccountSnapshots(
        now: Date,
        devinState: VendorState = .ok,
        devinMeasuredOffset: TimeInterval = -60,
        duetNote: String? = nil,
        duetPromoDetail: String? = "Ends Jan 8",
        allDisabled: Bool = false
    ) -> [ProviderAccountID: Snapshot] {
        var out: [ProviderAccountID: Snapshot] = [:]
        for v in Vendor.allCases {
            out[v.legacyAccount] = .status(v, .disabled)
        }
        if allDisabled { return out }

        let fiveH = Window(label: "5-hour", short: "5h", used: 28, resetsAt: now.addingTimeInterval(3600))
        let weekW = Window(label: "Week", short: "w", used: 44, resetsAt: now.addingTimeInterval(3 * 86_400))

        for cli in [Vendor.claude, .codex, .gemini, .grok] {
            out[cli.legacyAccount] = Snapshot(
                vendor: cli,
                state: .ok,
                plan: "Pro",
                bar: fiveH,
                windows: [fiveH, weekW],
                measuredAt: now.addingTimeInterval(-30)
            )
        }

        if devinState == .ok {
            out[Vendor.devin.legacyAccount] = Snapshot(
                vendor: .devin,
                state: .ok,
                plan: "Pro",
                bar: weekW,
                windows: [weekW],
                measuredAt: now.addingTimeInterval(devinMeasuredOffset)
            )
        } else {
            out[Vendor.devin.legacyAccount] = Snapshot(
                vendor: .devin,
                state: devinState,
                plan: "Pro",
                bar: nil,
                windows: [],
                measuredAt: now.addingTimeInterval(devinMeasuredOffset),
                error: "Session expired"
            )
        }

        if let duetNote {
            out[Vendor.duet.legacyAccount] = Snapshot(
                vendor: .duet,
                state: .expired,
                plan: "Pro",
                windows: [],
                notes: [duetNote],
                measuredAt: now.addingTimeInterval(-3600)
            )
        } else if let duetPromoDetail {
            let duetWin = Window(label: "Duet", short: "w", used: 35, resetsAt: now.addingTimeInterval(2 * 86_400))
            out[Vendor.duet.legacyAccount] = Snapshot(
                vendor: .duet,
                state: .ok,
                plan: "Pro",
                bar: duetWin,
                windows: [duetWin],
                measuredAt: now.addingTimeInterval(-30),
                extras: [Extra(label: "Promotional credit", value: "$32.50 of $50 left", used: 35, footnote: duetPromoDetail)]
            )
        }

        return out
    }

    @Test("Benchmarks baseline vs candidate fittingSize calls across 20 token-refresh cycles and verifies scroll + structural remeasurement")
    @MainActor
    func usagePagePersistentScrollAndStructuralRemeasurementBenchmark() throws {
        setenv("ROOMIES_HOST_BUDGET_PATH", "none", 1)
        defer {
            unsetenv("ROOMIES_HOST_BUDGET_PATH")
            ProviderSettings.testDefaultsOverride = nil
            Store.duetPromoOverrideForTesting = nil
        }

        let suiteName = "local.roomies.usage-layout-bench.\(UUID().uuidString)"
        let testDefaults = try #require(UserDefaults(suiteName: suiteName))
        defer { testDefaults.removePersistentDomain(forName: suiteName) }

        ProviderSettings.testDefaultsOverride = testDefaults
        Store.duetPromoOverrideForTesting = .some(nil)

        for v in [Vendor.claude, .codex, .gemini, .grok, .devin] {
            ProviderSettings.setEnabled(v, true)
        }
        for v in Vendor.allCases where ![Vendor.claude, .codex, .gemini, .grok, .devin, .duet].contains(v) {
            ProviderSettings.setEnabled(v, false)
        }

        let now = Date()
        let days = UsageDays.window(now)
        let room: CGFloat = 260

        struct Harness {
            let store: Store
            let usage: UsageStore
            let ui: PanelState
            let host: CountingPanelHostingView
            let window: NSWindow
            let sub: AnyCancellable
        }

        func makeHarness(useCandidate: Bool, hDefaults: UserDefaults) -> Harness {
            let store = Store(live: false)
            store.setAccountsForTesting(CollectorAccounts())
            store.setAccountSnapshotsForTesting(Self.baseAccountSnapshots(now: now))

            let usage = UsageStore()
            // Start in empty "Reading logs…" state to test empty-to-populated transition first.
            usage.setSummaryForTesting(nil, reading: true)

            let ui = PanelState(defaults: hDefaults)
            ui.page = .usage
            ui.range = .week
            ui.scrolls = false

            let host = CountingPanelHostingView(rootView: PanelView(store: store, usage: usage, ui: ui, onQuit: {}))
            let win = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: PanelSurface.width, height: room),
                styleMask: [.borderless],
                backing: .buffered,
                defer: false
            )
            win.contentView = host
            _ = PanelLayoutPolicy.syncScrollMode(host: host, ui: ui, room: room)

            let stream = useCandidate
                ? AppDelegate.panelLayoutTriggers(ui: ui, store: store, usage: usage)
                : AppDelegate.baselineUnfilteredPanelLayoutTriggers(ui: ui, store: store, usage: usage)
            let sub = stream
                .receive(on: RunLoop.main)
                .sink { _ in
                    _ = PanelLayoutPolicy.syncScrollMode(host: host, ui: ui, room: room)
                }
            return Harness(store: store, usage: usage, ui: ui, host: host, window: win, sub: sub)
        }

        func pump(_ seconds: TimeInterval = 0.05) {
            RunLoop.main.run(until: Date().addingTimeInterval(seconds))
        }

        let baseDefaults = try #require(UserDefaults(suiteName: "\(suiteName).baseline"))
        let candDefaults = try #require(UserDefaults(suiteName: "\(suiteName).candidate"))
        let baseline = makeHarness(useCandidate: false, hDefaults: baseDefaults)
        let candidate = makeHarness(useCandidate: true, hDefaults: candDefaults)
        defer {
            baseline.sub.cancel()
            candidate.sub.cancel()
            UserDefaults.standard.removePersistentDomain(forName: "\(suiteName).baseline")
            UserDefaults.standard.removePersistentDomain(forName: "\(suiteName).candidate")
        }
        pump(0.06)

        // --- 1. Empty-to-populated transition (`nil, reading=true` -> populated UsageSummary, `reading=false`) ---
        let candCallsBeforePopulate = candidate.host.fittingSizeCalls
        let baseCallsBeforePopulate = baseline.host.fittingSizeCalls
        let initialSummary = Self.makeUsageSummary(days: days, tokenScale: 1)
        baseline.usage.setSummaryForTesting(initialSummary, reading: false)
        candidate.usage.setSummaryForTesting(initialSummary, reading: false)
        pump(0.08)

        #expect(candidate.host.fittingSizeCalls > candCallsBeforePopulate)
        #expect(baseline.host.fittingSizeCalls > baseCallsBeforePopulate)
        #expect(candidate.ui.scrolls == true)
        #expect(baseline.ui.scrolls == true)

        // Settle initial scroll mode geometry pass on both harnesses.
        _ = PanelLayoutPolicy.syncScrollMode(host: baseline.host, ui: baseline.ui, room: room)
        _ = PanelLayoutPolicy.syncScrollMode(host: candidate.host, ui: candidate.ui, room: room)
        pump(0.06)

        let svCandidate = try #require(Self.findScrollView(in: candidate.host))
        let svCandidateID = ObjectIdentifier(svCandidate)
        svCandidate.contentView.scroll(to: NSPoint(x: 0, y: 140))
        svCandidate.reflectScrolledClipView(svCandidate.contentView)
        #expect(svCandidate.contentView.bounds.origin.y == 140)

        // --- 2. 20 ordinary 30s token-total refresh cycles (reading: false -> true, totals increment, reading: true -> false) ---
        baseline.host.fittingSizeCalls = 0
        candidate.host.fittingSizeCalls = 0

        for cycle in 2...21 {
            baseline.usage.setReadingForTesting(true)
            candidate.usage.setReadingForTesting(true)
            pump(0.015)

            let updated = Self.makeUsageSummary(days: days, tokenScale: cycle)
            baseline.usage.setSummaryForTesting(updated, reading: true)
            candidate.usage.setSummaryForTesting(updated, reading: true)
            pump(0.015)

            baseline.usage.setReadingForTesting(false)
            candidate.usage.setReadingForTesting(false)
            pump(0.015)
        }
        candidate.host.layoutSubtreeIfNeeded()
        baseline.host.layoutSubtreeIfNeeded()
        pump(0.04)

        let baselineRefreshFittingCalls = baseline.host.fittingSizeCalls
        let candidateRefreshFittingCalls = candidate.host.fittingSizeCalls

        // Baseline runs 3 `fittingSize` passes per cycle (60 across 20 cycles); Candidate runs 0!
        #expect(baselineRefreshFittingCalls == 60)
        #expect(candidateRefreshFittingCalls == 0)
        #expect(ObjectIdentifier(try #require(Self.findScrollView(in: candidate.host))) == svCandidateID)
        #expect(svCandidate.contentView.bounds.origin.y == 140)

        // Also verify ordinary Duet credit % / web quota % updates (unchanged wrapped footnote) emit 0 `fittingSize` passes.
        var ordinaryDuetTick = Self.baseAccountSnapshots(now: now, duetPromoDetail: "Ends Jan 8")
        ordinaryDuetTick[Vendor.duet.legacyAccount]?.windows = [
            Window(label: "Duet", short: "w", used: 42, resetsAt: now.addingTimeInterval(2 * 86_400))
        ]
        ordinaryDuetTick[Vendor.devin.legacyAccount]?.windows = [
            Window(label: "Week", short: "w", used: 51, resetsAt: now.addingTimeInterval(3 * 86_400))
        ]
        candidate.store.setAccountSnapshotsForTesting(ordinaryDuetTick)
        pump(0.05)
        #expect(candidate.host.fittingSizeCalls == 0)
        #expect(svCandidate.contentView.bounds.origin.y == 140)

        // --- 3. Genuine structural / size-affecting transitions MUST still remeasure on Candidate ---

        // 3a. Model row addition (`claude-haiku-4-5` appears):
        let beforeRowAdd = candidate.host.fittingSizeCalls
        let heightBeforeRowAdd = candidate.ui.middleHeight
        candidate.usage.setSummaryForTesting(
            Self.makeUsageSummary(days: days, tokenScale: 22, includeExtraModel: true),
            reading: false
        )
        pump(0.06)
        candidate.host.layoutSubtreeIfNeeded()
        pump(0.04)
        #expect(candidate.host.fittingSizeCalls > beforeRowAdd)
        #expect(candidate.ui.middleHeight > heightBeforeRowAdd)
        #expect(ObjectIdentifier(try #require(Self.findScrollView(in: candidate.host))) == svCandidateID)
        #expect(svCandidate.contentView.bounds.origin.y == 140)

        // 3b. Model row token-rank reorder (`claude-opus-4-6` overtakes `claude-sonnet-4-6`):
        let beforeReorder = candidate.host.fittingSizeCalls
        candidate.usage.setSummaryForTesting(
            Self.makeUsageSummary(days: days, tokenScale: 23, includeExtraModel: true, swapClaudeModelOrder: true),
            reading: false
        )
        pump(0.06)
        #expect(candidate.host.fittingSizeCalls > beforeReorder)
        #expect(ObjectIdentifier(try #require(Self.findScrollView(in: candidate.host))) == svCandidateID)
        #expect(svCandidate.contentView.bounds.origin.y == 140)

        // 3c. Range switch (`7 days` -> `Today` hides DayBars and filters models; `Today` -> `7 days` restores):
        let beforeRangeSwitch = candidate.host.fittingSizeCalls
        candidate.ui.range = .today
        pump(0.06)
        #expect(candidate.host.fittingSizeCalls > beforeRangeSwitch)
        let beforeRangeRestore = candidate.host.fittingSizeCalls
        candidate.ui.range = .week
        pump(0.06)
        #expect(candidate.host.fittingSizeCalls > beforeRangeRestore)
        #expect(ObjectIdentifier(try #require(Self.findScrollView(in: candidate.host))) == svCandidateID)

        // 3d. Wrapped content changes (`reported: true -> false` wrapped CLI message + wrapped multi-line Duet detail):
        let beforeUnreportedWrap = candidate.host.fittingSizeCalls
        candidate.usage.setSummaryForTesting(
            Self.makeUsageSummary(days: days, tokenScale: 24, includeExtraModel: true, codexReported: false),
            reading: false
        )
        pump(0.06)
        #expect(candidate.host.fittingSizeCalls > beforeUnreportedWrap)

        let beforeDuetWrap = candidate.host.fittingSizeCalls
        candidate.store.setAccountSnapshotsForTesting(Self.baseAccountSnapshots(
            now: now,
            duetPromoDetail: "Weekly promotional credit resets Monday at 12:00 AM PT and expires January 8 across eligible Claude Code and web sessions"
        ))
        pump(0.06)
        #expect(candidate.host.fittingSizeCalls > beforeDuetWrap)

        // 3e. Stale / expired -> recovered transition (`devin` & `duet` expire/go stale, then recover to live `.ok`):
        let beforeStale = candidate.host.fittingSizeCalls
        candidate.store.setAccountSnapshotsForTesting(Self.baseAccountSnapshots(
            now: now,
            devinState: .expired,
            devinMeasuredOffset: -4 * 3600,
            duetNote: "Weekly promotional credit unavailable — claude.ai session expired",
            duetPromoDetail: nil
        ))
        pump(0.06)
        #expect(candidate.host.fittingSizeCalls > beforeStale)

        let beforeRecovery = candidate.host.fittingSizeCalls
        candidate.store.setAccountSnapshotsForTesting(Self.baseAccountSnapshots(
            now: now,
            devinState: .ok,
            devinMeasuredOffset: -15,
            duetNote: nil,
            duetPromoDetail: "Ends Jan 8"
        ))
        pump(0.06)
        #expect(candidate.host.fittingSizeCalls > beforeRecovery)
        #expect(ObjectIdentifier(try #require(Self.findScrollView(in: candidate.host))) == svCandidateID)

        // 3f. Visibility change down to empty-providers card (shrinks below `room`, cleanly exiting scroll mode):
        let beforeEmptyProviders = candidate.host.fittingSizeCalls
        candidate.store.setAccountSnapshotsForTesting(Self.baseAccountSnapshots(now: now, allDisabled: true))
        pump(0.08)
        _ = PanelLayoutPolicy.syncScrollMode(host: candidate.host, ui: candidate.ui, room: room)
        pump(0.04)
        #expect(candidate.host.fittingSizeCalls > beforeEmptyProviders)
        #expect(candidate.ui.scrolls == false)

        // 4. Off-tab background `usage` refresh while viewing `Limits` emits 0 `fittingSize` calls on Candidate (vs 3 on Baseline):
        baseline.ui.page = .limits
        candidate.ui.page = .limits
        pump(0.06)
        _ = PanelLayoutPolicy.syncScrollMode(host: baseline.host, ui: baseline.ui, room: room)
        _ = PanelLayoutPolicy.syncScrollMode(host: candidate.host, ui: candidate.ui, room: room)
        pump(0.06)
        baseline.host.fittingSizeCalls = 0
        candidate.host.fittingSizeCalls = 0

        baseline.usage.setReadingForTesting(true)
        candidate.usage.setReadingForTesting(true)
        pump(0.015)
        let offTabSummary = Self.makeUsageSummary(days: days, tokenScale: 40)
        baseline.usage.setSummaryForTesting(offTabSummary, reading: true)
        candidate.usage.setSummaryForTesting(offTabSummary, reading: true)
        pump(0.015)
        baseline.usage.setReadingForTesting(false)
        candidate.usage.setReadingForTesting(false)
        pump(0.04)

        #expect(baseline.host.fittingSizeCalls == 3)
        #expect(candidate.host.fittingSizeCalls == 0)
    }
}
