import CloudKit
import Foundation
import LimitBarKit

/// User-facing reasons CloudKit sync is not working, from CKError codes.
public enum CloudSyncIssue: Equatable, Sendable, CustomStringConvertible {
    case noAccount, restricted, temporarilyUnavailable, quotaExceeded, network, rateLimited(TimeInterval?),
         notAuthenticated, badContainer, permissionFailure, invalidArguments, zoneNotFound, other(String)

    public init(_ error: Error) {
        let cause = (error as? CloudPublishFailure)?.underlying ?? error
        guard let ck = cause as? CKError else { self = .other("CloudKit request did not complete"); return }
        switch ck.code {
        case .notAuthenticated: self = .notAuthenticated
        case .networkUnavailable, .networkFailure: self = .network
        case .quotaExceeded: self = .quotaExceeded
        case .requestRateLimited, .zoneBusy, .serviceUnavailable: self = .rateLimited(ck.retryAfterSeconds)
        case .badContainer: self = .badContainer
        case .permissionFailure, .missingEntitlement: self = .permissionFailure
        case .invalidArguments: self = .invalidArguments
        case .zoneNotFound: self = .zoneNotFound
        default: self = .other("CloudKit error \(ck.code.rawValue)")
        }
    }
    public init(accountStatus: CKAccountStatus) {
        switch accountStatus {
        case .noAccount: self = .noAccount
        case .restricted: self = .restricted
        case .temporarilyUnavailable: self = .temporarilyUnavailable
        default: self = .other("iCloud account status unknown")
        }
    }
    public var description: String {
        switch self {
        case .noAccount: return "Not signed in to iCloud"
        case .restricted: return "iCloud is restricted on this device"
        case .temporarilyUnavailable: return "iCloud is temporarily unavailable"
        case .quotaExceeded: return "iCloud storage is full"
        case .network: return "No network connection"
        case .rateLimited: return "iCloud asked to wait — will retry"
        case .notAuthenticated: return "Not signed in to iCloud"
        case .badContainer: return "iCloud container mismatch — check build environment"
        case .permissionFailure: return "iCloud permission or environment mismatch"
        case .invalidArguments: return "iCloud rejected the request (invalid arguments)"
        case .zoneNotFound: return "No iCloud quota zone yet"
        case .other(let s): return s
        }
    }
    public var errorKind: SyncErrorKind {
        switch self {
        case .noAccount, .notAuthenticated: return .noAccount
        case .restricted: return .restricted
        case .temporarilyUnavailable, .rateLimited: return .rateLimited
        case .quotaExceeded: return .quotaExceeded
        case .network: return .network
        case .badContainer, .permissionFailure, .zoneNotFound: return .environmentMismatch
        case .invalidArguments: return .unknown
        case .other: return .unknown
        }
    }
    public var retryAfter: TimeInterval? { if case .rateLimited(let t) = self { return t ?? 60 } else { return nil } }
}

/// Thin async wrapper over the user's private CloudKit database. Used by the Mac publisher (write) and the
/// iPhone app (read). Requires the iCloud/CloudKit entitlement for `containerID` — never call it from the
/// ad-hoc signed menu-bar app.
public final class CloudQuotaSync: @unchecked Sendable {
    public let container: CKContainer
    private var db: CKDatabase { container.privateCloudDatabase }
    private var zoneReady = false
    private var commandZoneReady = false

    public init(containerID: String) { container = CKContainer(identifier: containerID) }

    public func accountIssue() async -> CloudSyncIssue? {
        do {
            let s = try await container.accountStatus()
            return s == .available ? nil : CloudSyncIssue(accountStatus: s)
        } catch { return CloudSyncIssue(error) }
    }

    public func ensureZone() async throws {
        if zoneReady { return }
        let zone = CKRecordZone(zoneID: CloudQuotaRecord.zoneID)
        do {
            let (results, _) = try await db.modifyRecordZones(saving: [zone], deleting: [])
            try CloudPublishFailure.requireResult(results, for: zone.zoneID)
        } catch {
            throw CloudPublishFailure(stage: .ensureZone, underlying: error)
        }
        zoneReady = true
    }

    // MARK: publish (Mac)

    /// Saves the envelope as this Mac's record. Last writer wins (one record per Mac, one writer per record).
    public func publish(_ e: QuotaEnvelope) async throws {
        try await ensureZone()
        let record = try await currentRecord(for: e)
        do {
            let (saved, _) = try await db.modifyRecords(saving: [record], deleting: [], savePolicy: .changedKeys, atomically: true)
            try CloudPublishFailure.requireResult(saved, for: record.recordID)
        } catch {
            throw CloudPublishFailure(stage: .saveRecord, underlying: error)
        }
    }

    /// Reuse the server's change tag when a record exists.
    private func currentRecord(for e: QuotaEnvelope) async throws -> CKRecord {
        var existing: CKRecord?
        do {
            existing = try await db.record(for: CloudQuotaRecord.recordID(sourceID: e.source.id))
        } catch let err as CKError where err.code == .unknownItem {
            existing = nil
        } catch let err as CKError where err.code == .zoneNotFound {
            zoneReady = false
            try await ensureZone()
            existing = nil
        } catch {
            throw CloudPublishFailure(stage: .fetchRecord, underlying: error)
        }
        do {
            if let existing {
                try CloudQuotaRecord.fill(existing, with: e)
                return existing
            }
            return try CloudQuotaRecord.makeRecord(e)
        } catch {
            throw CloudPublishFailure(stage: .encodeRecord, underlying: error)
        }
    }

    // MARK: subscribe / fetch (iPhone)

    /// A silent-push subscription on the private database, so a Mac publish wakes the phone (best effort:
    /// iOS throttles silent pushes; foreground and background-refresh fetches cover the rest).
    public func ensureSubscription() async throws {
        let sub = CKDatabaseSubscription(subscriptionID: CloudQuotaRecord.subscriptionID)
        let info = CKSubscription.NotificationInfo()
        info.shouldSendContentAvailable = true
        sub.notificationInfo = info
        _ = try await db.modifySubscriptions(saving: [sub], deleting: [])
    }

    public struct FetchResult: Sendable {
        public var envelopes: [QuotaEnvelope]
        public var rejected: [String]          // records that failed validation (e.g. newer format), reasons only
        public var newToken: Data?
        public var zoneNotFound: Bool

        public init(envelopes: [QuotaEnvelope], rejected: [String], newToken: Data?, zoneNotFound: Bool = false) {
            self.envelopes = envelopes; self.rejected = rejected; self.newToken = newToken
            self.zoneNotFound = zoneNotFound
        }
    }

    /// Changes in the quota zone since `token` (nil = everything). A token the server no longer accepts is
    /// dropped and the zone is read in full.
    public func fetchChanges(since token: Data?) async throws -> FetchResult {
        let prior = token.flatMap { try? NSKeyedUnarchiver.unarchivedObject(ofClass: CKServerChangeToken.self, from: $0) }
        do {
            return try await fetch(prior)
        } catch let err as CKError where err.code == .changeTokenExpired {
            return try await fetch(nil)
        } catch let err as CKError where err.code == .zoneNotFound {
            return FetchResult(envelopes: [], rejected: [], newToken: nil, zoneNotFound: true) // no Mac has published yet
        }
    }

    private func fetch(_ token: CKServerChangeToken?) async throws -> FetchResult {
        var envelopes: [QuotaEnvelope] = [], rejected: [String] = []
        var current = token
        var more = true
        while more {
            let r = try await db.recordZoneChanges(inZoneWith: CloudQuotaRecord.zoneID, since: current)
            for (_, result) in r.modificationResultsByID {
                guard case .success(let mod) = result else { continue }
                do { envelopes.append(try CloudQuotaRecord.envelope(from: mod.record)) }
                catch { rejected.append(String(describing: error)) }
            }
            current = r.changeToken
            more = r.moreComing
        }
        let data = current.flatMap { try? NSKeyedArchiver.archivedData(withRootObject: $0, requiringSecureCoding: true) }
        return FetchResult(envelopes: envelopes, rejected: rejected, newToken: data)
    }

    // MARK: companion-to-Mac provider commands (dedicated `LimitBarCommands` zone)

    public func ensureCommandZone() async throws {
        if commandZoneReady { return }
        let zone = CKRecordZone(zoneID: CloudCommandRecord.zoneID)
        do {
            let (results, _) = try await db.modifyRecordZones(saving: [zone], deleting: [])
            try CloudPublishFailure.requireResult(results, for: zone.zoneID)
        } catch {
            throw CloudPublishFailure(stage: .ensureZone, underlying: error)
        }
        commandZoneReady = true
    }

    /// Saves a companion device's pending enable/reconnect command batch to the user's private database.
    public func publishCommands(_ batch: ProviderCommandBatch) async throws {
        try await ensureCommandZone()
        let recordID = CloudCommandRecord.recordID(deviceID: batch.deviceID)
        var existing: CKRecord?
        do {
            existing = try await db.record(for: recordID)
        } catch let err as CKError where err.code == .unknownItem {
            existing = nil
        } catch let err as CKError where err.code == .zoneNotFound {
            commandZoneReady = false
            try await ensureCommandZone()
            existing = nil
        } catch {
            throw CloudPublishFailure(stage: .fetchRecord, underlying: error)
        }
        let record: CKRecord
        do {
            if let existing {
                try CloudCommandRecord.fill(existing, with: batch)
                record = existing
            } else {
                record = try CloudCommandRecord.makeRecord(batch)
            }
        } catch {
            throw CloudPublishFailure(stage: .encodeRecord, underlying: error)
        }
        do {
            let (saved, _) = try await db.modifyRecords(saving: [record], deleting: [], savePolicy: .changedKeys, atomically: true)
            try CloudPublishFailure.requireResult(saved, for: record.recordID)
        } catch {
            throw CloudPublishFailure(stage: .saveRecord, underlying: error)
        }
    }

    /// Fetches all non-expired provider command batches from companion devices.
    public func fetchCommands() async throws -> [ProviderCommandBatch] {
        do {
            var batches: [ProviderCommandBatch] = []
            var current: CKServerChangeToken? = nil
            var more = true
            while more {
                let r = try await db.recordZoneChanges(inZoneWith: CloudCommandRecord.zoneID, since: current)
                for (_, result) in r.modificationResultsByID {
                    guard case .success(let mod) = result else { continue }
                    if let batch = try? CloudCommandRecord.batch(from: mod.record) {
                        batches.append(batch.pruningExpired())
                    }
                }
                current = r.changeToken
                more = r.moreComing
            }
            return batches
        } catch let err as CKError where err.code == .zoneNotFound {
            return []
        }
    }
}
