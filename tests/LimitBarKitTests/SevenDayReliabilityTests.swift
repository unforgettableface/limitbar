import Foundation
import Testing
import LimitBarKit

@Suite("Seven-day & accelerated sync reliability")
struct SevenDayReliabilityTests {
    private let epoch = Date(timeIntervalSince1970: 1_796_745_600) // 2026-12-08 16:00:00 UTC
    private let policy = FreshnessPolicy.standard

    private func makeSource(id: String = "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE", name: String = "Test Mac") -> SourceDevice {
        SourceDevice(id: id, name: name, appVersion: "24")
    }

    private func makeQuota(_ id: ProviderID, used: Double? = 42, measuredAt: Date, resetIn: TimeInterval = 5 * 3600,
                           status: ProviderStatus = .ok, carried: Bool = false) -> ProviderQuota {
        let windows: [QuotaWindow] = (status == .ok || status == .expired) ? [
            QuotaWindow(id: "5-hour", label: "5-hour", shortLabel: "5h", period: .fiveHour,
                        usedPercent: used, resetsAt: measuredAt.addingTimeInterval(resetIn)),
            QuotaWindow(id: "week", label: "Week", shortLabel: "w", period: .week,
                        usedPercent: used.map { min(100, $0 / 2) }, resetsAt: measuredAt.addingTimeInterval(5 * 86_400)),
        ] : []
        return ProviderQuota(id: id, name: id.rawValue.capitalized, kind: id == .muse || id == .devin ? .web : .cli,
                             status: status, plan: "Pro", headlineWindowID: "5-hour", windows: windows,
                             measuredAt: measuredAt, isCarriedOver: carried)
    }

    private func makeBaselineProviders(at t: Date) -> [ProviderID: ProviderQuota] {
        [
            .claude: makeQuota(.claude, used: 35, measuredAt: t),
            .codex: makeQuota(.codex, used: 22, measuredAt: t),
            .muse: makeQuota(.muse, used: 50, measuredAt: t),
        ]
    }

    // MARK: 1. Timestamp advancement & heartbeat

    @Test func timestampAdvancementAndHeartbeatStayHealthy() {
        var clock = VirtualClock(start: epoch)
        var collector = SimulatedMacCollector(source: makeSource(), providers: makeBaselineProviders(at: clock.now))
        var cloud = SimulatedCloudKitZone(deployedSchemas: [.development])
        var agent = SimulatedMacSyncAgent(environment: .development)
        var phone = SimulatedPhoneCompanion(environment: .development)

        collector.writeOutbox(at: clock.now)
        agent.tick(outbox: collector.outbox, cloud: &cloud, at: clock.now)
        phone.sync(from: &cloud, at: clock.now)

        let firstGen = phone.snapshot.latestGeneratedAt
        #expect(phone.diagnose(at: clock.now).verdict == .healthy)
        #expect(phone.snapshot.reading(.claude)?.freshness(now: clock.now) == .fresh)

        // Advance 25 minutes: collector heartbeats at 10m & 20m, advancing generatedAt even without new usage %
        for _ in 0..<25 {
            clock.advance(by: 60)
            collector.tick(at: clock.now)
            agent.tick(outbox: collector.outbox, cloud: &cloud, at: clock.now)
        }
        phone.sync(from: &cloud, at: clock.now)
        let secondGen = phone.snapshot.latestGeneratedAt
        #expect(secondGen != nil && firstGen != nil && secondGen! > firstGen!)
        #expect(phone.diagnose(at: clock.now).verdict == .healthy)
        #expect(phone.snapshot.reading(.claude)?.freshness(now: clock.now) == .fresh)
        #expect(QuotaFormat.age(epoch, now: clock.now) == "25 min ago")
    }

    // MARK: 2. Provider-specific age, carry-over, expired session & unavailable provider

    @Test func providerSpecificAgeCarryOverAndUnavailableDistinction() {
        var clock = VirtualClock(start: epoch)
        var collector = SimulatedMacCollector(source: makeSource(), providers: makeBaselineProviders(at: clock.now))
        var cloud = SimulatedCloudKitZone(deployedSchemas: [.development])
        var agent = SimulatedMacSyncAgent(environment: .development)
        var phone = SimulatedPhoneCompanion(environment: .development)

        collector.writeOutbox(at: clock.now)
        agent.tick(outbox: collector.outbox, cloud: &cloud, at: clock.now)
        phone.sync(from: &cloud, at: clock.now)

        // Muse fails refresh and carries over at +5m: never fresh even though reading is 5m old.
        clock.advance(by: 5 * 60)
        collector.carryOver(.muse, at: clock.now)
        agent.tick(outbox: collector.outbox, cloud: &cloud, at: clock.now)
        phone.sync(from: &cloud, at: clock.now)
        #expect(phone.snapshot.reading(.muse)?.freshness(now: clock.now) == .aging)
        #expect(phone.snapshot.reading(.claude)?.freshness(now: clock.now) == .fresh)

        // Grok is signed out (no reading): collector active, verdict = unavailableProvider.
        clock.advance(by: 5 * 60)
        collector.recordReading(makeQuota(.grok, used: nil, measuredAt: clock.now, status: .signedOut), at: clock.now)
        agent.tick(outbox: collector.outbox, cloud: &cloud, at: clock.now)
        phone.sync(from: &cloud, at: clock.now)
        #expect(phone.snapshot.reading(.grok)?.freshness(now: clock.now) == .unavailable)
        #expect(phone.diagnose(at: clock.now).verdict == .unavailableProvider)

        // Advance 3h 10m while Claude keeps refreshing and Muse stays carried over from T=0:
        // Claude is Live, Muse becomes .stale, verdict escalates to .staleRecord with .unavailableProvider secondary.
        for _ in 0..<19 {
            clock.advance(by: 10 * 60)
            collector.recordReading(makeQuota(.claude, used: 48, measuredAt: clock.now), at: clock.now)
            collector.recordReading(makeQuota(.codex, used: 30, measuredAt: clock.now), at: clock.now)
            agent.tick(outbox: collector.outbox, cloud: &cloud, at: clock.now)
        }
        phone.sync(from: &cloud, at: clock.now)
        let diag = phone.diagnose(at: clock.now)
        #expect(phone.snapshot.reading(.claude)?.freshness(now: clock.now) == .fresh)
        #expect(phone.snapshot.reading(.muse)?.freshness(now: clock.now) == .stale)
        #expect(diag.verdict == .staleRecord)
        #expect(diag.secondaryVerdicts.contains(.unavailableProvider))

        // Devin session expires immediately → .stale even when just observed.
        clock.advance(by: 60)
        collector.recordReading(makeQuota(.devin, used: 64, measuredAt: clock.now, status: .expired), at: clock.now)
        agent.tick(outbox: collector.outbox, cloud: &cloud, at: clock.now)
        phone.sync(from: &cloud, at: clock.now)
        #expect(phone.snapshot.reading(.devin)?.freshness(now: clock.now) == .stale)
    }

    // MARK: 3. Collector exit & restart

    @Test func collectorExitTriggersInactiveCollectorAndRestartHeals() {
        var clock = VirtualClock(start: epoch)
        var collector = SimulatedMacCollector(source: makeSource(), providers: makeBaselineProviders(at: clock.now))
        var cloud = SimulatedCloudKitZone(deployedSchemas: [.development])
        var agent = SimulatedMacSyncAgent(environment: .development)
        var phone = SimulatedPhoneCompanion(environment: .development)

        collector.writeOutbox(at: clock.now)
        agent.tick(outbox: collector.outbox, cloud: &cloud, at: clock.now)
        phone.sync(from: &cloud, at: clock.now)
        #expect(phone.diagnose(at: clock.now).verdict == .healthy)

        // Collector exits for 50 minutes (> macSilentAfter = 45m).
        collector.isRunning = false
        clock.advance(by: 50 * 60)
        phone.sync(from: &cloud, at: clock.now)

        let phoneDiag = phone.diagnose(at: clock.now)
        let macDiag = agent.diagnose(outbox: collector.outbox, at: clock.now)
        #expect(phoneDiag.verdict == .inactiveCollector)
        #expect(macDiag.verdict == .inactiveCollector)
        #expect(phone.snapshot.readings.allSatisfy { $0.freshness(now: clock.now) != .fresh })

        // Collector restarts and refreshes providers → both sides recover to healthy.
        collector.isRunning = true
        collector.recordReading(makeQuota(.claude, used: 55, measuredAt: clock.now), at: clock.now)
        collector.recordReading(makeQuota(.codex, used: 28, measuredAt: clock.now), at: clock.now)
        collector.recordReading(makeQuota(.muse, used: 52, measuredAt: clock.now), at: clock.now)
        agent.tick(outbox: collector.outbox, cloud: &cloud, at: clock.now)
        phone.sync(from: &cloud, at: clock.now)

        #expect(phone.diagnose(at: clock.now).verdict == .healthy)
        #expect(agent.diagnose(outbox: collector.outbox, at: clock.now).verdict == .healthy)
        #expect(phone.snapshot.reading(.claude)?.freshness(now: clock.now) == .fresh)
    }

    // MARK: 4. Sleep/wake backoff reset & stuck publish exit

    @Test func sleepWakeResetsBackoffAndStuckPublishExitsForRestart() {
        var clock = VirtualClock(start: epoch)
        var collector = SimulatedMacCollector(source: makeSource(), providers: makeBaselineProviders(at: clock.now))
        var cloud = SimulatedCloudKitZone(deployedSchemas: [.development])
        var agent = SimulatedMacSyncAgent(environment: .development)

        collector.writeOutbox(at: clock.now)
        agent.isOnline = false
        // Accumulate 4 failures before sleep so backoff climbs to 480s (8 min).
        for _ in 0..<4 {
            agent.tick(outbox: collector.outbox, cloud: &cloud, at: clock.now)
            clock.advance(by: 600)
        }
        #expect(agent.policy.consecutiveFailures == 4)
        #expect(agent.policy.notBefore > clock.now.addingTimeInterval(-600))

        // Put Mac to sleep for 8 hours, then wake with network restored.
        collector.isAsleep = true
        clock.advance(by: 8 * 3600)
        collector.isAsleep = false
        agent.isOnline = true
        agent.handleWake(at: clock.now)
        #expect(agent.policy.consecutiveFailures == 0)
        #expect(agent.policy.notBefore == .distantPast)

        collector.recordReading(makeQuota(.claude, used: 12, measuredAt: clock.now), at: clock.now)
        agent.tick(outbox: collector.outbox, cloud: &cloud, at: clock.now)
        #expect(agent.publishCount == 1)
        // Codex and Muse are still 8h old from before sleep → staleRecord until refreshed.
        #expect(agent.diagnose(outbox: collector.outbox, at: clock.now).verdict == .staleRecord)
        clock.advance(by: 30)
        collector.recordReading(makeQuota(.codex, used: 15, measuredAt: clock.now), at: clock.now)
        collector.recordReading(makeQuota(.muse, used: 20, measuredAt: clock.now), at: clock.now)
        agent.tick(outbox: collector.outbox, cloud: &cloud, at: clock.now)
        #expect(agent.diagnose(outbox: collector.outbox, at: clock.now).verdict == .healthy)

        // Verify genuinely hung CloudKit call (> 5 min while awake) triggers exitStuck.
        var stuckPolicy = SyncPublishPolicy()
        stuckPolicy.beginPublish(at: clock.now)
        // Sleep rebase prevents false stuck exit:
        clock.advance(by: 20 * 60)
        stuckPolicy.handleWake(at: clock.now)
        #expect(stuckPolicy.evaluateTick(now: clock.now, outbox: collector.outbox) == .skip)
        // Awake hang > 5m triggers .exitStuck:
        clock.advance(by: 5 * 60 + 5)
        #expect(stuckPolicy.evaluateTick(now: clock.now, outbox: collector.outbox) == .exitStuck)
    }

    // MARK: 5. Offline & upload pending

    @Test func offlineMacAndOfflinePhoneReportUploadPendingUntilRecovery() {
        var clock = VirtualClock(start: epoch)
        var collector = SimulatedMacCollector(source: makeSource(), providers: makeBaselineProviders(at: clock.now))
        var cloud = SimulatedCloudKitZone(deployedSchemas: [.development])
        var agent = SimulatedMacSyncAgent(environment: .development)
        var phone = SimulatedPhoneCompanion(environment: .development)

        // Initial healthy publish.
        collector.writeOutbox(at: clock.now)
        agent.tick(outbox: collector.outbox, cloud: &cloud, at: clock.now)
        phone.sync(from: &cloud, at: clock.now)

        // Mac goes offline and collector writes a newer reading → Mac sees uploadPending.
        clock.advance(by: 5 * 60)
        agent.isOnline = false
        collector.recordReading(makeQuota(.claude, used: 66, measuredAt: clock.now), at: clock.now)
        agent.tick(outbox: collector.outbox, cloud: &cloud, at: clock.now)
        let macDiag = agent.diagnose(outbox: collector.outbox, at: clock.now)
        #expect(macDiag.verdict == .uploadPending)
        #expect(macDiag.uploadPending == true)

        // Phone also goes offline and tries to sync → Phone reports uploadPending while keeping prior data.
        phone.isOnline = false
        phone.sync(from: &cloud, at: clock.now)
        let phoneDiag = phone.diagnose(at: clock.now)
        #expect(phoneDiag.verdict == .uploadPending)
        #expect(phone.snapshot.reading(.claude)?.quota.headline?.usedPercent == 35)

        // Both come online after backoff elapses → pending reading uploads and reaches phone.
        clock.advance(by: 90)
        agent.isOnline = true
        phone.isOnline = true
        agent.tick(outbox: collector.outbox, cloud: &cloud, at: clock.now)
        phone.sync(from: &cloud, at: clock.now)
        #expect(phone.snapshot.reading(.claude)?.quota.headline?.usedPercent == 66)
        #expect(phone.diagnose(at: clock.now).verdict == .healthy)
        #expect(agent.diagnose(outbox: collector.outbox, at: clock.now).verdict == .healthy)
    }

    // MARK: 6. CloudKit delay, duplicates, out-of-order & expired change token

    @Test func cloudKitDelayDuplicatesOutOfOrderAndExpiredChangeToken() throws {
        var clock = VirtualClock(start: epoch)
        var collector = SimulatedMacCollector(source: makeSource(), providers: makeBaselineProviders(at: clock.now))
        var cloud = SimulatedCloudKitZone(deployedSchemas: [.development])
        var agent = SimulatedMacSyncAgent(environment: .development)
        var phone = SimulatedPhoneCompanion(environment: .development)

        // Publish E1 (35%), save raw payload for out-of-order replay later.
        collector.writeOutbox(at: clock.now)
        let e1Data = try QuotaCodec.encode(try #require(collector.outbox))
        agent.tick(outbox: collector.outbox, cloud: &cloud, at: clock.now)
        phone.sync(from: &cloud, at: clock.now)
        #expect(phone.snapshot.reading(.claude)?.quota.headline?.usedPercent == 35)

        // Publish E2 (55%) with 12-minute CloudKit delivery delay + duplicate delivery + out-of-order E1.
        clock.advance(by: 5 * 60)
        cloud.deliveryDelay = 12 * 60
        collector.recordReading(makeQuota(.claude, used: 55, measuredAt: clock.now), at: clock.now)
        agent.tick(outbox: collector.outbox, cloud: &cloud, at: clock.now)

        // At +5 min (before 12m delay), phone sees nothing new yet.
        clock.advance(by: 5 * 60)
        phone.sync(from: &cloud, at: clock.now)
        #expect(phone.snapshot.reading(.claude)?.quota.headline?.usedPercent == 35)

        // At +13 min (past 12m delay), CloudKit delivers E2 twice (duplicate).
        clock.advance(by: 8 * 60)
        cloud.duplicateNextFetch = true
        phone.sync(from: &cloud, at: clock.now)
        #expect(phone.snapshot.reading(.claude)?.quota.headline?.usedPercent == 55)
        #expect((phone.ingestCounts[.unchanged] ?? 0) >= 1)

        // Subsequent out-of-order replay of older E1 is ignored and never regresses E2.
        clock.advance(by: 60)
        cloud.forceOutOfOrderPayloads = [e1Data]
        phone.sync(from: &cloud, at: clock.now)
        #expect(phone.snapshot.reading(.claude)?.quota.headline?.usedPercent == 55)
        #expect((phone.ingestCounts[.olderIgnored] ?? 0) >= 1)

        // Expire change token on server and publish E3 (71%): phone transparently falls back to full zone read.
        cloud.deliveryDelay = 0
        clock.advance(by: 5 * 60)
        collector.recordReading(makeQuota(.claude, used: 71, measuredAt: clock.now), at: clock.now)
        agent.tick(outbox: collector.outbox, cloud: &cloud, at: clock.now)
        cloud.expireTokens()
        phone.sync(from: &cloud, at: clock.now)
        #expect(phone.snapshot.reading(.claude)?.quota.headline?.usedPercent == 71)
        #expect(phone.diagnose(at: clock.now).verdict == .healthy)
    }

    // MARK: 7. Clock skew (+2h & +5h) never shown as Live, and heals after NTP correction

    @Test func clockSkewNeverShownAsLiveAndHealsAfterNTPStepBack() {
        var clock = VirtualClock(start: epoch)
        var collector = SimulatedMacCollector(source: makeSource(), providers: makeBaselineProviders(at: clock.now))
        var cloud = SimulatedCloudKitZone(deployedSchemas: [.development])
        var agent = SimulatedMacSyncAgent(environment: .development)
        var phone = SimulatedPhoneCompanion(environment: .development)

        // Mac clock jumps +2 hours into the future and publishes.
        collector.clockOffset = 2 * 3600
        collector.recordReading(makeQuota(.claude, used: 81, measuredAt: clock.now), at: clock.now)
        agent.tick(outbox: collector.outbox, cloud: &cloud, at: clock.now)
        phone.sync(from: &cloud, at: clock.now)

        let skewedReading = phone.snapshot.reading(.claude)!
        // NEVER presented as Live (.fresh)!
        #expect(skewedReading.freshness(now: clock.now) == .aging)
        #expect(QuotaFormat.age(skewedReading.quota.measuredAt!, now: clock.now).hasPrefix("clock ahead +"))
        #expect(phone.diagnose(at: clock.now).verdict == .clockSkew)
        #expect(phone.diagnose(at: clock.now).clockSkewDetected == true)

        // Extreme +5h skew downgrades all the way to .stale (never Live).
        let extreme = makeQuota(.codex, used: 50, measuredAt: clock.now.addingTimeInterval(5 * 3600))
        #expect(policy.evaluate(extreme, generatedAt: clock.now.addingTimeInterval(5 * 3600), now: clock.now) == .stale)

        // 15 minutes later, NTP steps the Mac clock back to accurate time.
        // Both SyncPublishPolicy AND QuotaMerge must heal immediately instead of dropping sane readings for 2 hours!
        clock.advance(by: 15 * 60)
        collector.clockOffset = 0
        collector.recordReading(makeQuota(.claude, used: 84, measuredAt: clock.now), at: clock.now)
        collector.recordReading(makeQuota(.codex, used: 25, measuredAt: clock.now), at: clock.now)
        collector.recordReading(makeQuota(.muse, used: 51, measuredAt: clock.now), at: clock.now)

        #expect(agent.policy.isUploadPending(outbox: collector.outbox, now: clock.now) == true)
        agent.tick(outbox: collector.outbox, cloud: &cloud, at: clock.now)
        phone.sync(from: &cloud, at: clock.now)

        #expect(phone.snapshot.reading(.claude)?.quota.headline?.usedPercent == 84)
        #expect(phone.snapshot.reading(.claude)?.freshness(now: clock.now) == .fresh)
        #expect(phone.diagnose(at: clock.now).verdict == .healthy)
        #expect(phone.diagnose(at: clock.now).clockSkewDetected == false)
    }

    // MARK: 8. Wrong CloudKit environment (Development vs Production) & undeployed schema

    @Test func environmentMismatchAndUndeployedProductionSchemaAreDiagnosed() {
        let clock = VirtualClock(start: epoch)
        var collector = SimulatedMacCollector(source: makeSource(), providers: makeBaselineProviders(at: clock.now))
        var cloud = SimulatedCloudKitZone(deployedSchemas: [.development, .production])
        var macDev = SimulatedMacSyncAgent(environment: .development)
        var phoneProd = SimulatedPhoneCompanion(environment: .production)

        // Mac publishes to Development; TestFlight/Release iPhone reads Production → empty Production zone!
        collector.writeOutbox(at: clock.now)
        macDev.tick(outbox: collector.outbox, cloud: &cloud, at: clock.now)
        phoneProd.sync(from: &cloud, at: clock.now)

        #expect(phoneProd.snapshot.isEmpty)
        #expect(phoneProd.lastZoneNotFound == true)
        let mismatchKnown = phoneProd.diagnose(at: clock.now, expectedRemoteEnvironment: macDev.environment)
        #expect(mismatchKnown.verdict == .environmentMismatch)
        let mismatchHint = phoneProd.diagnose(at: clock.now)
        #expect(mismatchHint.secondaryVerdicts.contains(.environmentMismatch))

        // Explicit container/entitlement error from CloudKit → direct environmentMismatch verdict.
        phoneProd.injectedError = .environmentMismatch
        phoneProd.sync(from: &cloud, at: clock.now)
        #expect(phoneProd.diagnose(at: clock.now).verdict == .environmentMismatch)

        // Production schema not deployed yet → schemaOrDecodeProblem on both Mac and Phone.
        var undeployedCloud = SimulatedCloudKitZone(deployedSchemas: [.development])
        var macProd = SimulatedMacSyncAgent(environment: .production)
        macProd.tick(outbox: collector.outbox, cloud: &undeployedCloud, at: clock.now)
        #expect(macProd.diagnose(outbox: collector.outbox, at: clock.now).verdict == .schemaOrDecodeProblem)

        phoneProd.injectedError = nil
        phoneProd.sync(from: &undeployedCloud, at: clock.now)
        #expect(phoneProd.diagnose(at: clock.now).verdict == .schemaOrDecodeProblem)
    }

    // MARK: 9. Major version / decode mismatch preserves valid v1 state

    @Test func decodeAndVersionMismatchPreservesValidV1Readings() throws {
        var clock = VirtualClock(start: epoch)
        var collector = SimulatedMacCollector(source: makeSource(), providers: makeBaselineProviders(at: clock.now))
        var cloud = SimulatedCloudKitZone(deployedSchemas: [.development])
        var agent = SimulatedMacSyncAgent(environment: .development)
        var phone = SimulatedPhoneCompanion(environment: .development)

        // Valid v1 envelope arrives first.
        collector.writeOutbox(at: clock.now)
        agent.tick(outbox: collector.outbox, cloud: &cloud, at: clock.now)
        phone.sync(from: &cloud, at: clock.now)
        #expect(phone.snapshot.reading(.claude)?.quota.headline?.usedPercent == 35)

        // Inject a v2 major-version envelope from another Mac + a corrupt JSON payload.
        clock.advance(by: 60)
        var v2JSON = String(decoding: try QuotaCodec.encode(try #require(collector.outbox)), as: UTF8.self)
        v2JSON = v2JSON.replacingOccurrences(of: "\"version\":1", with: "\"version\":2")
        cloud.injectRawRecord(recordName: "source-future-mac", data: Data(v2JSON.utf8), in: .development, at: clock.now)
        cloud.injectRawRecord(recordName: "source-corrupt", data: Data("{broken".utf8), in: .development, at: clock.now)

        phone.sync(from: &cloud, at: clock.now)
        let diag = phone.diagnose(at: clock.now)
        #expect(diag.verdict == .schemaOrDecodeProblem)
        #expect(diag.rejectedRecordReasons.count == 2)
        // Prior valid v1 readings must remain intact!
        #expect(phone.snapshot.reading(.claude)?.quota.headline?.usedPercent == 35)
    }

    // MARK: 10. Redacted diagnostic receipt strips PII, paths, UUIDs, hostnames & tokens

    @Test func diagnosticReceiptRedactsAllSensitiveData() throws {
        let secretUUID = "9B1DEB4D-3B7D-4BAD-9BDD-2B0D7B3DCB6D"
        let secretName = "Example Secret Studio"
        let syntheticAPIKey = "sk-" + "liveSecretKey9876543210"
        let syntheticJWT = "eyJhbGci" + "OiJIUzI1NiJ9." + "eyJzdWIiOiIxMjM0NTY3ODkwIn0" + ".abc123def456"
        let syntheticPath = "/Users/" + "example/Library/Caches/outbox.json"
        let source = SourceDevice(id: secretUUID, name: secretName, appVersion: "24")
        let env = QuotaEnvelope(origin: .collector, generatedAt: epoch.addingTimeInterval(-60),
                                source: source, providers: [makeQuota(.claude, used: 40, measuredAt: epoch.addingTimeInterval(-60))])
        var snap = CompanionSnapshot(
            lastSyncAttempt: epoch,
            lastSyncSuccess: epoch.addingTimeInterval(-120),
            lastSyncError: "Failed for alice@example.com on alice-macbook.local reading \(syntheticPath) token \(syntheticAPIKey) Bearer \(syntheticJWT) id \(secretUUID)"
        )
        QuotaMerge.ingest(env, receivedAt: epoch.addingTimeInterval(-50), into: &snap)

        let receipt = SyncDiagnosticReceipt.diagnoseCompanion(
            snapshot: snap,
            now: epoch,
            cloudEnvironment: .development,
            appVersion: "24",
            syncErrorKind: .network,
            rejectedReasons: ["bad file \(syntheticPath) for bob@example.com"]
        )
        let json = receipt.redactedJSON()

        #expect(receipt.schema == "limitbar.diagnostic.v1")
        #expect(receipt.sources.first?.sourceHash.hasPrefix("src#") == true)
        #expect(receipt.sources.first?.sourceHash.count == 12)
        // Strict negative leak assertions:
        for forbidden in [secretUUID, secretName, "alice@example.com", "bob@example.com",
                          syntheticPath, "alice-macbook.local", syntheticAPIKey,
                          "eyJhbGci" + "OiJIUzI1NiJ9"] {
            #expect(!json.contains(forbidden), "Redacted receipt leaked: \(forbidden)")
        }
        // Round-trip decodes cleanly:
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        let decoded = try dec.decode(SyncDiagnosticReceipt.self, from: Data(json.utf8))
        #expect(decoded == receipt)
    }

    // MARK: 11. Continuous 7-day (10,080-minute) virtual-clock reliability soak test

    @Test func sevenDayContinuousVirtualClockSoakNeverReportsFalseLive() throws {
        var clock = VirtualClock(start: epoch)
        var collector = SimulatedMacCollector(source: makeSource(), providers: makeBaselineProviders(at: clock.now))
        var cloud = SimulatedCloudKitZone(deployedSchemas: [.development])
        var agent = SimulatedMacSyncAgent(environment: .development)
        var phone = SimulatedPhoneCompanion(environment: .development)

        // Prime initial healthy state at minute 0.
        collector.writeOutbox(at: clock.now)
        agent.tick(outbox: collector.outbox, cloud: &cloud, at: clock.now)
        phone.sync(from: &cloud, at: clock.now)

        var seenVerdicts: Set<SyncDiagnosticVerdict> = []
        var falseLiveViolations = 0
        var lastGoodClaudeGeneratedAt = phone.snapshot.latestGeneratedAt!

        let totalMinutes = 7 * 24 * 60 // 10,080 minutes
        for minute in 1...totalMinutes {
            clock.advance(by: 60)
            let now = clock.now

            // --- Scheduled fault timeline across 7 days ---
            switch minute {
            // Day 2: Overnight 8-hour Mac sleep (1440..1920), then wake + 30m offline outage (1921..1950)
            case 1440:
                collector.isAsleep = true
            case 1920:
                collector.isAsleep = false
                agent.handleWake(at: now)
                agent.isOnline = false
            case 1951:
                agent.isOnline = true
                agent.handleWake(at: now)

            // Day 3: Collector exits for 2h (3000..3119), restarts at 3120; Muse carries over for 4h (3200..3440)
            case 3000:
                collector.isRunning = false
            case 3120:
                collector.isRunning = true
                collector.recordReading(makeQuota(.claude, used: 40, measuredAt: now), at: now)
                collector.recordReading(makeQuota(.codex, used: 18, measuredAt: now), at: now)
                collector.recordReading(makeQuota(.muse, used: 44, measuredAt: now), at: now)
            case 3200:
                collector.carryOver(.muse, at: now)
            case 3440:
                collector.recordReading(makeQuota(.muse, used: 46, measuredAt: now), at: now)

            // Day 4: CloudKit rate limit (4500), 10m delay + duplicates (4600..4620), expired token (4700)
            case 4500:
                agent.injectedError = .rateLimited(retryAfter: 120)
            case 4503:
                agent.injectedError = nil
            case 4600:
                cloud.deliveryDelay = 10 * 60
                cloud.duplicateNextFetch = true
            case 4625:
                cloud.deliveryDelay = 0
            case 4700:
                cloud.expireTokens()

            // Day 5: +2h Mac clock jump (6000..6024), NTP steps clock back at 6025
            case 6000:
                collector.clockOffset = 2 * 3600
                collector.recordReading(makeQuota(.claude, used: 77, measuredAt: now), at: now)
            case 6025:
                collector.clockOffset = 0
                collector.recordReading(makeQuota(.claude, used: 79, measuredAt: now), at: now)
                collector.recordReading(makeQuota(.codex, used: 31, measuredAt: now), at: now)
                collector.recordReading(makeQuota(.muse, used: 49, measuredAt: now), at: now)

            // Day 6: Grok unavailable (7500..7560), corrupt v2 record (7600..7605), Devin expired (7700..7740)
            case 7500:
                collector.recordReading(makeQuota(.grok, used: nil, measuredAt: now, status: .signedOut), at: now)
            case 7560:
                collector.providers.removeValue(forKey: .grok)
                collector.writeOutbox(at: now)
            case 7600:
                cloud.injectRawRecord(recordName: "source-v2-ghost", data: Data(#"{"schema":"limitbar.quota","version":2}"#.utf8),
                                      in: .development, at: now)
            case 7606:
                // Replace the corrupt record with a fresh valid Mac publish after full fetch clears it on phone
                cloud = SimulatedCloudKitZone(deployedSchemas: [.development])
                phone.changeToken = nil
                collector.recordReading(makeQuota(.claude, used: 33, measuredAt: now), at: now)
            case 7700:
                collector.recordReading(makeQuota(.devin, used: 62, measuredAt: now, status: .expired), at: now)
            case 7740:
                collector.providers.removeValue(forKey: .devin)
                collector.writeOutbox(at: now)

            // Day 7: 3-hour flight offline on both devices (9000..9180), reconnect at 9181
            case 9000:
                agent.isOnline = false
                phone.isOnline = false
            case 9181:
                agent.isOnline = true
                phone.isOnline = true
                agent.handleWake(at: now)

            default:
                break
            }

            // Periodic normal provider polling every 15 minutes when collector is awake & running.
            let museCarryingOver = (3200..<3440).contains(minute)
            if collector.isRunning, !collector.isAsleep, minute % 15 == 0 {
                let claudePct = Double((minute / 15 * 7) % 95)
                let codexPct = Double((minute / 15 * 5) % 85)
                collector.recordReading(makeQuota(.claude, used: claudePct, measuredAt: now), at: now)
                collector.recordReading(makeQuota(.codex, used: codexPct, measuredAt: now), at: now)
                if !museCarryingOver {
                    collector.recordReading(makeQuota(.muse, used: Double((minute / 15 * 3) % 80), measuredAt: now), at: now)
                }
            } else {
                collector.tick(at: now)
            }

            agent.tick(outbox: collector.outbox, cloud: &cloud, at: now)

            // Phone syncs every 5 minutes (foreground/background cadence).
            if minute % 5 == 0 {
                phone.sync(from: &cloud, at: now)
            }

            let phoneDiag = phone.diagnose(at: now)
            let macDiag = agent.diagnose(outbox: collector.outbox, at: now)
            seenVerdicts.insert(phoneDiag.verdict)
            seenVerdicts.insert(macDiag.verdict)

            // --- Strict per-minute safety invariant: ZERO false "Live" readings across all 10,080 minutes ---
            let macSilent = policy.macIsSilent(lastGeneratedAt: phone.snapshot.latestGeneratedAt, now: now)
            for r in phone.snapshot.readings {
                let f = r.freshness(now: now, policy: policy)
                let taken = r.quota.measuredAt ?? r.generatedAt
                let age = now.timeIntervalSince(taken)
                let skewed = policy.hasClockSkew(r.quota, generatedAt: r.generatedAt, now: now)
                let mustNotBeLive = !r.quota.hasReading || r.quota.isCarriedOver || r.quota.status == .expired
                    || age > policy.freshFor || macSilent || skewed
                if mustNotBeLive && f == .fresh {
                    falseLiveViolations += 1
                }
            }

            // Outside the clock-skew heal window, accepted envelope timestamps never regress.
            if let gen = phone.snapshot.latestGeneratedAt, !(6000...6035).contains(minute) {
                #expect(gen >= lastGoodClaudeGeneratedAt)
                lastGoodClaudeGeneratedAt = gen
            }
        }

        // End of Day 7 must recover cleanly to healthy and Live.
        #expect(falseLiveViolations == 0)
        #expect(phone.diagnose(at: clock.now).verdict == .healthy)
        #expect(agent.diagnose(outbox: collector.outbox, at: clock.now).verdict == .healthy)
        #expect(phone.snapshot.reading(.claude)?.freshness(now: clock.now) == .fresh)

        // Confirm every major reliability condition was exercised and diagnosed during the 7-day soak.
        let requiredVerdicts: Set<SyncDiagnosticVerdict> = [
            .healthy, .inactiveCollector, .unavailableProvider, .staleRecord,
            .uploadPending, .schemaOrDecodeProblem, .clockSkew,
        ]
        #expect(requiredVerdicts.isSubset(of: seenVerdicts),
                "Missing verdicts during 7-day soak: \(requiredVerdicts.subtracting(seenVerdicts))")
    }
}
