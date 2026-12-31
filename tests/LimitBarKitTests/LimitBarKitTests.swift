import Foundation
import Testing
import LimitBarKit

// Fixed clock: 2026-12-08 16:00 UTC.
let now = Date(timeIntervalSince1970: 1_796_745_600)
let mac = SourceDevice(id: "11111111-1111-1111-1111-111111111111", name: "Test Mac", appVersion: "1.1.0")

func window(_ label: String, _ used: Double?, resetIn: TimeInterval? = 3600, dateOnly: Bool = false) -> QuotaWindow {
    QuotaWindow(id: QuotaWindow.slug(label), label: label, shortLabel: label == "Week" ? "w" : "5h",
                period: QuotaWindow.period(label: label, short: label == "Week" ? "w" : "5h"), usedPercent: used,
                resetsAt: resetIn.map { now.addingTimeInterval($0) }, resetIsDateOnly: dateOnly)
}

func provider(_ id: ProviderID, used: Double? = 40, measured: TimeInterval = -60, status: ProviderStatus = .ok,
              carried: Bool = false) -> ProviderQuota {
    ProviderQuota(id: id, name: id.rawValue.capitalized, kind: .cli, status: status, plan: "Pro",
                  headlineWindowID: "5-hour", windows: status == .ok || status == .expired ? [window("5-hour", used), window("Week", 12, resetIn: 86_400 * 3)] : [],
                  measuredAt: now.addingTimeInterval(measured), isCarriedOver: carried)
}

func envelope(_ providers: [ProviderQuota], at t: TimeInterval = -30, source: SourceDevice = mac,
              origin: DataOrigin = .collector) -> QuotaEnvelope {
    QuotaEnvelope(origin: origin, generatedAt: now.addingTimeInterval(t), source: source, providers: providers)
}

// MARK: - Contract & codec

@Suite struct CodecTests {
    @Test func roundTrip() throws {
        let e = envelope([provider(.claude), provider(.devin, used: nil)])
        let back = try QuotaCodec.decode(try QuotaCodec.encode(e))
        #expect(back == e)
        #expect(back.schema == "limitbar.quota" && back.version == 1)
    }

    @Test func rejectsNewerMajorVersion() throws {
        var json = String(decoding: try QuotaCodec.encode(envelope([provider(.claude)])), as: UTF8.self)
        json = json.replacingOccurrences(of: "\"version\":1", with: "\"version\":2")
        #expect(throws: QuotaCodecError.unsupportedVersion(2)) { try QuotaCodec.decode(Data(json.utf8)) }
    }

    @Test func rejectsWrongSchemaAndGarbage() {
        #expect(throws: QuotaCodecError.wrongSchema("other")) {
            try QuotaCodec.decode(Data(#"{"schema":"other","version":1}"#.utf8))
        }
        #expect(throws: QuotaCodecError.malformed) { try QuotaCodec.decode(Data("nope".utf8)) }
        #expect(throws: QuotaCodecError.malformed) {
            try QuotaCodec.decode(Data(#"{"schema":"limitbar.quota","version":1}"#.utf8))
        }
    }

    @Test func rejectsOversizedPayload() {
        let big = Data(repeating: 0x20, count: QuotaContract.maxPayloadBytes + 1)
        #expect(throws: QuotaCodecError.tooLarge(big.count)) { try QuotaCodec.decode(big) }
    }

    /// Forward compatibility: unknown keys, unknown enum values, missing optional fields, fractional dates.
    @Test func toleratesAdditiveChanges() throws {
        let json = #"""
        {"schema":"limitbar.quota","version":1,"origin":"collector","generatedAt":"2026-12-03T15:59:30.250Z",
         "futureField":{"x":1},
         "source":{"id":"m1","name":"Mac"},
         "providers":[{"id":"kiro","status":"rateLimitedSomehow","kind":"plugin",
                       "windows":[{"label":"Monthly credits","usedPercent":12.5,"period":"quarter"},
                                  {"label":"Bogus","usedPercent":140}]}]}
        """#
        let e = try QuotaCodec.decode(Data(json.utf8))
        let p = try #require(e.providers.first)
        #expect(p.id == ProviderID("kiro") && p.name == "kiro")
        #expect(p.status == .unknown && p.kind == .unknown)
        #expect(p.windows[0].id == "monthly-credits" && p.windows[0].period == .other && p.windows[0].usedPercent == 12.5)
        #expect(p.windows[1].usedPercent == nil)           // out of range: dropped, not clamped
        #expect(p.balances.isEmpty && p.notes.isEmpty && !p.isCarriedOver)
    }

    @Test func periodsFromMacLabels() {
        #expect(QuotaWindow.period(label: "5-hour", short: "5h") == .fiveHour)
        #expect(QuotaWindow.period(label: "Week", short: "w") == .week)
        #expect(QuotaWindow.period(label: "Day", short: "d") == .day)
        #expect(QuotaWindow.period(label: "Promo credit", short: "w") == .credit)
        #expect(QuotaWindow.period(label: "Duet", short: "w") == .credit)
        #expect(QuotaWindow.period(label: "Gemini Test Model", short: "w") == .week)
    }

    @Test func headlineFallsBackToMostUsed() {
        var p = provider(.claude, used: 5)
        p.headlineWindowID = nil
        p.windows[1].usedPercent = 80
        #expect(p.headline?.label == "Week")
        p.headlineWindowID = "5-hour"
        #expect(p.headline?.label == "5-hour")
    }
}

// MARK: - Freshness

@Suite struct FreshnessTests {
    let policy = FreshnessPolicy.standard

    @Test func freshAgingStale() {
        #expect(policy.evaluate(provider(.claude, measured: -60), generatedAt: now, now: now) == .fresh)
        #expect(policy.evaluate(provider(.claude, measured: -40 * 60), generatedAt: now, now: now) == .aging)
        #expect(policy.evaluate(provider(.claude, measured: -4 * 3600), generatedAt: now, now: now) == .stale)
    }

    @Test func carriedOverIsNeverFresh() {
        #expect(policy.evaluate(provider(.muse, measured: -60, carried: true), generatedAt: now, now: now) == .aging)
    }

    @Test func expiredIsStaleAndNoReadingIsUnavailable() {
        #expect(policy.evaluate(provider(.devin, status: .expired), generatedAt: now, now: now) == .stale)
        #expect(policy.evaluate(provider(.grok, status: .signedOut), generatedAt: now, now: now) == .unavailable)
        #expect(policy.evaluate(provider(.grok, status: .missing), generatedAt: now, now: now) == .unavailable)
    }

    /// A young reading from a Mac that stopped publishing is not "fresh": nobody is watching it.
    @Test func silentMacDowngradesFreshReading() {
        let p = provider(.claude, measured: -60)
        let laterNow = now.addingTimeInterval(50 * 60)
        #expect(policy.evaluate(p, generatedAt: now, now: laterNow) == .stale || policy.evaluate(p, generatedAt: now, now: laterNow) == .aging)
        // Same reading, measuredAt young relative to laterNow, but envelope old.
        var young = p; young.measuredAt = laterNow.addingTimeInterval(-60)
        #expect(policy.evaluate(young, generatedAt: now, now: laterNow) == .aging)
        #expect(policy.macIsSilent(lastGeneratedAt: now, now: laterNow))
        #expect(!policy.macIsSilent(lastGeneratedAt: now, now: now.addingTimeInterval(60)))
        #expect(policy.macIsSilent(lastGeneratedAt: nil, now: now))
    }

    @Test func resetPassedIncludingDateOnly() {
        #expect(window("5-hour", 50, resetIn: -1).resetPassed(at: now))
        #expect(!window("5-hour", 50, resetIn: 60).resetPassed(at: now))
        #expect(!window("Week", 50, resetIn: -3600, dateOnly: true).resetPassed(at: now))    // that whole day counts
        #expect(window("Week", 50, resetIn: -86_401, dateOnly: true).resetPassed(at: now))
    }

    @Test func transitionsAreFutureSortedAndIncludeResets() {
        let p = provider(.claude, measured: -60)
        let t = policy.transitions(for: p, generatedAt: now, after: now)
        #expect(t == t.sorted() && t.allSatisfy { $0 > now })
        #expect(t.contains(now.addingTimeInterval(3600)))              // 5-hour reset
        #expect(t.contains(now.addingTimeInterval(-60 + 35 * 60)))     // fresh → aging
    }

    @Test func levels() {
        #expect(QuotaLevel(usedPercent: 10) == .normal)
        #expect(QuotaLevel(usedPercent: 75) == .elevated)
        #expect(QuotaLevel(usedPercent: 95) == .critical)
        #expect(QuotaLevel(usedPercent: 100) == .exhausted)
        #expect(QuotaLevel(usedPercent: nil) == .normal)
    }
}

// MARK: - Merge / sync logic

@Suite struct MergeTests {
    @Test func ingestNewerReplacesOlderIgnored() {
        var s = CompanionSnapshot()
        #expect(QuotaMerge.ingest(envelope([provider(.claude, used: 10)], at: -100), receivedAt: now, into: &s) == .accepted)
        #expect(QuotaMerge.ingest(envelope([provider(.claude, used: 20)], at: -50), receivedAt: now, into: &s) == .accepted)
        #expect(QuotaMerge.ingest(envelope([provider(.claude, used: 5)], at: -200), receivedAt: now, into: &s) == .olderIgnored)
        #expect(s.envelopes.count == 1)
        #expect(s.reading(.claude)?.quota.headline?.usedPercent == 20)
    }

    @Test func identicalIsUnchanged() {
        var s = CompanionSnapshot()
        let e = envelope([provider(.claude)])
        QuotaMerge.ingest(e, receivedAt: now, into: &s)
        #expect(QuotaMerge.ingest(e, receivedAt: now.addingTimeInterval(5), into: &s) == .unchanged)
    }

    @Test func twoMacsMergePerProvider() {
        var s = CompanionSnapshot()
        let other = SourceDevice(id: "22222222-2222-2222-2222-222222222222", name: "Studio")
        QuotaMerge.ingest(envelope([provider(.claude, used: 10, measured: -600), provider(.codex, status: .missing)]),
                          receivedAt: now, into: &s)
        QuotaMerge.ingest(envelope([provider(.claude, used: 30, measured: -60), provider(.codex, used: 7)], source: other),
                          receivedAt: now, into: &s)
        #expect(s.envelopes.count == 2)
        let r = s.readings
        #expect(r.map(\.id) == [.claude, .codex])                         // known display order
        #expect(r[0].quota.headline?.usedPercent == 30 && r[0].source.name == "Studio")   // newest reading wins
        #expect(r[1].quota.hasReading && r[1].source.name == "Studio")    // numbers beat "missing"
    }

    @Test func sampleNeverOverwritesRealAndRealReplacesSample() {
        var s = CompanionSnapshot()
        let sampleMac = SourceDevice(id: "sample", name: "Sample")
        QuotaMerge.ingest(envelope([provider(.claude)], source: sampleMac, origin: .sample), receivedAt: now, into: &s)
        #expect(s.nonRealOrigin == .sample && !s.hasRealData)
        QuotaMerge.ingest(envelope([provider(.codex)]), receivedAt: now, into: &s)
        #expect(s.hasRealData && s.nonRealOrigin == nil && s.envelopes.count == 1)
        #expect(QuotaMerge.ingest(envelope([provider(.claude)], at: 0, source: sampleMac, origin: .sample),
                                  receivedAt: now, into: &s) == .sampleIgnored)
    }

    @Test func persistenceRoundTripAndCorruptFile() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("lbk-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let files = CompanionFiles(directory: dir)
        #expect(files.loadState().isEmpty)
        var s = CompanionSnapshot(lastSyncSuccess: now)
        QuotaMerge.ingest(envelope([provider(.claude)]), receivedAt: now, into: &s)
        try files.saveState(s)
        #expect(files.loadState() == s)
        try Data("{corrupt".utf8).write(to: dir.appendingPathComponent("companion-state.v1.json"))
        #expect(files.loadState().isEmpty)                                // never crashes a widget
        var settings = CompanionSettings(); settings.showSampleData = true
        try files.saveSettings(settings)
        #expect(files.loadSettings().showSampleData)
    }
}

// MARK: - Tracked providers (free vs Pro)

@Suite struct SelectionTests {
    func readings(_ ids: [ProviderID], withNumbers: Set<ProviderID>) -> [ProviderReading] {
        ids.map { ProviderReading(quota: provider($0, status: withNumbers.contains($0) ? .ok : .signedOut),
                                  source: mac, generatedAt: now, origin: .collector) }
    }

    @Test func defaultTracksProvidersWithNumbersUpToFreeLimit() {
        let r = readings([.claude, .gemini, .codex, .muse], withNumbers: [.codex, .muse, .claude])
        let sel = ProviderSelection()
        #expect(ProviderSelection.freeLimit == 3)
        #expect(sel.tracked(available: r, tier: .free) == [.claude, .codex, .muse])
        #expect(sel.tracked(available: r, tier: .pro).count == 4)
    }

    @Test func toggleRespectsLimit() {
        let r = readings([.claude, .codex, .muse, .devin], withNumbers: [.claude, .codex, .muse, .devin])
        var sel = ProviderSelection()
        #expect(sel.toggle(.devin, available: r, tier: .free) == .limitReached)
        #expect(sel.toggle(.codex, available: r, tier: .free) == .removed)
        #expect(sel.toggle(.devin, available: r, tier: .free) == .added)
        #expect(sel.tracked(available: r, tier: .free) == [.claude, .muse, .devin])
    }

    /// Pro → free keeps the first choices and locks the rest; upgrading again restores them.
    @Test func downgradeLocksUpgradeRestores() {
        let all: [ProviderID] = [.claude, .codex, .muse, .devin, .gemini]
        let r = readings(all, withNumbers: Set(all))
        var sel = ProviderSelection()
        sel.toggle(.claude, available: r, tier: .pro)       // remove claude under Pro
        #expect(sel.tracked(available: r, tier: .pro) == [.codex, .muse, .devin, .gemini])
        #expect(sel.tracked(available: r, tier: .free) == [.codex, .muse, .devin])
        #expect(!sel.isTracked(.gemini, available: r, tier: .free))
        #expect(sel.tracked(available: r, tier: .pro) == [.codex, .muse, .devin, .gemini])
    }
}

// MARK: - Formatting

@Suite struct FormatTests {
    @Test func percentNeverRoundsUpTo100() {
        #expect(QuotaFormat.percent(99.6) == "99%")
        #expect(QuotaFormat.percent(100) == "100%")
        #expect(QuotaFormat.percent(42.4) == "42%")
        #expect(QuotaFormat.percent(nil) == "—")
    }
    @Test func durationsAndAges() {
        #expect(QuotaFormat.duration(45 * 60) == "45m")
        #expect(QuotaFormat.duration(3 * 3600 + 12 * 60) == "3h 12m")
        #expect(QuotaFormat.duration(2 * 86_400 + 4 * 3600) == "2d 4h")
        #expect(QuotaFormat.age(now.addingTimeInterval(-30), now: now) == "just now")
        #expect(QuotaFormat.age(now.addingTimeInterval(-4 * 60), now: now) == "4 min ago")
        #expect(QuotaFormat.age(now.addingTimeInterval(-2 * 86_400), now: now) == "2 days ago")
    }
    @Test func resetText() {
        #expect(QuotaFormat.reset(window("5-hour", 10, resetIn: 3600), now: now) == "Resets in 1h")
        #expect(QuotaFormat.reset(window("5-hour", 10, resetIn: -10), now: now) == "Reset since last reading")
        #expect(QuotaFormat.reset(window("5-hour", 10, resetIn: nil), now: now) == nil)
    }

    @Test func dateOnlyResetTextUsesTheRawProviderDayThroughThatDay() throws {
        var ny = Calendar(identifier: .gregorian)
        ny.timeZone = try #require(TimeZone(identifier: "America/New_York"))
        let locale = Locale(identifier: "en_US")
        func dayText(_ date: Date) -> String {
            let f = DateFormatter()
            f.calendar = ny; f.locale = locale; f.timeZone = ny.timeZone
            f.setLocalizedDateFormatFromTemplate("EEE MMM d")
            return f.string(from: date)
        }
        let dayStart = try #require(ny.date(from: DateComponents(year: 2026, month: 12, day: 9)))
        let w = QuotaWindow(id: "week", label: "Week", shortLabel: "w", period: .week,
                            usedPercent: 20, resetsAt: dayStart, resetIsDateOnly: true)
        let rawDay = "Resets \(dayText(dayStart))"

        #expect(QuotaFormat.reset(w, now: dayStart.addingTimeInterval(-3600), calendar: ny, locale: locale) == rawDay)
        #expect(QuotaFormat.reset(w, now: dayStart.addingTimeInterval(12 * 3600), calendar: ny, locale: locale) == rawDay)
        #expect(QuotaFormat.reset(w, now: dayStart.addingTimeInterval(86_399), calendar: ny, locale: locale) == rawDay)
        #expect(rawDay != "Resets \(dayText(dayStart.addingTimeInterval(86_400)))")
        #expect(QuotaFormat.reset(w, now: dayStart.addingTimeInterval(86_400), calendar: ny, locale: locale) == "Reset since last reading")
    }

    @Test func timedResetTextStillUsesTheExactResetMoment() {
        let reset = now.addingTimeInterval(2 * 3600 + 15 * 60)
        let w = QuotaWindow(id: "5-hour", label: "5-hour", shortLabel: "5h", period: .fiveHour,
                            usedPercent: 10, resetsAt: reset, resetIsDateOnly: false)
        #expect(QuotaFormat.reset(w, now: now) == "Resets in 2h 15m")
        #expect(QuotaFormat.reset(w, now: reset.addingTimeInterval(-1)) == "Resets in <1m")
        #expect(QuotaFormat.reset(w, now: reset) == "Reset since last reading")
    }
    @Test func accessibilitySentence() {
        let p = provider(.claude, used: 42)
        let s = QuotaFormat.accessibility(p, p.windows[0], freshness: .stale, now: now)
        #expect(s.contains("42 percent used") && s.contains("last known value"))
    }
}

// MARK: - "Reset soonest" order

@Suite struct ProviderSortTests {
    /// A reading whose windows reset the given number of seconds from `now` (nil = no reset time).
    func reading(_ id: ProviderID, resets: [TimeInterval?], status: ProviderStatus = .ok,
                 carried: Bool = false) -> ProviderReading {
        var p = provider(id, status: status, carried: carried)
        p.windows = resets.enumerated().map { window("W\($0.offset)", 10, resetIn: $0.element) }
        return ProviderReading(quota: p, source: mac, generatedAt: now, origin: .collector)
    }
    func order(_ r: [ProviderReading], at t: Date = now) -> [ProviderID] {
        ProviderSort.fiveHourSoonest.apply(to: r, now: t).map(\.id)
    }

    @Test func earliestFutureWindowRanks() {
        let r = [reading(.claude, resets: [7200, 90_000]), reading(.codex, resets: [90_000, 60]),
                 reading(.muse, resets: [-10, nil, 600])]
        #expect(order(r) == [.codex, .muse, .claude])
        #expect(ProviderSort.standard.apply(to: r, now: now) == r)
    }

    @Test func onlyCardWindowsCount() {
        let r = [reading(.claude, resets: [500, 500, 500, 1]), reading(.codex, resets: [100])]
        #expect(order(r) == [.codex, .claude])
    }

    @Test func tiesKeepIncomingOrder() {
        let r = [reading(.muse, resets: [60]), reading(.claude, resets: [60]), reading(.codex, resets: [60])]
        #expect(order(r) == [.muse, .claude, .codex])
    }

    @Test func unknownAndPastGoLast() {
        let r = [reading(.claude, resets: [nil]), reading(.codex, resets: [-5]), reading(.gemini, resets: [0]),
                 reading(.grok, resets: [60], status: .signedOut), reading(.muse, resets: [60])]
        #expect(order(r) == [.muse, .claude, .codex, .gemini, .grok])
    }

    @Test func dateOnlyResetLastsThroughItsDay() {
        var day = reading(.claude, resets: [])
        day.quota.windows = [window("Month", 10, resetIn: -3600, dateOnly: true)]
        #expect(day.nextReset(after: now) == now.addingTimeInterval(86_400 - 3600))
        #expect(order([reading(.codex, resets: [90_000]), day]) == [.claude, .codex])
    }

    @Test func reordersWithNewDataAndTimeAndKeepsFlags() {
        let stale = reading(.claude, resets: [60, 7200], status: .expired, carried: true)
        let other = reading(.codex, resets: [3600])
        #expect(order([other, stale]) == [.claude, .codex])
        #expect(order([stale, other], at: now.addingTimeInterval(61)) == [.codex, .claude])
        let sorted = ProviderSort.fiveHourSoonest.apply(to: [other, stale], now: now)
        #expect(sorted.first == stale && stale.freshness(now: now) == .stale)
        #expect(order([stale, reading(.codex, resets: [30])]) == [.codex, .claude])
    }

    /// A reading with a 5-hour and a weekly window (nil = that window is absent).
    func periods(_ id: ProviderID, fiveHour: TimeInterval?, week: TimeInterval?) -> ProviderReading {
        var p = provider(id)
        p.windows = (fiveHour.map { [window("5-hour", 10, resetIn: $0)] } ?? [])
                  + (week.map { [window("Week", 10, resetIn: $0)] } ?? [])
        return ProviderReading(quota: p, source: mac, generatedAt: now, origin: .collector)
    }

    @Test func fiveHourAndWeeklySortsRankOnlyTheirWindow() {
        let r = [periods(.claude, fiveHour: 7200, week: 60),
                 periods(.codex, fiveHour: 600, week: 86_400),
                 periods(.muse, fiveHour: nil, week: 3600),
                 periods(.gemini, fiveHour: -5, week: nil)]
        #expect(ProviderSort.fiveHourSoonest.apply(to: r, now: now).map(\.id) == [.codex, .claude, .muse, .gemini])
        #expect(ProviderSort.weekSoonest.apply(to: r, now: now).map(\.id) == [.claude, .muse, .codex, .gemini])
    }

    /// 5-hour and weekly windows with the given percent used.
    func usage(_ id: ProviderID, fiveUsed: Double?, weekUsed: Double?, weekResetIn: TimeInterval = 86_400,
               status: ProviderStatus = .ok) -> ProviderReading {
        var p = provider(id, status: status)
        if status == .ok {
            p.windows = (fiveUsed.map { [window("5-hour", $0, resetIn: 3600)] } ?? [])
                      + (weekUsed.map { [window("Week", $0, resetIn: weekResetIn)] } ?? [])
        }
        return ProviderReading(quota: p, source: mac, generatedAt: now, origin: .collector)
    }

    @Test func useFirstWeighsWeeklyWasteByFiveHourRoom() throws {
        // 40 % used in 6 days: at that pace 53.3 % of the week is left unused at the reset in 24 h → 2.22 %/h,
        // scaled by the 90 % left in the 5-hour window → 2.0.
        let score = try #require(usage(.claude, fiveUsed: 10, weekUsed: 40).quota.useFirstScore(now: now))
        #expect(abs(score - 2.0) < 0.001)
        let r = [usage(.codex, fiveUsed: 10, weekUsed: 90),                       // on pace to use it all: 0
                 usage(.gemini, fiveUsed: 100, weekUsed: 40),                     // 5-hour window spent: 0
                 usage(.muse, fiveUsed: 10, weekUsed: 10, weekResetIn: 6 * 86_400),  // waste far off: 0.19
                 usage(.grok, fiveUsed: nil, weekUsed: nil, status: .signedOut),  // nothing to rank
                 usage(.claude, fiveUsed: 10, weekUsed: 40)]                      // 2.0
        #expect(ProviderSort.useFirst.apply(to: r, now: now).map(\.id) == [.claude, .muse, .codex, .gemini, .grok])
    }

    @Test func useFirstWithoutAWeeklyWindowMeasuresTheFiveHour() throws {
        // 50 % used 4 h into the window: that pace leaves 37.5 % unused in the last hour.
        let score = try #require(usage(.codex, fiveUsed: 50, weekUsed: nil).quota.useFirstScore(now: now))
        #expect(abs(score - 37.5) < 0.001)
        #expect(usage(.claude, fiveUsed: nil, weekUsed: nil).quota.useFirstScore(now: now) == nil)
    }
}

@Suite struct HarkCatalogContractTests {
    @Test func accountFreeUnknownUsageRoundTrip() throws {
        let json = #"""
        {"schema":"limitbar.quota","version":1,"origin":"collector","generatedAt":"2026-12-31T00:00:00Z",
        "source":{"id":"fixture","name":"Mac"},"providers":[{"id":"hark","name":"Hark","kind":"accountFree","status":"unavailable","windows":[]}]}
        """#
        let envelope = try QuotaCodec.decode(Data(json.utf8))
        let entry = try #require(envelope.providers.first)
        #expect(ProviderID.knownOrder.contains(.hark))
        #expect(entry.id.rawValue == "hark" && entry.kind == .accountFree && entry.status == .unavailable)
        #expect(entry.plan == nil && entry.windows.isEmpty && entry.balances.isEmpty)
        #expect(try QuotaCodec.decode(QuotaCodec.encode(envelope)) == envelope)
    }
}
