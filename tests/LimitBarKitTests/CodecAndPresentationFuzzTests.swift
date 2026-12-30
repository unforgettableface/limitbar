import Foundation
import Testing
@testable import LimitBarKit

/// Deterministic SplitMix64 generator (zero external dependencies) so every randomized property test
/// runs identically by default and prints an exact hex seed when overridden via `LIMITBAR_FUZZ_SEED`.
private struct SplitMix64 {
    private var state: UInt64

    init(seed: UInt64) {
        self.state = seed
    }

    mutating func nextUInt64() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    mutating func nextBool() -> Bool {
        (nextUInt64() & 1) == 1
    }

    mutating func nextInt(in range: ClosedRange<Int>) -> Int {
        let span = UInt64(bitPattern: Int64(range.upperBound) - Int64(range.lowerBound)) &+ 1
        if span == 0 { return Int(bitPattern: UInt(truncatingIfNeeded: nextUInt64())) }
        return range.lowerBound + Int(nextUInt64() % span)
    }

    mutating func nextUnitDouble() -> Double {
        Double(nextUInt64() >> 11) * (1.0 / 9_007_199_254_740_992.0)
    }

    mutating func nextDouble(in range: ClosedRange<Double>) -> Double {
        range.lowerBound + (range.upperBound - range.lowerBound) * nextUnitDouble()
    }

    mutating func choose<T>(from elements: [T]) -> T {
        elements[nextInt(in: 0...(elements.count - 1))]
    }
}

private enum FuzzSeedConfig {
    static let defaultSeed: UInt64 = 0x2026_1230_C0DE_CF07

    static var activeSeed: UInt64 {
        guard let raw = ProcessInfo.processInfo.environment["LIMITBAR_FUZZ_SEED"]?
            .trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else {
            return defaultSeed
        }
        if raw.lowercased().hasPrefix("0x"),
           let parsed = UInt64(raw.dropFirst(2), radix: 16) {
            return parsed
        }
        return UInt64(raw) ?? defaultSeed
    }

    static func hex(_ seed: UInt64) -> String {
        String(format: "0x%016llx", seed)
    }
}

@Suite("Deterministic Seeded Codec & Presentation Fuzzing")
struct CodecAndPresentationFuzzTests {

    // MARK: - Fixed Regression Corpus

    private static let extremeDoublesCorpus: [Double] = [
        0.0,
        -0.0,
        Double.leastNonzeroMagnitude,          // subnormal ~5e-324
        -Double.leastNonzeroMagnitude,
        Double.leastNormalMagnitude,           // ~2.2250738585072014e-308
        -Double.leastNormalMagnitude,
        0.0049,
        0.5,
        42.4,
        99.49,
        99.6,
        100.0,
        100.00000000000001,
        -0.00000000000001,
        1e12,
        1e19,
        -1e19,
        1e30,
        -1e30,
        1e308,
        -1e308,
        Double.greatestFiniteMagnitude,
        -Double.greatestFiniteMagnitude,
        Double.infinity,
        -Double.infinity,
        Double.nan,
    ]

    private static let extremeEpochsCorpus: [TimeInterval] = [
        0,
        -0.0,
        1_800_000_000,
        QuotaContract.minEpochSeconds,                     // 0001-01-01T00:00:00Z
        HostBudgetContract.maxEpochSeconds,                // 9999-12-31T23:59:59Z
        QuotaContract.minEpochSeconds - 1,
        QuotaContract.maxEpochSecondsExclusive,            // 10000-01-01T00:00:00Z
        -1e25,
        1e25,
        Double.greatestFiniteMagnitude,
        -Double.greatestFiniteMagnitude,
        Double.infinity,
        -Double.infinity,
        Double.nan,
    ]

    @Test("Fixed regression corpus: QuotaCodec IEEE-754 extremes, subnormals, -0, timestamps, and invalid JSON")
    func quotaCodecFixedCorpus() throws {
        // 1. Valid ISO-8601 boundary timestamps, timezones, fractional seconds, subnormals, -0.0, and out-of-range % drops.
        let validBoundaryJSON = #"""
        {
          "schema": "limitbar.quota",
          "version": 1,
          "origin": "collector",
          "generatedAt": "9999-12-31T23:59:59.999Z",
          "source": { "id": "device-1", "name": "Roomies Mac", "appVersion": "1.1.0" },
          "providers": [
            {
              "id": "claude",
              "name": "Claude",
              "kind": "cli",
              "status": "ok",
              "measuredAt": "0001-01-01T00:00:00Z",
              "subscriptionRenewalAt": "2026-12-31T23:59:59+05:30",
              "promoExpiresAt": "2026-12-30T12:00:00-08:00",
              "windows": [
                { "id": "neg-zero", "label": "5-hour", "shortLabel": "5h", "period": "fiveHour", "usedPercent": -0.0, "resetsAt": "2026-12-30T18:30:00+0000" },
                { "id": "subnormal", "label": "Week", "shortLabel": "w", "period": "week", "usedPercent": 5e-324 },
                { "id": "too-high", "label": "Burst", "usedPercent": 1e308 },
                { "id": "negative", "label": "Neg", "usedPercent": -5e-324 }
              ],
              "balances": [
                { "label": "Valid balance", "value": "$12.00", "usedPercent": -0.0 },
                { "label": "Overflow balance", "value": "$99.00", "usedPercent": 1e308 },
                { "label": "Negative balance", "value": "$1.00", "usedPercent": -0.1 }
              ]
            }
          ]
        }
        """#
        let decoded = try QuotaCodec.decode(Data(validBoundaryJSON.utf8))
        let p = try #require(decoded.providers.first)
        let wNegZero = try #require(p.windows.first(where: { $0.id == "neg-zero" })?.usedPercent)
        #expect(wNegZero == 0.0 && wNegZero.sign == .plus)
        #expect(p.windows.first(where: { $0.id == "subnormal" })?.usedPercent == Double.leastNonzeroMagnitude)
        #expect(p.windows.first(where: { $0.id == "too-high" })?.usedPercent == nil)
        #expect(p.windows.first(where: { $0.id == "negative" })?.usedPercent == nil)

        let balZero = try #require(p.balances[0].usedPercent)
        #expect(balZero == 0.0 && balZero.sign == .plus)
        #expect(p.balances[1].usedPercent == nil)
        #expect(p.balances[2].usedPercent == nil)

        // Re-encoding normalizes fractional seconds to whole seconds and round-trips cleanly.
        let reencoded = try QuotaCodec.encode(decoded)
        let roundTripped = try QuotaCodec.decode(reencoded)
        #expect(try QuotaCodec.encode(roundTripped) == reencoded)

        // 2. Rejected QuotaCodec corpus: nonfinite JSON tokens, integer overflows, bad timestamps, trailing date junk, missing fields.
        let invalidCorpus: [(String, QuotaCodecError)] = [
            ("", .malformed),
            ("{", .malformed),
            (#"{"schema":"limitbar.host-budget","version":1}"#, .wrongSchema("limitbar.host-budget")),
            (#"{"schema":"limitbar.quota","version":0}"#, .unsupportedVersion(0)),
            (#"{"schema":"limitbar.quota","version":99}"#, .unsupportedVersion(99)),
            (#"{"schema":"limitbar.quota","version":99999999999999999999999999999}"#, .malformed),
            (#"{"schema":"limitbar.quota","version":1,"origin":"collector","generatedAt":"2026-12-30T15:00:00Z"}"#, .malformed),
            (#"{"schema":"limitbar.quota","version":1,"origin":"collector","generatedAt":"2026-12-30T15:00:00Zjunk","source":{"id":"a","name":"b"},"providers":[]}"#, .malformed),
            (#"{"schema":"limitbar.quota","version":1,"origin":"collector","generatedAt":"0000-12-31T23:59:59Z","source":{"id":"a","name":"b"},"providers":[]}"#, .malformed),
            (#"{"schema":"limitbar.quota","version":1,"origin":"collector","generatedAt":"10000-01-01T00:00:00Z","source":{"id":"a","name":"b"},"providers":[]}"#, .malformed),
            (#"{"schema":"limitbar.quota","version":1,"origin":"collector","generatedAt":"2026-02-30T00:00:00Z","source":{"id":"a","name":"b"},"providers":[]}"#, .malformed),
            (#"{"schema":"limitbar.quota","version":1,"origin":"collector","generatedAt":"2026-12-30T15:00:00","source":{"id":"a","name":"b"},"providers":[]}"#, .malformed),
            (#"{"schema":"limitbar.quota","version":1,"origin":"collector","generatedAt":"2026-12-30T15:00:00Z","source":{"id":"a","name":"b"},"providers":[{"id":"claude","windows":[{"label":"5h","usedPercent":NaN}]}]}"#, .malformed),
            (#"{"schema":"limitbar.quota","version":1,"origin":"collector","generatedAt":"2026-12-30T15:00:00Z","source":{"id":"a","name":"b"},"providers":[{"id":"claude","windows":[{"label":"5h","usedPercent":Infinity}]}]}"#, .malformed),
            (#"{"schema":"limitbar.quota","version":1,"origin":"collector","generatedAt":"2026-12-30T15:00:00Z","source":{"id":"a","name":"b"},"providers":[{"id":"claude","windows":[{"label":"5h","usedPercent":-Infinity}]}]}"#, .malformed),
        ]
        for (payload, expectedError) in invalidCorpus {
            #expect(throws: expectedError) {
                _ = try QuotaCodec.decode(Data(payload.utf8))
            }
        }

        // Invalid UTF-8 bytes and oversized payloads fail closed with typed errors.
        #expect(throws: QuotaCodecError.malformed) {
            _ = try QuotaCodec.decode(Data([0xFF, 0xFE, 0x00, 0x7B]))
        }
        let oversized = Data(repeating: 0x20, count: QuotaContract.maxPayloadBytes + 1)
        #expect(throws: QuotaCodecError.tooLarge(oversized.count)) {
            _ = try QuotaCodec.decode(oversized)
        }

        // Mutated out-of-bounds Date on in-memory QuotaEnvelope fails closed on encode.
        var badEnv = QuotaEnvelope(
            origin: .collector,
            generatedAt: Date(timeIntervalSince1970: 1e25),
            source: SourceDevice(id: "m1", name: "Mac"),
            providers: []
        )
        #expect(throws: QuotaCodecError.malformed) {
            _ = try QuotaCodec.encode(badEnv)
        }
        badEnv.generatedAt = Date(timeIntervalSince1970: 1_800_000_000)
        badEnv.schema = "wrong"
        #expect(throws: QuotaCodecError.wrongSchema("wrong")) {
            _ = try QuotaCodec.encode(badEnv)
        }
    }

    @Test("Fixed regression corpus: HostBudgetCodec IEEE-754 extremes, subnormals, -0, overflows, and timestamps")
    func hostBudgetCodecFixedCorpus() throws {
        let negZeroAndSubnormalJSON = #"""
        {
          "schema": "limitbar.host-budget",
          "version": 1,
          "generatedAt": "9999-12-31T23:59:59.500Z",
          "tier": "normal",
          "reason": "ok_normal",
          "builds": {
            "activeSlots": 0,
            "allowedSlots": 2,
            "activeTargets": 0,
            "compilerJobs": 4,
            "scratchTarget": "seagate"
          },
          "host": {
            "internalFreeGiB": 5e-324,
            "seagateMounted": true,
            "seagateFreeGiB": -0.0,
            "swapUsedGiB": -0.0,
            "swapTotalGiB": 2.2250738585072014e-308,
            "load1": -0.0,
            "ncpu": 12
          },
          "mcpPool": {
            "totalBackends": 1,
            "activeBackends": 1,
            "hibernatedBackends": 0,
            "pinnedBrowserBackends": 0,
            "openBrowserPages": 0,
            "poolFootprintMiB": -0.0,
            "savedMiB": 5e-324,
            "backends": [
              {
                "name": "xcodebuildmcp",
                "kind": "replayable",
                "state": "active",
                "physFootprintMiB": -0.0,
                "openBrowserPages": 0
              }
            ]
          }
        }
        """#
        let snap = try HostBudgetCodec.decode(Data(negZeroAndSubnormalJSON.utf8))
        #expect(snap.host.seagateFreeGiB == 0.0 && snap.host.seagateFreeGiB.sign == .plus)
        #expect(snap.host.swapUsedGiB == 0.0 && snap.host.swapUsedGiB.sign == .plus)
        #expect(snap.host.load1 == 0.0 && snap.host.load1.sign == .plus)
        #expect(snap.swapSummaryLabel == "Swap 0.0 GB")
        #expect(!snap.swapSummaryLabel.contains("-0.0"))
        #expect(snap.mcpPool?.poolFootprintMiB.sign == .plus)

        let reencoded = try HostBudgetCodec.encode(snap)
        let roundTripped = try HostBudgetCodec.decode(reencoded)
        #expect(try HostBudgetCodec.encode(roundTripped) == reencoded)

        func rawHostBudget(
            generatedAt: String = "\"2026-12-30T15:00:00Z\"",
            activeSlots: String = "0",
            swapUsed: String = "1.0",
            ncpu: String = "12",
            gateway: String = "null"
        ) -> Data {
            Data("""
            {
              "schema": "limitbar.host-budget",
              "version": 1,
              "generatedAt": \(generatedAt),
              "tier": "normal",
              "reason": "ok_normal",
              "builds": {
                "activeSlots": \(activeSlots),
                "allowedSlots": 2,
                "activeTargets": 0,
                "compilerJobs": 4,
                "scratchTarget": "seagate"
              },
              "host": {
                "internalFreeGiB": 80.0,
                "seagateMounted": true,
                "seagateFreeGiB": 240.0,
                "swapUsedGiB": \(swapUsed),
                "swapTotalGiB": 2.0,
                "load1": 2.0,
                "ncpu": \(ncpu)
              },
              "gatewaySessions": \(gateway)
            }
            """.utf8)
        }

        // Non-finite JSON tokens, integer overflows, and invalid timestamps fail closed.
        #expect(throws: HostBudgetCodecError.malformed) {
            _ = try HostBudgetCodec.decode(rawHostBudget(swapUsed: "NaN"))
        }
        #expect(throws: HostBudgetCodecError.malformed) {
            _ = try HostBudgetCodec.decode(rawHostBudget(swapUsed: "Infinity"))
        }
        #expect(throws: HostBudgetCodecError.malformed) {
            _ = try HostBudgetCodec.decode(rawHostBudget(activeSlots: "99999999999999999999999999999"))
        }
        #expect(throws: HostBudgetCodecError.malformed) {
            _ = try HostBudgetCodec.decode(rawHostBudget(generatedAt: "\"2026-12-30T15:00:00Ztrailing\""))
        }
        #expect(throws: HostBudgetCodecError.malformed) {
            _ = try HostBudgetCodec.decode(rawHostBudget(generatedAt: "\"10000-01-01T00:00:00Z\""))
        }
        #expect(throws: HostBudgetCodecError.malformed) {
            _ = try HostBudgetCodec.decode(rawHostBudget(generatedAt: "\"0000-12-31T23:59:59Z\""))
        }
        #expect(throws: HostBudgetCodecError.invalidTelemetry("host.swapUsedGiB")) {
            _ = try HostBudgetCodec.decode(rawHostBudget(swapUsed: "1e308"))
        }
        #expect(throws: HostBudgetCodecError.invalidTelemetry("host.swapUsedGiB")) {
            _ = try HostBudgetCodec.decode(rawHostBudget(swapUsed: "-5e-324"))
        }
        #expect(throws: HostBudgetCodecError.invalidTelemetry("gatewaySessions.idleSessions")) {
            _ = try HostBudgetCodec.decode(rawHostBudget(
                gateway: #"{"name":"dc-all-gateway","activeSessions":5,"maxSessions":20,"idleSessions":6,"recent503Count":0}"#
            ))
        }
    }

    @Test("Fixed regression corpus: All Quota and HostBudget presentation formatters are nontrapping on 1e30..1e308, NaN, ±Inf, -0, and extreme Dates")
    func presentationFormattersNontrappingCorpus() {
        let anchor = Date(timeIntervalSince1970: 1_800_000_000)

        for v in Self.extremeDoublesCorpus {
            let pct = QuotaFormat.percent(v)
            let pctNum = QuotaFormat.percentNumber(v)
            let dur = QuotaFormat.duration(v)
            let usd = UsageCost.formatUSD(v)
            let wholeUSD = UsageCost.formatWholeUSD(v)
            #expect(!pct.isEmpty && !pct.lowercased().contains("nan") && !pct.lowercased().contains("inf"))
            #expect((0...100).contains(pctNum))
            #expect(!dur.isEmpty && !dur.lowercased().contains("nan") && !dur.lowercased().contains("inf"))
            #expect(!usd.isEmpty && !usd.lowercased().contains("nan") && !usd.lowercased().contains("inf"))
            #expect(!wholeUSD.isEmpty && !wholeUSD.lowercased().contains("nan") && !wholeUSD.lowercased().contains("inf"))
        }

        for epoch in Self.extremeEpochsCorpus {
            let d = Date(timeIntervalSince1970: epoch)
            let age = QuotaFormat.age(d, now: anchor)
            #expect(!age.isEmpty && !age.lowercased().contains("nan") && !age.lowercased().contains("inf"))
            _ = CompactCountdown.text(to: d, now: anchor)

            let banked = BankedReset(provider: "Codex", count: 2, date: d, includesTime: true, timeZone: .gmt)
            _ = banked.countdown(at: anchor)
            _ = banked.readiness(at: anchor)
            _ = banked.useTiming(at: anchor)
            _ = RefillAlertDedupeLedger.cycleKey(providerKey: "codex", windowID: "week", kind: .beforeRefill, resetsAt: d)

            var w = QuotaWindow(id: "w", label: "Week", shortLabel: "w", period: .week, usedPercent: 45, resetsAt: d)
            w.usedPercent = 1e308
            let p = ProviderQuota(
                id: .claude,
                name: "Claude",
                kind: .cli,
                status: .ok,
                windows: [w],
                measuredAt: d,
                bankedResets: [d],
                subscriptionRenewalAt: d,
                promoExpiresAt: d
            )
            _ = QuotaFormat.reset(w, now: anchor)
            _ = QuotaFormat.accessibility(p, w, freshness: .stale, now: anchor)
            _ = BankedReset.reported(by: [p])
            let reading = ProviderReading(quota: p, source: SourceDevice(id: "m1", name: "Mac"), generatedAt: d, origin: .collector)
            _ = AmbientIntelligence.availableNow(readings: [reading], now: anchor)
            _ = AmbientIntelligence.lifecycleEvents(readings: [reading], banked: [banked], now: anchor)
            _ = AmbientIntelligence.fleetHealth(readings: [reading], now: anchor)
        }
    }

    // MARK: - Seeded Property-Based Fuzzing

    @Test("Seeded property test: QuotaCodec valid domain round-trips, canonical idempotence, and adversarial JSON/truncation safety")
    func seededQuotaCodecFuzzing() throws {
        let seed = FuzzSeedConfig.activeSeed
        var rng = SplitMix64(seed: seed)

        let origins: [DataOrigin] = [.collector, .sample, .fixture]
        let kinds: [ProviderKind] = [.cli, .web, .shared]
        let statuses: [ProviderStatus] = [.ok, .missing, .untrusted, .signedOut, .failed, .expired, .disabled]
        let periods: [WindowPeriod] = [.fiveHour, .day, .week, .month, .credit, .other]
        let providerIDs: [ProviderID] = ProviderID.knownOrder

        func randomWholeSecondDate(_ rng: inout SplitMix64) -> Date {
            // Bias toward edge epochs (0001, 1970, 2026 clock skew, 9999) + uniform coverage.
            let mode = rng.nextInt(in: 0...5)
            switch mode {
            case 0: return Date(timeIntervalSince1970: QuotaContract.minEpochSeconds)
            case 1: return Date(timeIntervalSince1970: HostBudgetContract.maxEpochSeconds)
            case 2: return Date(timeIntervalSince1970: 0)
            case 3: return Date(timeIntervalSince1970: Double(rng.nextInt(in: 1_799_990_000...1_800_010_000)))
            default:
                let lo = Int(QuotaContract.minEpochSeconds)
                let hi = Int(HostBudgetContract.maxEpochSeconds)
                return Date(timeIntervalSince1970: Double(rng.nextInt(in: lo...hi)))
            }
        }

        func randomValidPercent(_ rng: inout SplitMix64) -> Double? {
            switch rng.nextInt(in: 0...6) {
            case 0: return nil
            case 1: return 0.0
            case 2: return 100.0
            case 3: return 99.6
            case 4: return Double.leastNormalMagnitude
            default: return (rng.nextDouble(in: 0...100) * 100).rounded() / 100
            }
        }

        let validIterations = 250
        var encodedSamples: [Data] = []
        encodedSamples.reserveCapacity(validIterations)

        for iter in 0..<validIterations {
            let providerCount = rng.nextInt(in: 0...5)
            var providers: [ProviderQuota] = []
            for pIdx in 0..<providerCount {
                let pid = rng.choose(from: providerIDs)
                let winCount = rng.nextInt(in: 0...3)
                var windows: [QuotaWindow] = []
                for wIdx in 0..<winCount {
                    windows.append(QuotaWindow(
                        id: "w-\(pIdx)-\(wIdx)",
                        label: "Window \(wIdx)",
                        shortLabel: wIdx == 0 ? "5h" : "w",
                        period: rng.choose(from: periods),
                        usedPercent: randomValidPercent(&rng),
                        resetsAt: rng.nextBool() ? randomWholeSecondDate(&rng) : nil,
                        resetIsDateOnly: rng.nextBool()
                    ))
                }
                let balCount = rng.nextInt(in: 0...2)
                var balances: [QuotaBalance] = []
                for bIdx in 0..<balCount {
                    balances.append(QuotaBalance(
                        label: "Bal \(bIdx)",
                        value: "$\(rng.nextInt(in: 0...500))",
                        usedPercent: randomValidPercent(&rng),
                        footnote: rng.nextBool() ? "note-\(bIdx)" : nil
                    ))
                }
                let bankedCount = rng.nextInt(in: 0...2)
                let banked: [Date]? = rng.nextBool()
                    ? (0..<bankedCount).map { _ in randomWholeSecondDate(&rng) }
                    : nil

                providers.append(ProviderQuota(
                    id: pid,
                    name: "Provider \(pIdx)",
                    product: rng.nextBool() ? "Product \(pIdx)" : nil,
                    kind: rng.choose(from: kinds),
                    status: rng.choose(from: statuses),
                    plan: rng.nextBool() ? "Pro" : nil,
                    headlineWindowID: windows.first?.id,
                    windows: windows,
                    balances: balances,
                    notes: rng.nextBool() ? ["note"] : [],
                    measuredAt: rng.nextBool() ? randomWholeSecondDate(&rng) : nil,
                    issue: rng.nextBool() ? "rate limited" : nil,
                    isCarriedOver: rng.nextBool(),
                    sharedWith: rng.nextBool() ? .claude : nil,
                    billingPoolID: rng.nextBool() ? "pool-\(pIdx)" : nil,
                    bankedResets: banked,
                    subscriptionRenewalAt: rng.nextBool() ? randomWholeSecondDate(&rng) : nil,
                    promoExpiresAt: rng.nextBool() ? randomWholeSecondDate(&rng) : nil
                ))
            }

            let env = QuotaEnvelope(
                origin: rng.choose(from: origins),
                generatedAt: randomWholeSecondDate(&rng),
                source: SourceDevice(id: "src-\(iter)", name: "Mac-\(iter)", appVersion: "1.1.0"),
                providers: providers,
                additionalAccounts: nil,
                accountScoped: rng.nextBool() ? true : nil
            )

            let data = try QuotaCodec.encode(env)
            encodedSamples.append(data)
            let decoded = try QuotaCodec.decode(data)
            #expect(
                decoded == env,
                "QuotaCodec round-trip mismatch (reproduce with LIMITBAR_FUZZ_SEED=\(FuzzSeedConfig.hex(seed)), iter=\(iter))"
            )
            let reencoded = try QuotaCodec.encode(decoded)
            #expect(
                reencoded == data,
                "QuotaCodec canonical re-encode mismatch (reproduce with LIMITBAR_FUZZ_SEED=\(FuzzSeedConfig.hex(seed)), iter=\(iter))"
            )

            // Exercise presentation helpers on every generated reading across skewed/stale clocks.
            let checkNow = Date(timeIntervalSince1970: 1_800_000_000)
            for pq in decoded.providers {
                let f = FreshnessPolicy.standard.evaluate(pq, generatedAt: decoded.generatedAt, now: checkNow)
                let statusText = QuotaFormat.status(pq)
                #expect(!statusText.isEmpty)
                for w in pq.windows {
                    let acc = QuotaFormat.accessibility(pq, w, freshness: f, now: checkNow)
                    #expect(!acc.isEmpty && !acc.lowercased().contains("nan"))
                    _ = QuotaFormat.reset(w, now: checkNow)
                }
            }
        }

        // Adversarial byte-truncation & token-injection mutations on encoded QuotaEnvelopes:
        // must either decode cleanly (if mutation remained valid) or throw a typed `QuotaCodecError`, NEVER crash.
        let injections = [
            "NaN", "Infinity", "-Infinity", "99999999999999999999999999999999",
            "\"10000-01-01T00:00:00Z\"", "\"2026-12-30T00:00:00Zextra\"", "null", "[]", "{}"
        ]
        for iter in 0..<350 {
            var mutated = rng.choose(from: encodedSamples)
            switch rng.nextInt(in: 0...3) {
            case 0:
                // Random prefix truncation (truncated JSON / missing fields)
                let cut = rng.nextInt(in: 0...max(0, mutated.count - 1))
                mutated = mutated.prefix(cut)
            case 1:
                // Random single-byte corruption
                if !mutated.isEmpty {
                    let idx = rng.nextInt(in: 0...(mutated.count - 1))
                    mutated[idx] ^= UInt8(truncatingIfNeeded: rng.nextInt(in: 1...255))
                }
            case 2:
                // Splice adversarial token at random offset
                let tok = Data(rng.choose(from: injections).utf8)
                let pos = mutated.isEmpty ? 0 : rng.nextInt(in: 0...(mutated.count - 1))
                mutated.replaceSubrange(pos..<min(mutated.count, pos + min(tok.count, 6)), with: tok)
            default:
                // Random garbage bytes
                let len = rng.nextInt(in: 0...256)
                mutated = Data((0..<len).map { _ in UInt8(truncatingIfNeeded: rng.nextUInt64()) })
            }

            do {
                let maybeEnv = try QuotaCodec.decode(mutated)
                // Any payload accepted by decode MUST re-encode cleanly without trapping.
                _ = try QuotaCodec.encode(maybeEnv)
            } catch let err as QuotaCodecError {
                #expect(!err.description.isEmpty, "seed=\(FuzzSeedConfig.hex(seed)) iter=\(iter)")
            } catch {
                Issue.record("Unexpected non-QuotaCodecError \(error) (LIMITBAR_FUZZ_SEED=\(FuzzSeedConfig.hex(seed)), iter=\(iter))")
            }
        }
    }

    @Test("Seeded property test: HostBudgetCodec valid domain round-trips, gateway saturation states, and adversarial fuzzing")
    func seededHostBudgetCodecAndPresentationFuzzing() throws {
        let seed = FuzzSeedConfig.activeSeed ^ 0xA5A5_5A5A_F0F0_0F0F
        var rng = SplitMix64(seed: seed)

        let tiers: [HostBudgetTier] = [.normal, .pressured, .held]
        let scratches: [HostBudgetScratchTarget] = [.seagate, .internal]
        let backendStates: [HostBudgetMCPBackendState] = [.active, .hibernated, .pinnedBrowser, .stopped]

        func randomValidEpoch(_ rng: inout SplitMix64) -> Date {
            switch rng.nextInt(in: 0...4) {
            case 0: return Date(timeIntervalSince1970: HostBudgetContract.minEpochSeconds)
            case 1: return Date(timeIntervalSince1970: HostBudgetContract.maxEpochSeconds)
            case 2: return Date(timeIntervalSince1970: Double(rng.nextInt(in: 1_799_998_000...1_800_002_000)))
            default:
                let lo = Int(HostBudgetContract.minEpochSeconds)
                let hi = Int(HostBudgetContract.maxEpochSeconds)
                return Date(timeIntervalSince1970: Double(rng.nextInt(in: lo...hi)))
            }
        }

        func randomBoundedMetric(_ rng: inout SplitMix64, max upper: Double) -> Double {
            switch rng.nextInt(in: 0...6) {
            case 0: return 0.0
            case 1: return -0.0
            case 2: return Double.leastNonzeroMagnitude
            case 3: return Double.leastNormalMagnitude
            case 4: return upper
            default: return (rng.nextDouble(in: 0...min(upper, 2_000)) * 100).rounded() / 100
            }
        }

        var encodedSamples: [Data] = []
        let validIterations = 250

        for iter in 0..<validIterations {
            let pool: HostBudgetMCPPool? = rng.nextBool() ? {
                let backendCount = rng.nextInt(in: 0...4)
                var backends: [HostBudgetMCPBackend] = []
                for b in 0..<backendCount {
                    let st = rng.choose(from: backendStates)
                    backends.append(HostBudgetMCPBackend(
                        name: "backend-\(b)",
                        kind: st == .pinnedBrowser ? "browser" : "replayable",
                        state: st,
                        physFootprintMiB: randomBoundedMetric(&rng, max: HostBudgetContract.maxMemoryMiB),
                        openBrowserPages: st == .pinnedBrowser ? rng.nextInt(in: 0...12) : 0
                    ))
                }
                let total = max(backendCount, rng.nextInt(in: 0...6))
                let active = rng.nextInt(in: 0...total)
                let hib = total - active
                return HostBudgetMCPPool(
                    totalBackends: total,
                    activeBackends: active,
                    hibernatedBackends: hib,
                    pinnedBrowserBackends: rng.nextInt(in: 0...max(1, active)),
                    openBrowserPages: rng.nextInt(in: 0...10),
                    poolFootprintMiB: randomBoundedMetric(&rng, max: HostBudgetContract.maxMemoryMiB),
                    savedMiB: randomBoundedMetric(&rng, max: HostBudgetContract.maxMemoryMiB),
                    backends: backends
                )
            }() : nil

            let gateway: HostBudgetGatewaySessions? = rng.nextBool() ? {
                let cap = rng.nextInt(in: 1...40)
                let active = rng.nextInt(in: 0...(cap + 2))
                let idle = rng.nextInt(in: 0...active)
                return HostBudgetGatewaySessions(
                    name: "dc-all-gateway",
                    activeSessions: active,
                    maxSessions: cap,
                    idleSessions: idle,
                    sessionTimeoutSeconds: rng.nextBool() ? rng.nextInt(in: 60...3_600) : nil,
                    oldestIdleAgeSeconds: rng.nextBool() ? rng.nextInt(in: 0...3_600) : nil,
                    recent503Count: active >= cap ? rng.nextInt(in: 0...25) : 0,
                    last503At: (active >= cap && rng.nextBool()) ? randomValidEpoch(&rng) : nil
                )
            }() : nil

            let snap = HostBudgetSnapshot(
                generatedAt: randomValidEpoch(&rng),
                tier: rng.choose(from: tiers),
                reason: "fuzz_\(iter)",
                builds: HostBudgetBuilds(
                    activeSlots: rng.nextInt(in: 0...4),
                    allowedSlots: rng.nextInt(in: 0...4),
                    activeTargets: rng.nextInt(in: 0...8),
                    compilerJobs: rng.nextInt(in: 0...8),
                    scratchTarget: rng.choose(from: scratches)
                ),
                host: HostBudgetHost(
                    internalFreeGiB: randomBoundedMetric(&rng, max: HostBudgetContract.maxStorageGiB),
                    seagateMounted: rng.nextBool(),
                    seagateFreeGiB: randomBoundedMetric(&rng, max: HostBudgetContract.maxStorageGiB),
                    swapUsedGiB: randomBoundedMetric(&rng, max: HostBudgetContract.maxStorageGiB),
                    swapTotalGiB: randomBoundedMetric(&rng, max: HostBudgetContract.maxStorageGiB),
                    load1: randomBoundedMetric(&rng, max: HostBudgetContract.maxLoadAverage),
                    ncpu: rng.nextInt(in: 1...64)
                ),
                mcpPool: pool,
                gatewaySessions: gateway
            )

            let data = try HostBudgetCodec.encode(snap)
            encodedSamples.append(data)
            let decoded = try HostBudgetCodec.decode(data)
            #expect(
                decoded == snap,
                "HostBudgetCodec round-trip mismatch (LIMITBAR_FUZZ_SEED=\(FuzzSeedConfig.hex(seed)), iter=\(iter))"
            )
            #expect(decoded.host.swapUsedGiB.sign == .plus)
            #expect(try HostBudgetCodec.encode(decoded) == data)

            // Verify all presentation labels are finite, non-empty, and free of "-0.0" / "nan" / "inf".
            let refNow = Date(timeIntervalSince1970: 1_800_000_000)
            let labels = [
                decoded.traySlotLabel,
                decoded.headerBadgeLabel,
                decoded.slotsDetailLabel,
                decoded.storageSubtitleLabel,
                decoded.swapSummaryLabel,
                decoded.pressureSummaryLabel,
                decoded.freshnessLabel(now: refNow),
                decoded.accessibilitySummary(now: refNow),
                decoded.mcpHeadlineLabel ?? "none",
                decoded.gatewayHeadlineLabel ?? "none",
            ]
            for label in labels {
                let lower = label.lowercased()
                #expect(
                    !label.isEmpty && !lower.contains("nan") && !lower.contains("inf") && !lower.contains("-0.0"),
                    "Bad label '\(label)' (LIMITBAR_FUZZ_SEED=\(FuzzSeedConfig.hex(seed)), iter=\(iter))"
                )
            }
        }

        // Adversarial JSON corruption & byte truncation on HostBudgetCodec.decode
        let badTokens = ["1e308", "-1e308", "NaN", "Infinity", "-1", "999999999999999999999999999", "\"10000-01-01T00:00:00Z\""]
        for iter in 0..<350 {
            var mutated = rng.choose(from: encodedSamples)
            switch rng.nextInt(in: 0...2) {
            case 0:
                let cut = rng.nextInt(in: 0...max(0, mutated.count - 1))
                mutated = mutated.prefix(cut)
            case 1:
                if !mutated.isEmpty {
                    let idx = rng.nextInt(in: 0...(mutated.count - 1))
                    mutated[idx] ^= UInt8(truncatingIfNeeded: rng.nextInt(in: 1...255))
                }
            default:
                let tok = Data(rng.choose(from: badTokens).utf8)
                let pos = mutated.isEmpty ? 0 : rng.nextInt(in: 0...(mutated.count - 1))
                mutated.replaceSubrange(pos..<min(mutated.count, pos + min(tok.count, 5)), with: tok)
            }

            do {
                let maybeSnap = try HostBudgetCodec.decode(mutated)
                _ = try HostBudgetCodec.encode(maybeSnap)
            } catch let err as HostBudgetCodecError {
                #expect(!err.description.isEmpty, "seed=\(FuzzSeedConfig.hex(seed)) iter=\(iter)")
            } catch {
                Issue.record("Unexpected non-HostBudgetCodecError \(error) (LIMITBAR_FUZZ_SEED=\(FuzzSeedConfig.hex(seed)), iter=\(iter))")
            }
        }

        // Arbitrary unvalidated in-memory extreme struct fuzzing (including Int.min / Int.max / NaN / ±1e308):
        // presentation getters & policy evaluation must NEVER trap.
        let extremeInts = [Int.min, -1_000_000, -1, 0, 1, 20, 1_000_000, Int.max]
        for iter in 0..<250 {
            var rawSnap = HostBudgetSnapshot(
                generatedAt: Date(timeIntervalSince1970: rng.choose(from: Self.extremeEpochsCorpus)),
                tier: rng.choose(from: tiers),
                reason: "raw_\(iter)",
                builds: HostBudgetBuilds(
                    activeSlots: rng.choose(from: extremeInts),
                    allowedSlots: rng.choose(from: extremeInts),
                    activeTargets: rng.choose(from: extremeInts),
                    compilerJobs: rng.choose(from: extremeInts),
                    scratchTarget: rng.choose(from: scratches)
                ),
                host: HostBudgetHost(
                    internalFreeGiB: rng.choose(from: Self.extremeDoublesCorpus),
                    seagateMounted: rng.nextBool(),
                    seagateFreeGiB: rng.choose(from: Self.extremeDoublesCorpus),
                    swapUsedGiB: rng.choose(from: Self.extremeDoublesCorpus),
                    swapTotalGiB: rng.choose(from: Self.extremeDoublesCorpus),
                    load1: rng.choose(from: Self.extremeDoublesCorpus),
                    ncpu: rng.choose(from: extremeInts)
                ),
                mcpPool: HostBudgetMCPPool(
                    totalBackends: rng.choose(from: extremeInts),
                    activeBackends: rng.choose(from: extremeInts),
                    hibernatedBackends: rng.choose(from: extremeInts),
                    pinnedBrowserBackends: rng.choose(from: extremeInts),
                    openBrowserPages: rng.choose(from: extremeInts),
                    poolFootprintMiB: rng.choose(from: Self.extremeDoublesCorpus),
                    savedMiB: rng.choose(from: Self.extremeDoublesCorpus)
                ),
                gatewaySessions: HostBudgetGatewaySessions(
                    name: rng.nextBool() ? "" : "dc-all-gateway",
                    activeSessions: rng.choose(from: extremeInts),
                    maxSessions: rng.choose(from: extremeInts),
                    idleSessions: rng.choose(from: extremeInts),
                    sessionTimeoutSeconds: rng.nextBool() ? rng.choose(from: extremeInts) : nil,
                    oldestIdleAgeSeconds: rng.nextBool() ? rng.choose(from: extremeInts) : nil,
                    recent503Count: rng.choose(from: extremeInts),
                    last503At: Date(timeIntervalSince1970: rng.choose(from: Self.extremeEpochsCorpus))
                )
            )
            // Bypass `init` clamping via direct field mutation as well:
            rawSnap.builds.activeSlots = rng.choose(from: extremeInts)
            rawSnap.builds.allowedSlots = rng.choose(from: extremeInts)
            rawSnap.host.swapUsedGiB = rng.choose(from: Self.extremeDoublesCorpus)

            let refNow = Date(timeIntervalSince1970: rng.choose(from: Self.extremeEpochsCorpus))
            _ = rawSnap.isFutureSkewed(now: refNow)
            _ = rawSnap.isStale(now: refNow)
            _ = rawSnap.freshnessLabel(now: refNow)
            _ = rawSnap.traySlotLabel
            _ = rawSnap.slotsDetailLabel
            _ = rawSnap.storageSubtitleLabel
            _ = rawSnap.swapSummaryLabel
            _ = rawSnap.mcpHeadlineLabel
            _ = rawSnap.gatewayHeadlineLabel
            _ = rawSnap.gatewaySessions?.estimatedNextExpirySeconds
            _ = rawSnap.accessibilitySummary(now: refNow)
            _ = HostBudgetPolicy.evaluate(
                internalFreeGiB: rawSnap.host.internalFreeGiB,
                seagateMounted: rawSnap.host.seagateMounted,
                seagateFreeGiB: rawSnap.host.seagateFreeGiB,
                swapUsedGiB: rawSnap.host.swapUsedGiB,
                load1: rawSnap.host.load1,
                ncpu: rawSnap.host.ncpu
            )
        }
    }
}
