import Foundation
import Testing
@testable import LimitBarKit

@Suite struct QuotaAutopilotTests {
    let now = Date(timeIntervalSince1970: 1_799_000_000)
    func hour(_ offset: Double) -> Date { now.addingTimeInterval(offset * 3600) }

    func window(_ used: Double? = 40, _ reset: Double? = 2, _ label: String = "5-hour",
                _ period: WindowPeriod = .fiveHour, dateOnly: Bool = false) -> QuotaWindow {
        QuotaWindow(id: QuotaWindow.slug(label), label: label, shortLabel: "", period: period,
                    usedPercent: used, resetsAt: reset.map(hour), resetIsDateOnly: dateOnly)
    }

    func reading(_ used: Double = 40, at offset: Double = 0, provider: ProviderID = .codex,
                 source: String = "mac", reset: Double = 2, origin: DataOrigin = .collector) -> ProviderReading {
        let q = ProviderQuota(id: provider, name: provider.rawValue.capitalized, kind: .cli, status: .ok,
                              windows: [window(used, reset)], measuredAt: hour(offset))
        return ProviderReading(quota: q, source: SourceDevice(id: source, name: "PRIVATE"),
                               generatedAt: hour(offset), origin: origin)
    }

    func history(_ values: [Double] = [10, 20, 30, 40], reset: Double = 2) -> QuotaHistory {
        var h = QuotaHistory()
        for (i, value) in values.enumerated() {
            let t = -Double(values.count - 1 - i) / 2
            h.record([reading(value, at: t, reset: reset)], now: hour(t))
        }
        return h
    }

    func plan(_ readings: [ProviderReading], _ h: QuotaHistory = QuotaHistory(),
              task: QuotaTask = .coding, manual: [BankedReset] = []) -> QuotaPlan {
        QuotaAutopilot.plan(task: task, readings: readings, history: h, manualResets: manual, now: now)
    }

    @Test func workloadReroutesAnOverbookedProviderAndDefersWhenFull() {
        let candidates = [reading(70, reset: 0.10), reading(70, provider: .claude, reset: 0.10)]
        let result = QuotaWorkload.plan(Array(repeating: .coding, count: 6),
                                         readings: candidates, history: QuotaHistory(), now: now)
        #expect(result.compactMap { $0.route?.provider } == [.claude, .codex])
        #expect(result.filter { $0.route == nil }.count == 4)
        #expect(result.first?.remainingAfter == 5)
        #expect(result.last?.reason.contains("already held") == true)
    }

    @Test func workloadPriorityLimitsBatchAndNeverCreditsAReset() {
        let candidates = [reading(70, reset: 0.10)]
        let noCredit = QuotaWorkload.plan([.overnight, .tiny], readings: candidates,
                                           history: QuotaHistory(), now: now)
        #expect(noCredit[0].route == nil)
        #expect(noCredit[1].route != nil)
        let repeated = QuotaWorkload.plan(Array(repeating: .tiny, count: 50), readings: candidates,
                                           history: QuotaHistory(), now: now)
        #expect(repeated.count == QuotaWorkload.maxJobs)
        #expect(repeated[1].reservedBefore == 2)
    }

    @Test func workloadDoesNotSpendSameFamilyCapacityAcrossModels() {
        // Unknown sharing: do not overbook the Antigravity and consumer Gemini readings.
        let candidates = [reading(70, provider: .gemini, reset: 0.10), reading(70, provider: .geminiApp, reset: 0.10)]
        let result = QuotaWorkload.plan(Array(repeating: .coding, count: 3),
                                         readings: candidates, history: QuotaHistory(), now: now)
        #expect(result.filter { $0.route != nil }.count == 1)
        #expect(result.filter { $0.route == nil }.count == 2)
    }

    @Test func measuredPaceAndUnusedArePerWindowAndClockAligned() throws {
        let h = history()
        let p = plan([reading()], h)
        let w = try #require(p.recommendation?.limiting)
        #expect(w.basis == .observed)
        #expect(w.confidence == .high)
        #expect(w.sampleCount == 4)
        #expect(w.pace == 20)
        #expect(w.exhaustion == nil)
        #expect(w.unusedAtReset == 20)
        #expect(p.wasteRisk?.unused == 20)
        #expect(p.timeline.map(\.kind) == [.reset])
        let later = QuotaAutopilot.plan(task: .coding, readings: [reading()], history: h, now: hour(0.5))
        #expect(later.recommendation?.limiting?.estimatedRemainingNow == 50)
        #expect(later.recommendation?.limiting?.unusedAtReset == 20)
        #expect(later.recommendation?.confidence == .medium)
        #expect(QuotaAutopilot.plan(task: .coding, readings: [reading()], history: h, now: hour(1)).recommendation == nil)
    }

    @Test func likelyExhaustionBlocksALongJobButAllowsTiny() throws {
        let h = history([60, 70, 80, 90])
        let p = plan([reading(90)], h)
        #expect(p.recommendation == nil)
        let w = try #require(p.alternatives.first?.limiting)
        #expect(w.exhaustion == hour(0.5))
        #expect(w.unusedAtReset == 0)
        #expect(p.wasteRisk == nil)
        #expect(p.timeline.map(\.kind) == [.exhaustion, .reset])
        #expect(plan([reading(90)], h, task: .tiny).recommendation != nil)
        let later = QuotaAutopilot.plan(task: .tiny, readings: [reading(90)], history: h, now: hour(0.5))
        #expect(later.recommendation == nil)
        #expect(later.alternatives.first?.exclusion?.contains("already") == true)
    }

    @Test func singleReadingIsExplicitlyLowConfidenceAndHorizonBounded() throws {
        let w = try #require(plan([reading(30)]).recommendation?.limiting)
        #expect(w.basis == .windowAverage)
        #expect(w.pace == 10)
        #expect(w.confidence == .low)
        #expect(w.unusedAtReset == 50)
        let fresh = plan([reading(1, reset: 4.9)])
        #expect(fresh.recommendation?.limiting?.basis == .snapshot)
        #expect(fresh.wasteRisk == nil)
        var weekly = reading()
        weekly.quota.windows = [window(20, 100, "Week", .week)]
        #expect(plan([weekly]).recommendation?.limiting?.unusedAtReset == nil)
        #expect(plan([reading(0)]).recommendation?.limiting?.pace == nil)
        let flat = plan([reading(30)], history([30, 30, 30]))
        #expect(flat.recommendation?.limiting?.pace == 0)
        #expect(flat.wasteRisk?.unused == 70)
    }

    @Test func missingAndCalendarOnlyTimesNeverBecomePrecisePredictions() {
        var r = reading()
        r.quota.windows = [window(20, nil)]
        #expect(plan([r]).timeline.isEmpty)
        #expect(plan([r]).recommendation?.confidence == .low)
        r.quota.windows = [window(20, 2, dateOnly: true)]
        #expect(plan([r]).timeline.first?.dateOnly == true)
        #expect(plan([r]).recommendation?.limiting?.pace == nil)
        #expect(plan([r]).wasteRisk == nil)
        r.quota.windows = [window(20, -25, dateOnly: true)]
        #expect(plan([r]).recommendation == nil)
    }

    @Test func rejectBadInputsEvenAlongsideAttractiveWindows() {
        for status in ProviderStatus.allCases where status != .ok {
            var r = reading()
            r.quota.status = status
            #expect(plan([r]).recommendation == nil)
        }
        for w in [window(nil), window(.nan), window(100), window(12, 0), window(23, -1)] {
            var r = reading()
            r.quota.windows = [window(0, 12, "Week", .week), w]
            #expect(plan([r]).recommendation == nil)
        }
        var r = reading()
        r.quota.isCarriedOver = true
        #expect(plan([r]).recommendation == nil)
        #expect(plan([r]).timeline.isEmpty)
        r = reading()
        r.quota.measuredAt = nil
        #expect(plan([r]).recommendation == nil)
        r = reading()
        r.generatedAt = hour(1)
        #expect(plan([r]).recommendation == nil)
        r.generatedAt = hour(-1)
        #expect(plan([r]).recommendation == nil)
        #expect(plan([reading(at: 1)]).recommendation == nil)
        #expect(plan([reading(at: -4)]).recommendation == nil)
        #expect(plan([reading(origin: .unknown)]).recommendation == nil)
        #expect(plan([]).recommendation == nil)
    }

    @Test func duplicatesRolloverUsageDropsAndIncompatibleOriginsCannotFabricatePace() throws {
        var h = history()
        let duplicate = h.record([reading()], now: now)
        let older = h.record([reading(60, at: -1)], now: now)
        let future = h.record([reading(50, at: 1)], now: now)
        let demo = h.record([reading(at: 1, origin: .fixture)], now: hour(1))
        #expect(!duplicate && !older && !future && !demo)
        var failed = reading(60, at: 1)
        failed.quota.isCarriedOver = true
        let carried = h.record([failed], now: hour(1))
        #expect(!carried)
        #expect(plan([reading(source: "other")], h).recommendation?.limiting?.basis != .observed)
        #expect(plan([reading(reset: 3)], h).recommendation?.limiting?.basis != .observed)
        #expect(plan([reading(2)], h).recommendation?.limiting?.basis != .observed)
        #expect(plan([reading(origin: .fixture)], h).recommendation?.limiting?.basis != .observed)
        #expect(plan([reading(at: -4), reading(5, provider: .claude, origin: .sample)], h).recommendation == nil)
        for next in [reading(4, at: 0.01), reading(48, at: 0.1, source: "other"), reading(48, at: 0.1, reset: 4)] {
            var copy = h
            let added = copy.record([next], now: hour(0.1))
            #expect(added)
            let p = QuotaAutopilot.plan(task: .tiny, readings: [next], history: copy, now: hour(0.1))
            #expect(p.recommendation?.limiting?.sampleCount == 1)
        }
    }

    @Test func historyIsBoundedPrivateAndRestorable() throws {
        var h = QuotaHistory()
        for i in 0...1600 {
            var r = reading(12, at: Double(i - 1600) / 60, reset: 24)
            r.quota.notes = ["PRIVATE"]
            r.quota.plan = "PRIVATE"
            r.quota.windows = [window(12, 24, "Week", .week)]
            h.record([r], now: r.generatedAt)
        }
        let data = try #require(h.localData)
        #expect(QuotaHistory.restore(data) == h)
        #expect(!String(decoding: data, as: UTF8.self).contains("PRIVATE"))
        #expect(data.count < 20_000)
        #expect(QuotaHistory.restore(Data("bad".utf8)) == QuotaHistory())
        #expect(QuotaHistory(origin: .fixture).localData == nil)
        #expect(QuotaHistory.restore(try JSONEncoder().encode(QuotaHistory(origin: .sample))) == QuotaHistory())
        var r = reading()
        r.quota.status = .signedOut
        let cleared = h.record([r], now: now)
        #expect(cleared)
        #expect(h == QuotaHistory())
    }

    @Test func bankedCreditsNeverChangeTheRouteOrCountAsRefills() throws {
        var r = reading(100)
        let before = plan([r])
        r.quota.bankedResets = [hour(-1), hour(0.2), hour(0.2)]
        let manual = BankedReset(provider: "ChatGPT", count: 8, date: hour(0.2), includesTime: true, timeZone: .gmt)
        let p = plan([r], manual: [manual])
        #expect(p.recommendation == nil)
        #expect(p.alternatives == before.alternatives)
        #expect(p.timeline.map(\.kind) == [.bankedExpiry, .reset])
        #expect(p.timeline.first?.count == 2)
        #expect(p.timeline.first?.unused == nil)
        #expect(p.timeline.last?.date == hour(2))
        r.quota.isCarriedOver = true
        #expect(plan([r]).timeline.first?.lastKnown == true)
        let day = BankedReset(provider: "Claude", date: hour(48), includesTime: false, timeZone: .gmt)
        #expect(plan([], manual: [day]).timeline.first?.dateOnly == true)
    }

    @Test func modelPoolsSharedCreditsAndBottlenecks() throws {
        var claude = reading(40, provider: .claude)
        claude.quota.windows += [window(100, 32, "Duet", .credit), window(100, 32, "Opus week", .week),
                                 window(20, 32, "Sonnet week", .week)]
        let p = plan([claude, reading(0, provider: .duet)])
        #expect(p.recommendation?.model == "Sonnet")
        #expect(p.alternatives.count == 1)
        #expect(p.alternatives.first?.model == "Opus")
        #expect(p.timeline.filter { $0.window == "5h" }.count == 1)
        claude.quota.windows.append(window(100, 32, "Week", .week))
        #expect(plan([claude]).recommendation == nil)
        var agy = reading(provider: .gemini)
        agy.quota.windows = [window(100, 20, "Gemini Models", .week), window(34, 2, "Claude and GPT Models")]
        #expect(plan([agy]).recommendation?.model == "Claude and GPT Models")
        var grok = reading(provider: .grok)
        grok.quota.windows = [window(50, 10, "Weekly credits", .credit)]
        #expect(plan([grok]).recommendation?.provider == .grok)
    }

    @Test func suggestionsRespectModelEvidenceAndOrdering() throws {
        let a = reading(), b = reading(provider: .claude)
        #expect(plan([a, b]) == plan([b, a]))
        let p = plan([a, b])
        #expect(p.alternatives.first?.whyNot(p.recommendation).contains("tied") == true)
        let models: [ProviderID: [String]] = [.codex: ["invalid/model", "sample-full", "sample-mini"]]
        for task in QuotaTask.allCases {
            let route = QuotaAutopilot.plan(task: task, readings: [a], history: QuotaHistory(),
                                            recentModels: models, now: now).recommendation
            #expect(route?.model == (task == .tiny ? "sample-mini" : "sample-full"))
            #expect(route?.modelSource == .recentUsage)
        }
    }

    #if DEBUG
    @Test func fixtureRoutesAndHighlights() throws {
        let s = AutopilotFixture.surplus.make(now: now)
        #expect(s.plan(.coding).recommendation?.provider == .codex)
        #expect(s.plan(.tiny).recommendation?.provider == .geminiApp)
        #expect(s.plan(.research).recommendation?.provider == .geminiApp)
        #expect(s.plan(.overnight).recommendation?.provider == .devin)
        #expect(s.plan(.coding).highlights.map(\.kind) == [.exhaustion, .reset, .bankedExpiry])
        #expect(s.plan(.coding).wasteRisk?.provider == "Codex")
        #expect(AutopilotFixture.pressure.make(now: now).plan(.coding).recommendation?.model == "Sonnet")
        #expect(AutopilotFixture.offline.make(now: now).plan(.tiny).recommendation == nil)
        #expect(AutopilotFixture.cold.make(now: now).plan(.coding).recommendation?.confidence == .low)
    }
    #endif
}
