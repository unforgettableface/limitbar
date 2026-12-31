import Foundation
#if canImport(CryptoKit)
import CryptoKit
#endif

/// CloudKit container environment declared in the build's entitlements / Info.plist.
public enum CloudEnvironmentName: String, Codable, Hashable, Sendable {
    case development = "Development"
    case production = "Production"
    case unknown = "Unknown"

    public init(infoPlistValue: String?) {
        switch infoPlistValue?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "development": self = .development
        case "production": self = .production
        default: self = .unknown
        }
    }
}

/// Normalized transport / decoding error class used by diagnostic receipts and retry policies.
public enum SyncErrorKind: String, Codable, Hashable, Sendable {
    case none
    case noAccount
    case restricted
    case network
    case rateLimited
    case quotaExceeded
    case environmentMismatch
    case schemaOrDecode
    case unknown
}

/// Primary failure or health classification emitted in a redacted diagnostic receipt.
public enum SyncDiagnosticVerdict: String, Codable, Hashable, Sendable {
    case healthy
    case inactiveCollector
    case unavailableProvider
    case staleRecord
    case uploadPending
    case environmentMismatch
    case schemaOrDecodeProblem
    case clockSkew
    case sampleDataOnly

    public var title: String {
        switch self {
        case .healthy: return "Healthy"
        case .inactiveCollector: return "Inactive Mac collector"
        case .unavailableProvider: return "Unavailable provider"
        case .staleRecord: return "Stale record"
        case .uploadPending: return "Upload pending"
        case .environmentMismatch: return "CloudKit environment mismatch"
        case .schemaOrDecodeProblem: return "Schema or decode problem"
        case .clockSkew: return "Clock skew detected"
        case .sampleDataOnly: return "Sample data only"
        }
    }
}

/// Deterministic, non-reversible identifiers and strict free-text redaction for support receipts.
public enum SyncRedactor {
    /// Produces a stable `src#<8-hex>` fingerprint without exposing raw device UUIDs or hostnames.
    public static func sourceFingerprint(_ rawID: String) -> String {
        let data = Data(rawID.utf8)
        #if canImport(CryptoKit)
        let digest = SHA256.hash(data: data)
        let hex = digest.prefix(4).map { String(format: "%02x", $0) }.joined()
        return "src#\(hex)"
        #else
        var hash: UInt64 = 14_695_981_039_346_656_037
        for byte in data {
            hash ^= UInt64(byte)
            hash &*= 1_099_511_628_211
        }
        return String(format: "src#%08x", UInt32(truncatingIfNeeded: hash))
        #endif
    }

    /// Strips emails, filesystem paths, UUIDs, bearer/API tokens, and `.local` hostnames from arbitrary strings.
    public static func redact(_ text: String, maxLength: Int = 240) -> String {
        var out = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !out.isEmpty else { return "" }
        let rules: [(pattern: String, replacement: String)] = [
            (#"eyJ[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}(?:\.[A-Za-z0-9_-]+)?"#, "<token>"),
            (#"(?i)bearer\s+[A-Za-z0-9._~+/-]+=*"#, "Bearer <token>"),
            (#"\b(?:sk|pk|gh[pousr]|xox[baprs])-[A-Za-z0-9_-]{10,}\b"#, "<token>"),
            (#"\b[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}\b"#, "<email>"),
            (#"\b[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}\b"#, "<uuid>"),
            (#"(?:/Users|/home|/var/folders|/private/var/folders|~/)[A-Za-z0-9._@/+~-]+"#, "<path>"),
            (#"\b[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)*\.local\b"#, "<host>"),
        ]
        for rule in rules {
            if let regex = try? NSRegularExpression(pattern: rule.pattern) {
                let range = NSRange(out.startIndex..<out.endIndex, in: out)
                out = regex.stringByReplacingMatches(in: out, range: range, withTemplate: rule.replacement)
            }
        }
        if out.count > maxLength {
            out = String(out.prefix(maxLength - 1)) + "…"
        }
        return out
    }

    public static func sanitizeVersion(_ version: String?) -> String? {
        guard let v = version?.trimmingCharacters(in: .whitespacesAndNewlines), !v.isEmpty else { return nil }
        let allowed = CharacterSet(charactersIn: "0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ.-_+ ")
        let filtered = String(v.unicodeScalars.filter { allowed.contains($0) }).prefix(32)
        return filtered.isEmpty ? nil : String(filtered)
    }
}

public struct RedactedSourceDiagnostic: Codable, Hashable, Sendable {
    public var sourceHash: String
    public var appVersion: String?
    public var origin: String
    public var generatedAgeSeconds: Int
    public var receivedAgeSeconds: Int?
    public var futureSkewed: Bool

    public init(sourceHash: String, appVersion: String?, origin: String,
                generatedAgeSeconds: Int, receivedAgeSeconds: Int?, futureSkewed: Bool) {
        self.sourceHash = sourceHash; self.appVersion = appVersion; self.origin = origin
        self.generatedAgeSeconds = generatedAgeSeconds; self.receivedAgeSeconds = receivedAgeSeconds
        self.futureSkewed = futureSkewed
    }
}

public struct RedactedProviderDiagnostic: Codable, Hashable, Sendable {
    public var id: String
    public var status: String
    public var freshness: Freshness
    public var ageSeconds: Int?
    public var isCarriedOver: Bool
    public var hasReading: Bool
    public var futureSkewed: Bool
    public var resetPassedWindowCount: Int

    public init(id: String, status: String, freshness: Freshness, ageSeconds: Int?,
                isCarriedOver: Bool, hasReading: Bool, futureSkewed: Bool, resetPassedWindowCount: Int) {
        self.id = id; self.status = status; self.freshness = freshness; self.ageSeconds = ageSeconds
        self.isCarriedOver = isCarriedOver; self.hasReading = hasReading
        self.futureSkewed = futureSkewed; self.resetPassedWindowCount = resetPassedWindowCount
    }
}

/// Shareable, redacted sync health receipt generated on either the iPhone companion or the Mac sync agent.
/// Never includes device names, raw UUIDs, account emails, file paths, tokens, or provider credentials.
public struct SyncDiagnosticReceipt: Codable, Hashable, Sendable {
    public static let currentSchema = "limitbar.diagnostic.v1"

    public var schema: String
    public var contractVersion: Int
    public var generatedAt: Date
    public var role: String
    public var appVersion: String
    public var cloudEnvironment: CloudEnvironmentName
    public var verdict: SyncDiagnosticVerdict
    public var secondaryVerdicts: [SyncDiagnosticVerdict]
    public var headline: String
    public var detail: String
    public var sources: [RedactedSourceDiagnostic]
    public var providers: [RedactedProviderDiagnostic]
    public var syncErrorKind: SyncErrorKind
    public var lastSyncError: String?
    public var rejectedRecordReasons: [String]
    public var lastSyncAttemptAgeSeconds: Int?
    public var lastSyncSuccessAgeSeconds: Int?
    public var outboxAgeSeconds: Int?
    public var lastPublishedAgeSeconds: Int?
    public var uploadPending: Bool
    public var clockSkewDetected: Bool

    public init(schema: String = SyncDiagnosticReceipt.currentSchema,
                contractVersion: Int = QuotaContract.version,
                generatedAt: Date,
                role: String,
                appVersion: String,
                cloudEnvironment: CloudEnvironmentName,
                verdict: SyncDiagnosticVerdict,
                secondaryVerdicts: [SyncDiagnosticVerdict],
                headline: String,
                detail: String,
                sources: [RedactedSourceDiagnostic],
                providers: [RedactedProviderDiagnostic],
                syncErrorKind: SyncErrorKind,
                lastSyncError: String?,
                rejectedRecordReasons: [String],
                lastSyncAttemptAgeSeconds: Int?,
                lastSyncSuccessAgeSeconds: Int?,
                outboxAgeSeconds: Int?,
                lastPublishedAgeSeconds: Int?,
                uploadPending: Bool,
                clockSkewDetected: Bool) {
        self.schema = schema
        self.contractVersion = contractVersion
        self.generatedAt = generatedAt
        self.role = role
        self.appVersion = appVersion
        self.cloudEnvironment = cloudEnvironment
        self.verdict = verdict
        self.secondaryVerdicts = secondaryVerdicts
        self.headline = headline
        self.detail = detail
        self.sources = sources
        self.providers = providers
        self.syncErrorKind = syncErrorKind
        self.lastSyncError = lastSyncError
        self.rejectedRecordReasons = rejectedRecordReasons
        self.lastSyncAttemptAgeSeconds = lastSyncAttemptAgeSeconds
        self.lastSyncSuccessAgeSeconds = lastSyncSuccessAgeSeconds
        self.outboxAgeSeconds = outboxAgeSeconds
        self.lastPublishedAgeSeconds = lastPublishedAgeSeconds
        self.uploadPending = uploadPending
        self.clockSkewDetected = clockSkewDetected
    }

    public func redactedJSON() -> String {
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? enc.encode(self) else { return "{}" }
        return String(decoding: data, as: UTF8.self)
    }

    /// Diagnoses sync state on the iPhone companion.
    public static func diagnoseCompanion(
        snapshot: CompanionSnapshot,
        now: Date,
        cloudEnvironment: CloudEnvironmentName,
        appVersion: String,
        syncErrorKind: SyncErrorKind = .none,
        rejectedReasons: [String] = [],
        zoneMissing: Bool = false,
        expectedRemoteEnvironment: CloudEnvironmentName? = nil,
        policy: FreshnessPolicy = .standard
    ) -> SyncDiagnosticReceipt {
        let cleanVersion = SyncRedactor.sanitizeVersion(appVersion) ?? "unknown"
        let cleanError = snapshot.lastSyncError.map { SyncRedactor.redact($0) }.flatMap { $0.isEmpty ? nil : $0 }
        let cleanRejected = rejectedReasons.map { SyncRedactor.redact($0) }.filter { !$0.isEmpty }

        let sources = snapshot.envelopes.map { stored in
            let e = stored.envelope
            return RedactedSourceDiagnostic(
                sourceHash: SyncRedactor.sourceFingerprint(e.source.id),
                appVersion: SyncRedactor.sanitizeVersion(e.source.appVersion),
                origin: e.origin.rawValue,
                generatedAgeSeconds: Int(now.timeIntervalSince(e.generatedAt).rounded()),
                receivedAgeSeconds: Int(now.timeIntervalSince(stored.receivedAt).rounded()),
                futureSkewed: policy.isFutureSkewed(e.generatedAt, now: now)
            )
        }

        let readings = snapshot.readings
        let providers = readings.map { r in
            let q = r.quota
            let taken = q.measuredAt ?? r.generatedAt
            let f = r.freshness(now: now, policy: policy)
            let skewed = policy.hasClockSkew(q, generatedAt: r.generatedAt, now: now)
            let passedCount = q.windows.filter { $0.resetPassed(at: now) }.count
            return RedactedProviderDiagnostic(
                id: q.id.rawValue,
                status: q.status.rawValue,
                freshness: f,
                ageSeconds: Int(now.timeIntervalSince(taken).rounded()),
                isCarriedOver: q.isCarriedOver,
                hasReading: q.hasReading,
                futureSkewed: skewed,
                resetPassedWindowCount: passedCount
            )
        }

        let hasReal = snapshot.hasRealData
        let isSampleOnly = !snapshot.isEmpty && !hasReal
        let clockSkewDetected = hasReal && (sources.contains(where: \.futureSkewed) || providers.contains(where: \.futureSkewed))
        let macSilent = hasReal ? policy.macIsSilent(lastGeneratedAt: snapshot.latestGeneratedAt, now: now) : true
        let hasStale = hasReal && providers.contains { $0.freshness == .stale }
        // An explicit catalog-only unavailable row is not a collector or transport problem.
        let hasUnavailable = hasReal && providers.contains { $0.freshness == .unavailable && $0.status != ProviderStatus.unavailable.rawValue }
        let hasSchemaError = !cleanRejected.isEmpty || syncErrorKind == .schemaOrDecode
        let explicitEnvMismatch = syncErrorKind == .environmentMismatch
            || (expectedRemoteEnvironment != nil && expectedRemoteEnvironment != cloudEnvironment)
        let isTransportBlocked = syncErrorKind == .network || syncErrorKind == .rateLimited
            || syncErrorKind == .noAccount || syncErrorKind == .restricted || syncErrorKind == .quotaExceeded
        let attemptAfterSuccess: Bool = {
            guard let attempt = snapshot.lastSyncAttempt else { return false }
            guard let success = snapshot.lastSyncSuccess else { return true }
            return attempt > success
        }()
        let uploadPending = isTransportBlocked && (attemptAfterSuccess || !hasReal)

        var findings: [SyncDiagnosticVerdict] = []
        if hasSchemaError { findings.append(.schemaOrDecodeProblem) }
        if explicitEnvMismatch { findings.append(.environmentMismatch) }
        if clockSkewDetected { findings.append(.clockSkew) }
        if isSampleOnly { findings.append(.sampleDataOnly) }
        if uploadPending { findings.append(.uploadPending) }
        if !hasReal && !isSampleOnly && !hasSchemaError && !explicitEnvMismatch && !uploadPending {
            findings.append(.inactiveCollector)
            if zoneMissing && cloudEnvironment == .production {
                findings.append(.environmentMismatch)
            }
        } else if hasReal && macSilent && !clockSkewDetected {
            findings.append(.inactiveCollector)
        }
        if hasStale { findings.append(.staleRecord) }
        if hasUnavailable { findings.append(.unavailableProvider) }

        let primary = findings.first ?? .healthy
        let secondary = Array(findings.dropFirst())

        let detail: String = {
            switch primary {
            case .healthy:
                return "Receiving live updates in \(cloudEnvironment.rawValue) iCloud."
            case .schemaOrDecodeProblem:
                if !cleanRejected.isEmpty {
                    return "One or more CloudKit records failed contract v\(QuotaContract.version) validation (update Roomies or inspect Mac publisher)."
                }
                return "CloudKit rejected the schema in \(cloudEnvironment.rawValue) — ensure QuotaEnvelope is deployed to \(cloudEnvironment.rawValue)."
            case .environmentMismatch:
                return "This build uses \(cloudEnvironment.rawValue) iCloud; verify entitlements and that the Mac sync agent targets the same environment."
            case .clockSkew:
                return "A synced timestamp is ahead of this device's clock. Readings are downgraded and never shown as Live."
            case .sampleDataOnly:
                return "Showing local sample data. No real Mac reading has synced yet."
            case .uploadPending:
                return "Sync is blocked or retrying (\(syncErrorKind.rawValue)). Last received readings remain visible."
            case .inactiveCollector:
                if !hasReal {
                    if zoneMissing && cloudEnvironment == .production {
                        return "No LimitBarQuota zone found in Production iCloud yet. Confirm Mac Roomies Sync is running a Production build."
                    }
                    return "No Mac has published to \(cloudEnvironment.rawValue) iCloud yet."
                }
                return "Your Mac has not published within \(Int(policy.macSilentAfter / 60)) min. Check Roomies and Roomies Sync on the Mac."
            case .staleRecord:
                return "Mac is reachable, but at least one provider reading is older than \(Int(policy.staleAfter / 3600)) h or expired."
            case .unavailableProvider:
                return "Mac is active, but one or more providers have no readable quota (signed out, missing, or failed)."
            }
        }()

        return SyncDiagnosticReceipt(
            generatedAt: now,
            role: "ios-companion",
            appVersion: cleanVersion,
            cloudEnvironment: cloudEnvironment,
            verdict: primary,
            secondaryVerdicts: secondary,
            headline: primary.title,
            detail: detail,
            sources: sources,
            providers: providers,
            syncErrorKind: syncErrorKind,
            lastSyncError: cleanError,
            rejectedRecordReasons: cleanRejected,
            lastSyncAttemptAgeSeconds: snapshot.lastSyncAttempt.map { Int(now.timeIntervalSince($0).rounded()) },
            lastSyncSuccessAgeSeconds: snapshot.lastSyncSuccess.map { Int(now.timeIntervalSince($0).rounded()) },
            outboxAgeSeconds: nil,
            lastPublishedAgeSeconds: nil,
            uploadPending: uploadPending,
            clockSkewDetected: clockSkewDetected
        )
    }

    /// Diagnoses local collector & publisher health on the Mac sync agent without contacting CloudKit.
    public static func diagnoseMacPublisher(
        outbox: QuotaEnvelope?,
        outboxDecodeError: String? = nil,
        policyState: SyncPublishPolicy,
        now: Date,
        cloudEnvironment: CloudEnvironmentName,
        appVersion: String,
        freshnessPolicy: FreshnessPolicy = .standard
    ) -> SyncDiagnosticReceipt {
        let cleanVersion = SyncRedactor.sanitizeVersion(appVersion) ?? "unknown"
        let cleanDecodeErr = outboxDecodeError.map { SyncRedactor.redact($0) }.flatMap { $0.isEmpty ? nil : $0 }
        let cleanSyncErr = policyState.lastErrorDescription.map { SyncRedactor.redact($0) }.flatMap { $0.isEmpty ? nil : $0 }

        var sources: [RedactedSourceDiagnostic] = []
        var providers: [RedactedProviderDiagnostic] = []
        var clockSkewDetected = false

        if let e = outbox {
            let envSkew = freshnessPolicy.isFutureSkewed(e.generatedAt, now: now)
            sources.append(RedactedSourceDiagnostic(
                sourceHash: SyncRedactor.sourceFingerprint(e.source.id),
                appVersion: SyncRedactor.sanitizeVersion(e.source.appVersion),
                origin: e.origin.rawValue,
                generatedAgeSeconds: Int(now.timeIntervalSince(e.generatedAt).rounded()),
                receivedAgeSeconds: nil,
                futureSkewed: envSkew
            ))
            providers = e.providers.map { q in
                let taken = q.measuredAt ?? e.generatedAt
                let f = freshnessPolicy.evaluate(q, generatedAt: e.generatedAt, now: now)
                let skewed = freshnessPolicy.hasClockSkew(q, generatedAt: e.generatedAt, now: now)
                return RedactedProviderDiagnostic(
                    id: q.id.rawValue,
                    status: q.status.rawValue,
                    freshness: f,
                    ageSeconds: Int(now.timeIntervalSince(taken).rounded()),
                    isCarriedOver: q.isCarriedOver,
                    hasReading: q.hasReading,
                    futureSkewed: skewed,
                    resetPassedWindowCount: q.windows.filter { $0.resetPassed(at: now) }.count
                )
            }
            clockSkewDetected = envSkew || providers.contains(where: \.futureSkewed)
        }

        let uploadPending = policyState.isUploadPending(outbox: outbox, now: now, freshnessPolicy: freshnessPolicy)
        let collectorSilent = outbox == nil || freshnessPolicy.macIsSilent(lastGeneratedAt: outbox?.generatedAt, now: now)
        let hasStale = providers.contains { $0.freshness == .stale }
        let hasUnavailable = providers.contains { $0.freshness == .unavailable && $0.status != ProviderStatus.unavailable.rawValue }
        let hasSchemaError = cleanDecodeErr != nil || policyState.lastErrorKind == .schemaOrDecode
        let hasEnvError = policyState.lastErrorKind == .environmentMismatch

        var findings: [SyncDiagnosticVerdict] = []
        if hasSchemaError { findings.append(.schemaOrDecodeProblem) }
        if hasEnvError { findings.append(.environmentMismatch) }
        if clockSkewDetected { findings.append(.clockSkew) }
        if uploadPending { findings.append(.uploadPending) }
        if collectorSilent && !clockSkewDetected { findings.append(.inactiveCollector) }
        if hasStale { findings.append(.staleRecord) }
        if hasUnavailable { findings.append(.unavailableProvider) }

        let primary = findings.first ?? .healthy
        let secondary = Array(findings.dropFirst())

        let detail: String = {
            switch primary {
            case .healthy:
                return "Collector outbox is current and published to \(cloudEnvironment.rawValue) iCloud."
            case .schemaOrDecodeProblem:
                return cleanDecodeErr != nil
                    ? "Local outbox failed contract v\(QuotaContract.version) decode."
                    : "CloudKit rejected schema in \(cloudEnvironment.rawValue)."
            case .environmentMismatch:
                return "Mac sync agent entitlement or container mismatch for \(cloudEnvironment.rawValue) iCloud."
            case .clockSkew:
                return "Outbox timestamp lies ahead of system clock."
            case .uploadPending:
                return policyState.consecutiveFailures > 0
                    ? "Outbox has newer readings waiting to upload (\(policyState.consecutiveFailures) failed attempt(s))."
                    : "Outbox has newer readings queued for CloudKit upload."
            case .inactiveCollector:
                return outbox == nil
                    ? "Outbox file not found — Roomies menu bar app may not be running."
                    : "Outbox has not been refreshed within \(Int(freshnessPolicy.macSilentAfter / 60)) min."
            case .staleRecord:
                return "Collector is active, but at least one provider reading is stale or expired."
            case .unavailableProvider:
                return "Collector is active, but at least one provider is unavailable."
            case .sampleDataOnly:
                return "Outbox contains non-collector sample data."
            }
        }()

        return SyncDiagnosticReceipt(
            generatedAt: now,
            role: "mac-sync-agent",
            appVersion: cleanVersion,
            cloudEnvironment: cloudEnvironment,
            verdict: primary,
            secondaryVerdicts: secondary,
            headline: primary.title,
            detail: detail,
            sources: sources,
            providers: providers,
            syncErrorKind: cleanDecodeErr != nil ? .schemaOrDecode : policyState.lastErrorKind,
            lastSyncError: cleanDecodeErr ?? cleanSyncErr,
            rejectedRecordReasons: cleanDecodeErr.map { [$0] } ?? [],
            lastSyncAttemptAgeSeconds: nil,
            lastSyncSuccessAgeSeconds: policyState.lastPublishedWallClock.map { Int(now.timeIntervalSince($0).rounded()) },
            outboxAgeSeconds: outbox.map { Int(now.timeIntervalSince($0.generatedAt).rounded()) },
            lastPublishedAgeSeconds: policyState.lastPublishedGeneratedAt.map { Int(now.timeIntervalSince($0).rounded()) },
            uploadPending: uploadPending,
            clockSkewDetected: clockSkewDetected
        )
    }
}

/// Deterministic publishing, retry backoff, sleep/wake recovery, stuck-call detection, and NTP clock-heal
/// state machine shared by `LimitBarSync` and the virtual-clock reliability suite.
public struct SyncPublishPolicy: Sendable, Equatable {
    public enum TickDecision: Equatable, Sendable {
        case skip
        case publish
        case exitStuck
    }

    public var pollInterval: TimeInterval
    public var stuckAfter: TimeInterval
    public var baseBackoff: TimeInterval
    public var maxBackoff: TimeInterval
    public var maxExponent: Int

    public private(set) var lastPublishedGeneratedAt: Date?
    public private(set) var lastPublishedWallClock: Date?
    public private(set) var notBefore: Date = .distantPast
    public private(set) var consecutiveFailures: Int = 0
    public private(set) var busySince: Date?
    public private(set) var lastErrorKind: SyncErrorKind = .none
    public private(set) var lastErrorDescription: String?

    public init(pollInterval: TimeInterval = 15, stuckAfter: TimeInterval = 5 * 60,
                baseBackoff: TimeInterval = 30, maxBackoff: TimeInterval = 3600, maxExponent: Int = 7) {
        self.pollInterval = pollInterval
        self.stuckAfter = stuckAfter
        self.baseBackoff = baseBackoff
        self.maxBackoff = maxBackoff
        self.maxExponent = maxExponent
    }

    /// True when `outbox` contains real collector data that has not yet been published (including after an NTP
    /// step back from a previously published future-skewed timestamp).
    public func isUploadPending(outbox: QuotaEnvelope?, now: Date,
                                freshnessPolicy: FreshnessPolicy = .standard) -> Bool {
        guard let e = outbox, e.origin == .collector else { return false }
        guard let last = lastPublishedGeneratedAt else { return true }
        if e.generatedAt > last { return true }
        if let lastWall = lastPublishedWallClock {
            let lastWasFutureSkewed = freshnessPolicy.isFutureSkewed(last, now: lastWall)
                && freshnessPolicy.isFutureSkewed(last, now: now)
            let incomingIsSane = !freshnessPolicy.isFutureSkewed(e.generatedAt, now: now)
            if lastWasFutureSkewed && incomingIsSane && now >= lastWall {
                return true
            }
        }
        return false
    }

    public mutating func evaluateTick(now: Date, outbox: QuotaEnvelope?,
                                      freshnessPolicy: FreshnessPolicy = .standard) -> TickDecision {
        if let since = busySince, now.timeIntervalSince(since) > stuckAfter {
            return .exitStuck
        }
        guard busySince == nil, now >= notBefore else { return .skip }
        guard isUploadPending(outbox: outbox, now: now, freshnessPolicy: freshnessPolicy) else { return .skip }
        return .publish
    }

    public mutating func beginPublish(at now: Date) {
        busySince = now
    }

    public mutating func recordSuccess(publishedGeneratedAt: Date, at now: Date) {
        busySince = nil
        lastPublishedGeneratedAt = publishedGeneratedAt
        lastPublishedWallClock = now
        consecutiveFailures = 0
        notBefore = .distantPast
        lastErrorKind = .none
        lastErrorDescription = nil
    }

    @discardableResult
    public mutating func recordFailure(kind: SyncErrorKind, description: String,
                                       retryAfter: TimeInterval?, at now: Date) -> TimeInterval {
        busySince = nil
        consecutiveFailures += 1
        let computed = min(maxBackoff, baseBackoff * pow(2, Double(min(consecutiveFailures, maxExponent))))
        let wait = retryAfter ?? computed
        notBefore = now.addingTimeInterval(wait)
        lastErrorKind = kind
        lastErrorDescription = SyncRedactor.redact(description)
        return wait
    }

    /// Wake from sleep resets pre-sleep failure backoff and rebases any in-flight start time so sleep duration
    /// is never mistaken for a hung CloudKit call.
    public mutating func handleWake(at now: Date) {
        consecutiveFailures = 0
        notBefore = .distantPast
        if busySince != nil { busySince = now }
    }
}
