import Foundation

/// Deterministic virtual clock for accelerated and multi-day reliability simulations.
public struct VirtualClock: Sendable {
    public private(set) var now: Date

    public init(start: Date) { self.now = start }

    @discardableResult
    public mutating func advance(by seconds: TimeInterval) -> Date {
        now = now.addingTimeInterval(seconds)
        return now
    }
}

/// Simulated Mac menu-bar collector writing normalized v1 envelopes to an in-memory outbox.
public struct SimulatedMacCollector: Sendable {
    public var source: SourceDevice
    public var isRunning: Bool = true
    public var isAsleep: Bool = false
    /// Simulated clock drift relative to true wall time (e.g. `+7200` for a +2h future jump).
    public var clockOffset: TimeInterval = 0
    public var heartbeatInterval: TimeInterval = 10 * 60
    public var providers: [ProviderID: ProviderQuota]
    public private(set) var outbox: QuotaEnvelope?
    public private(set) var lastWriteWallClock: Date?

    public init(source: SourceDevice, providers: [ProviderID: ProviderQuota], heartbeatInterval: TimeInterval = 10 * 60) {
        self.source = source
        self.providers = providers
        self.heartbeatInterval = heartbeatInterval
    }

    public func macTime(at wallNow: Date) -> Date {
        wallNow.addingTimeInterval(clockOffset)
    }

    /// Updates a single provider reading using the Mac's current (possibly skewed) clock.
    public mutating func recordReading(_ quota: ProviderQuota, at wallNow: Date, markMeasuredNow: Bool = true) {
        var q = quota
        if markMeasuredNow { q.measuredAt = macTime(at: wallNow) }
        providers[q.id] = q
        writeOutbox(at: wallNow)
    }

    /// Simulates a failed provider refresh that carries over the prior reading's timestamp and numbers.
    public mutating func carryOver(_ id: ProviderID, at wallNow: Date) {
        guard var existing = providers[id] else { return }
        existing.isCarriedOver = true
        providers[id] = existing
        writeOutbox(at: wallNow)
    }

    /// Simulates a periodic collector tick; re-writes the outbox at least every `heartbeatInterval` while awake & running.
    @discardableResult
    public mutating func tick(at wallNow: Date, force: Bool = false) -> QuotaEnvelope? {
        guard isRunning, !isAsleep else { return nil }
        if !force, let last = lastWriteWallClock, wallNow.timeIntervalSince(last) < heartbeatInterval {
            return nil
        }
        return writeOutbox(at: wallNow)
    }

    @discardableResult
    public mutating func writeOutbox(at wallNow: Date) -> QuotaEnvelope? {
        guard isRunning, !isAsleep else { return nil }
        let ordered = providers.values.sorted { lhs, rhs in
            let order = ProviderID.knownOrder
            let i = order.firstIndex(of: lhs.id) ?? Int.max
            let j = order.firstIndex(of: rhs.id) ?? Int.max
            return i != j ? i < j : lhs.id.rawValue < rhs.id.rawValue
        }
        let env = QuotaEnvelope(origin: .collector, generatedAt: macTime(at: wallNow), source: source, providers: ordered)
        outbox = env
        lastWriteWallClock = wallNow
        return env
    }
}

/// Simulated CloudKit private-database transport across Development and Production environments.
public struct SimulatedCloudKitZone: Sendable {
    public struct StoredPayload: Sendable {
        public var recordName: String
        public var data: Data
        public var version: Int
        public var availableAt: Date
        public var seq: Int
    }

    public struct FetchResponse: Sendable {
        public var envelopes: [QuotaEnvelope]
        public var rejected: [String]
        public var newToken: Int?
        public var zoneNotFound: Bool
    }

    public enum TransportError: Error, Equatable, Sendable {
        case network
        case rateLimited(retryAfter: TimeInterval)
        case noAccount
        case environmentMismatch
        case schemaNotDeployed
        case changeTokenExpired
    }

    public var deployedSchemas: Set<CloudEnvironmentName> = [.development]
    public var createdZones: Set<CloudEnvironmentName> = []
    public var deliveryDelay: TimeInterval = 0
    public var duplicateNextFetch: Bool = false
    public var forceOutOfOrderPayloads: [Data] = []
    public var minValidToken: Int = 0
    private var seq: Int = 0
    private var recordsByEnv: [CloudEnvironmentName: [String: StoredPayload]] = [:]

    public init(deployedSchemas: Set<CloudEnvironmentName> = [.development]) {
        self.deployedSchemas = deployedSchemas
    }

    public mutating func publish(_ envelope: QuotaEnvelope, in env: CloudEnvironmentName, at wallNow: Date) throws {
        guard deployedSchemas.contains(env) else { throw TransportError.schemaNotDeployed }
        createdZones.insert(env)
        let data = try QuotaCodec.encode(envelope)
        seq += 1
        let item = StoredPayload(recordName: "source-\(envelope.source.id)", data: data, version: envelope.version,
                                 availableAt: wallNow.addingTimeInterval(deliveryDelay), seq: seq)
        var bucket = recordsByEnv[env] ?? [:]
        bucket[item.recordName] = item
        recordsByEnv[env] = bucket
    }

    /// Injects raw bytes directly into a CloudKit environment (e.g. a future schema v2 record or corrupt payload).
    public mutating func injectRawRecord(recordName: String, data: Data, in env: CloudEnvironmentName, at wallNow: Date) {
        createdZones.insert(env)
        seq += 1
        var bucket = recordsByEnv[env] ?? [:]
        bucket[recordName] = StoredPayload(recordName: recordName, data: data, version: 0,
                                           availableAt: wallNow, seq: seq)
        recordsByEnv[env] = bucket
    }

    /// Expires existing change tokens, forcing clients to perform a full zone re-read.
    public mutating func expireTokens() {
        minValidToken = seq + 1
    }

    public mutating func fetchChanges(in env: CloudEnvironmentName, since token: Int?, at wallNow: Date) throws -> FetchResponse {
        guard deployedSchemas.contains(env) else { throw TransportError.schemaNotDeployed }
        guard createdZones.contains(env) else {
            return FetchResponse(envelopes: [], rejected: [], newToken: nil, zoneNotFound: true)
        }
        if let t = token, t < minValidToken {
            throw TransportError.changeTokenExpired
        }
        let bucket = recordsByEnv[env] ?? [:]
        let visible = bucket.values
            .filter { $0.availableAt <= wallNow }
            .filter { token == nil || $0.seq > (token ?? 0) }
            .sorted { $0.seq < $1.seq }

        var payloads = visible.map(\.data)
        if !forceOutOfOrderPayloads.isEmpty {
            payloads.append(contentsOf: forceOutOfOrderPayloads)
            forceOutOfOrderPayloads.removeAll()
        }
        if duplicateNextFetch, let first = payloads.first {
            payloads.append(first)
            duplicateNextFetch = false
        }

        var envelopes: [QuotaEnvelope] = []
        var rejected: [String] = []
        for raw in payloads {
            do { envelopes.append(try QuotaCodec.decode(raw)) }
            catch { rejected.append(String(describing: error)) }
        }
        let newestSeq = visible.map(\.seq).max() ?? token ?? seq
        return FetchResponse(envelopes: envelopes, rejected: rejected, newToken: newestSeq, zoneNotFound: false)
    }
}

/// Simulated Mac `LimitBarSync` agent driving the production `SyncPublishPolicy`.
public struct SimulatedMacSyncAgent: Sendable {
    public var policy = SyncPublishPolicy()
    public var environment: CloudEnvironmentName
    public var appVersion: String
    public var isOnline: Bool = true
    public var injectedError: SimulatedCloudKitZone.TransportError?
    public var publishCount: Int = 0
    public var exitStuckCount: Int = 0

    public init(environment: CloudEnvironmentName = .development, appVersion: String = "24") {
        self.environment = environment
        self.appVersion = appVersion
    }

    public mutating func handleWake(at wallNow: Date) {
        policy.handleWake(at: wallNow)
    }

    @discardableResult
    public mutating func tick(outbox: QuotaEnvelope?, cloud: inout SimulatedCloudKitZone,
                              at wallNow: Date, freshnessPolicy: FreshnessPolicy = .standard) -> SyncPublishPolicy.TickDecision {
        let decision = policy.evaluateTick(now: wallNow, outbox: outbox, freshnessPolicy: freshnessPolicy)
        switch decision {
        case .skip:
            return .skip
        case .exitStuck:
            exitStuckCount += 1
            policy = SyncPublishPolicy()
            return .exitStuck
        case .publish:
            guard let e = outbox else { return .skip }
            policy.beginPublish(at: wallNow)
            if !isOnline {
                policy.recordFailure(kind: .network, description: "No network connection", retryAfter: nil, at: wallNow)
                return .publish
            }
            if let err = injectedError {
                record(err, at: wallNow)
                return .publish
            }
            do {
                try cloud.publish(e, in: environment, at: wallNow)
                policy.recordSuccess(publishedGeneratedAt: e.generatedAt, at: wallNow)
                publishCount += 1
            } catch let err as SimulatedCloudKitZone.TransportError {
                record(err, at: wallNow)
            } catch {
                policy.recordFailure(kind: .unknown, description: String(describing: error), retryAfter: nil, at: wallNow)
            }
            return .publish
        }
    }

    private mutating func record(_ err: SimulatedCloudKitZone.TransportError, at wallNow: Date) {
        switch err {
        case .network:
            policy.recordFailure(kind: .network, description: "No network connection", retryAfter: nil, at: wallNow)
        case .rateLimited(let retryAfter):
            policy.recordFailure(kind: .rateLimited, description: "iCloud asked to wait", retryAfter: retryAfter, at: wallNow)
        case .noAccount:
            policy.recordFailure(kind: .noAccount, description: "Not signed in to iCloud", retryAfter: nil, at: wallNow)
        case .environmentMismatch:
            policy.recordFailure(kind: .environmentMismatch, description: "iCloud container mismatch", retryAfter: nil, at: wallNow)
        case .schemaNotDeployed:
            policy.recordFailure(kind: .schemaOrDecode, description: "iCloud schema not deployed", retryAfter: nil, at: wallNow)
        case .changeTokenExpired:
            policy.recordFailure(kind: .unknown, description: "Change token expired", retryAfter: 30, at: wallNow)
        }
    }

    public func diagnose(outbox: QuotaEnvelope?, outboxDecodeError: String? = nil,
                         at wallNow: Date, freshnessPolicy: FreshnessPolicy = .standard) -> SyncDiagnosticReceipt {
        SyncDiagnosticReceipt.diagnoseMacPublisher(
            outbox: outbox,
            outboxDecodeError: outboxDecodeError,
            policyState: policy,
            now: wallNow,
            cloudEnvironment: environment,
            appVersion: appVersion,
            freshnessPolicy: freshnessPolicy
        )
    }
}

/// Simulated iPhone companion using production `QuotaMerge`, `FreshnessPolicy`, and `SyncDiagnosticReceipt`.
public struct SimulatedPhoneCompanion: Sendable {
    public var snapshot = CompanionSnapshot()
    public var environment: CloudEnvironmentName
    public var appVersion: String
    public var isOnline: Bool = true
    public var injectedError: SimulatedCloudKitZone.TransportError?
    public var changeToken: Int?
    public var lastErrorKind: SyncErrorKind = .none
    public var lastRejectedReasons: [String] = []
    public var lastZoneNotFound: Bool = false
    public var ingestCounts: [IngestResult: Int] = [:]

    public init(environment: CloudEnvironmentName = .development, appVersion: String = "24") {
        self.environment = environment
        self.appVersion = appVersion
    }

    public mutating func sync(from cloud: inout SimulatedCloudKitZone, at wallNow: Date,
                              policy: FreshnessPolicy = .standard) {
        snapshot.lastSyncAttempt = wallNow
        if !isOnline {
            lastErrorKind = .network
            snapshot.lastSyncError = "No network connection"
            return
        }
        if let err = injectedError {
            applyError(err)
            return
        }
        do {
            var response: SimulatedCloudKitZone.FetchResponse
            do {
                response = try cloud.fetchChanges(in: environment, since: changeToken, at: wallNow)
            } catch SimulatedCloudKitZone.TransportError.changeTokenExpired {
                changeToken = nil
                response = try cloud.fetchChanges(in: environment, since: nil, at: wallNow)
            }
            for e in response.envelopes.sorted(by: { $0.generatedAt < $1.generatedAt }) {
                let res = QuotaMerge.ingest(e, receivedAt: wallNow, into: &snapshot, policy: policy)
                ingestCounts[res, default: 0] += 1
            }
            if let t = response.newToken { changeToken = t }
            lastZoneNotFound = response.zoneNotFound
            lastRejectedReasons = response.rejected
            lastErrorKind = response.rejected.isEmpty ? .none : .schemaOrDecode
            snapshot.lastSyncSuccess = wallNow
            snapshot.lastSyncError = response.rejected.first.map { "Some data was skipped: \($0)" }
        } catch let err as SimulatedCloudKitZone.TransportError {
            applyError(err)
        } catch {
            lastErrorKind = .unknown
            snapshot.lastSyncError = String(describing: error)
        }
    }

    private mutating func applyError(_ err: SimulatedCloudKitZone.TransportError) {
        switch err {
        case .network:
            lastErrorKind = .network
            snapshot.lastSyncError = "No network connection"
        case .rateLimited:
            lastErrorKind = .rateLimited
            snapshot.lastSyncError = "iCloud asked to wait — will retry"
        case .noAccount:
            lastErrorKind = .noAccount
            snapshot.lastSyncError = "Not signed in to iCloud"
        case .environmentMismatch:
            lastErrorKind = .environmentMismatch
            snapshot.lastSyncError = "iCloud container mismatch"
        case .schemaNotDeployed:
            lastErrorKind = .schemaOrDecode
            snapshot.lastSyncError = "iCloud schema is not deployed in this environment"
        case .changeTokenExpired:
            lastErrorKind = .unknown
            snapshot.lastSyncError = "Change token expired"
        }
    }

    public func diagnose(at wallNow: Date, expectedRemoteEnvironment: CloudEnvironmentName? = nil,
                         policy: FreshnessPolicy = .standard) -> SyncDiagnosticReceipt {
        SyncDiagnosticReceipt.diagnoseCompanion(
            snapshot: snapshot,
            now: wallNow,
            cloudEnvironment: environment,
            appVersion: appVersion,
            syncErrorKind: lastErrorKind,
            rejectedReasons: lastRejectedReasons,
            zoneMissing: lastZoneNotFound,
            expectedRemoteEnvironment: expectedRemoteEnvironment,
            policy: policy
        )
    }
}
