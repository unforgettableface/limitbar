import CryptoKit
import Foundation
#if os(macOS)
import Security
#endif

public protocol KeychainStoreProtocol: Sendable {
    func setSecret(_ value: String, service: String, account: String) throws
    func getSecret(service: String, account: String) -> String?
    func deleteSecret(service: String, account: String)
}

public enum PorterKeychainError: Error, Sendable {
    case osStatus(Int32)
    case encodingFailed
}

#if os(macOS)
/// Secure macOS Keychain storage via Apple-signed `/usr/bin/security` in stdin batch mode (`-i`).
/// Secrets travel ONLY over a private pipe on stdin (never in process argv, env, plaintext files, or logs),
/// and Keychain ACLs remain bound to Apple-signed `/usr/bin/security` across ad-hoc rebuilds without modal prompts.
public final class MacOSKeychainStore: KeychainStoreProtocol, @unchecked Sendable {
    public init() {}

    private static let encodedPrefix = "porter-b64:"

    private func isValidKeychainLabel(_ s: String) -> Bool {
        !s.isEmpty && !s.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7F })
    }

    public func setSecret(_ value: String, service: String, account: String) throws {
        guard isValidKeychainLabel(service), isValidKeychainLabel(account) else {
            throw PorterKeychainError.encodingFailed
        }
        let encoded = Self.encodedPrefix + Data(value.utf8).base64EncodedString()
        let hexVal = Data(encoded.utf8).map { String(format: "%02x", $0) }.joined()
        let cmd = "add-generic-password -U -s \(quote(service)) -a \(quote(account)) -X \(hexVal)\n"
        let out = ShellHelper.run("/usr/bin/security", args: ["-i"], stdin: cmd, timeout: 8)
        guard out.status == 0 else {
            throw PorterKeychainError.osStatus(out.status)
        }
    }

    public func getSecret(service: String, account: String) -> String? {
        guard isValidKeychainLabel(service), isValidKeychainLabel(account) else { return nil }
        let out = ShellHelper.run(
            "/usr/bin/security",
            args: ["find-generic-password", "-s", service, "-a", account, "-w"],
            timeout: 8
        )
        guard out.status == 0 else { return nil }
        let raw = out.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return nil }
        return Self.decodeStoredSecret(raw)
    }

    public static func encodeStoredSecret(_ value: String) -> String {
        encodedPrefix + Data(value.utf8).base64EncodedString()
    }

    public static func decodeStoredSecret(_ raw: String) -> String {
        if raw.hasPrefix(encodedPrefix) {
            let b64 = String(raw.dropFirst(encodedPrefix.count))
            if let data = Data(base64Encoded: b64), let str = String(data: data, encoding: .utf8) {
                return str
            }
        }
        return raw
    }

    public func deleteSecret(service: String, account: String) {
        guard isValidKeychainLabel(service), isValidKeychainLabel(account) else { return }
        _ = ShellHelper.run(
            "/usr/bin/security",
            args: ["delete-generic-password", "-s", service, "-a", account],
            timeout: 8
        )
    }

    private func quote(_ s: String) -> String {
        let escaped = s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        return "\"\(escaped)\""
    }
}
#endif

public final class InMemoryKeychainStore: KeychainStoreProtocol, @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [String: String] = [:]

    public init() {}

    public func setSecret(_ value: String, service: String, account: String) throws {
        lock.lock(); defer { lock.unlock() }
        storage["\(service)|\(account)"] = value
    }

    public func getSecret(service: String, account: String) -> String? {
        lock.lock(); defer { lock.unlock() }
        return storage["\(service)|\(account)"]
    }

    public func deleteSecret(service: String, account: String) {
        lock.lock(); defer { lock.unlock() }
        storage.removeValue(forKey: "\(service)|\(account)")
    }
}

public struct EnrolledAccountMetadata: Codable, Sendable, Equatable {
    public var alias: String
    public var kind: String // email | phone | handle
    public var commitment: String
    public var mask: String
    public var enrolledAt: String
}

public struct ResumeTokenPayload: Codable, Sendable, Equatable {
    public var tokenID: String
    public var sessionID: String
    public var callerAgent: String
    public var destination: String
    public var appBundleID: String?
    public var capabilityID: String?
    public var accountCommitment: String?
    public var issuedAt: String
    public var expiresAt: String

    public init(
        tokenID: String,
        sessionID: String,
        callerAgent: String,
        destination: String,
        appBundleID: String? = nil,
        capabilityID: String? = nil,
        accountCommitment: String? = nil,
        issuedAt: String,
        expiresAt: String
    ) {
        self.tokenID = tokenID
        self.sessionID = sessionID
        self.callerAgent = callerAgent
        self.destination = destination
        self.appBundleID = appBundleID
        self.capabilityID = capabilityID
        self.accountCommitment = accountCommitment
        self.issuedAt = issuedAt
        self.expiresAt = expiresAt
    }
}

/// Durable, redacted binding behind a `prt_cnt_<id>.<sig>` continuation token. Only the token ID is
/// stored on disk; the signature is an HMAC under the Keychain-held salt and is never persisted.
public struct ContinuationTokenPayload: Codable, Sendable, Equatable {
    public var tokenID: String
    public var sessionID: String
    public var receiptID: String
    public var callID: String
    public var callerAgent: String
    /// Canonical origin (`ScopedAuthResult.destination`), never a capability alias.
    public var destination: String
    public var capabilityID: String
    public var appBundleID: String?
    public var accountAlias: String?
    public var accountCommitment: String?
    public var intent: AuthIntent
    /// Sanitized original destination (no query/fragment) used to rebuild the same call.
    public var requestDestination: String
    public var idempotencyScopeHash: String?
    public var attempt: Int
    public var issuedAt: String
    public var expiresAt: String
}

public enum ContinuationValidation: Sendable, Equatable {
    case valid(ContinuationTokenPayload)
    case refused(RefusalReason, ContinuationTokenPayload?)
}

/// Manages HMAC-signed scoped resume tokens (`prt_res_<id>.<sig>`) and Keychain-backed
/// secrets/grants/receipts. Agents never receive reusable credentials.
public actor PorterVault {
    public let baseDirectory: URL
    public let keychain: KeychainStoreProtocol
    private var hmacSalt: String

    public init(baseDirectory: URL, keychain: KeychainStoreProtocol) {
        self.baseDirectory = baseDirectory
        self.keychain = keychain
        if let existing = keychain.getSecret(service: "local.porter.internal", account: "hmac-salt"), !existing.isEmpty {
            self.hmacSalt = existing
        } else {
            let fresh = Self.randomHex(bytes: 32)
            try? keychain.setSecret(fresh, service: "local.porter.internal", account: "hmac-salt")
            self.hmacSalt = fresh
        }
    }

    public var salt: String { hmacSalt }

    public static func defaultBaseDirectory() -> URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Porter", isDirectory: true)
    }

    public func ensurePrivateDir(_ url: URL) throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    }

    // MARK: - Enrolled Account Aliases (secret in Keychain, commitment on disk)

    public func enrollAccount(alias: String, kind: String, rawIdentifier: String) throws -> EnrolledAccountMetadata {
        let cleanAlias = alias.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanKind = kind.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let cleanRaw = rawIdentifier.trimmingCharacters(in: .whitespacesAndNewlines)
        let canonical = WebIdentifierReadbackVerifier.canonicalizeIdentifier(cleanRaw, kind: cleanKind)
        try keychain.setSecret(cleanRaw, service: "local.porter.account", account: cleanAlias)
        let meta = EnrolledAccountMetadata(
            alias: cleanAlias,
            kind: cleanKind,
            commitment: PorterRedactor.commitment(namespace: "acct", salt: hmacSalt, secret: canonical),
            mask: PorterRedactor.maskAccount(cleanRaw),
            enrolledAt: PorterDateFormat.iso8601(Date())
        )
        var all = loadEnrolledAccounts()
        all.removeAll { $0.alias == cleanAlias }
        all.append(meta)
        try writePrivateJSON(all, to: baseDirectory.appendingPathComponent("accounts.json"))
        return meta
    }

    public func loadEnrolledAccounts() -> [EnrolledAccountMetadata] {
        readJSON([EnrolledAccountMetadata].self, from: baseDirectory.appendingPathComponent("accounts.json")) ?? []
    }

    public func resolveEnrolledAccountMetadata(alias: String) -> EnrolledAccountMetadata? {
        let clean = alias.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return nil }
        return loadEnrolledAccounts().first(where: { $0.alias == clean })
    }

    public static func inferIdentifierKind(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.contains("@"), !trimmed.contains(where: \.isWhitespace) {
            return "email"
        }
        let digits = trimmed.filter(\.isNumber)
        if digits.count >= 7, trimmed.allSatisfy({ $0.isNumber || "+-() .".contains($0) }) {
            return "phone"
        }
        return "handle"
    }

    public func resolveAccountSecret(alias: String) -> String? {
        keychain.getSecret(service: "local.porter.account", account: alias)
    }

    public func resolveAccountCommitment(alias: String) -> String? {
        if let meta = loadEnrolledAccounts().first(where: { $0.alias == alias }) {
            return meta.commitment
        }
        if let raw = resolveAccountSecret(alias: alias) {
            let inferred = Self.inferIdentifierKind(raw)
            let canonical = WebIdentifierReadbackVerifier.canonicalizeIdentifier(raw, kind: inferred)
            return PorterRedactor.commitment(namespace: "acct", salt: hmacSalt, secret: canonical)
        }
        return nil
    }

    // MARK: - Keychain Service Credentials (e.g. Public Paper bearer token)

    public func storeServiceCredential(_ secret: String, service: String, account: String = "default") throws {
        try keychain.setSecret(secret, service: service, account: account)
    }

    public func loadServiceCredential(service: String, account: String = "default") -> String? {
        keychain.getSecret(service: service, account: account)
    }

    // MARK: - Grant Ledger

    public func grantLedger() -> GrantLedgerSnapshot {
        let records = readJSON([ApprovedGrantRecord].self, from: baseDirectory.appendingPathComponent("grants.json")) ?? []
        return GrantLedgerSnapshot(records: records)
    }

    public func recordApprovedGrant(_ record: ApprovedGrantRecord) throws {
        var records = grantLedger().records
        records.removeAll {
            $0.destination.lowercased() == record.destination.lowercased()
                && $0.providerOrigin.lowercased() == record.providerOrigin.lowercased()
                && $0.accountCommitment == record.accountCommitment
        }
        records.append(record)
        try writePrivateJSON(records, to: baseDirectory.appendingPathComponent("grants.json"))
    }

    // MARK: - Scoped Resume Tokens

    public func mintResumeToken(
        sessionID: String,
        callerAgent: String,
        destination: String,
        appBundleID: String? = nil,
        capabilityID: String? = nil,
        accountCommitment: String? = nil,
        ttl: TimeInterval = 3600,
        now: Date = Date()
    ) throws -> (token: String, expiresAt: String) {
        let tokenID = "prt_res_\(Self.randomHex(bytes: 12))"
        let expiresAt = PorterDateFormat.iso8601(now.addingTimeInterval(ttl))
        let payload = ResumeTokenPayload(
            tokenID: tokenID,
            sessionID: sessionID,
            callerAgent: callerAgent,
            destination: destination,
            appBundleID: appBundleID,
            capabilityID: capabilityID,
            accountCommitment: accountCommitment,
            issuedAt: PorterDateFormat.iso8601(now),
            expiresAt: expiresAt
        )
        let sig = signResumePayload(payload)
        var store = loadResumeTokens()
        store[tokenID] = payload
        // Prune expired tokens
        let pruned = store.filter { (_, p) in
            guard let exp = PorterDateFormat.parseISO8601(p.expiresAt) else { return false }
            return exp > now
        }
        try writePrivateJSON(pruned, to: baseDirectory.appendingPathComponent("resume-tokens.json"))
        return ("\(tokenID).\(sig)", expiresAt)
    }

    /// Deterministically recovers an active, unexpired, caller-bound resume token after process restart
    /// without ever persisting signed tokens on disk.
    public func recoverActiveResumeToken(
        sessionID: String,
        callerAgent: String,
        destination: String,
        now: Date = Date()
    ) -> (token: String, expiresAt: String)? {
        let store = loadResumeTokens()
        let normDest = ProviderCapability.normalizeOrigin(destination)
        let destKey = normDest.isEmpty ? destination.lowercased() : normDest
        let matching = store.values
            .filter { payload in
                guard payload.sessionID == sessionID, payload.callerAgent == callerAgent else { return false }
                let normSaved = ProviderCapability.normalizeOrigin(payload.destination)
                let savedKey = normSaved.isEmpty ? payload.destination.lowercased() : normSaved
                guard savedKey == destKey else { return false }
                guard let exp = PorterDateFormat.parseISO8601(payload.expiresAt), exp > now else { return false }
                return true
            }
            .sorted { $0.expiresAt > $1.expiresAt }
        guard let payload = matching.first else { return nil }
        let sig = signResumePayload(payload)
        return ("\(payload.tokenID).\(sig)", payload.expiresAt)
    }

    public func validateResumeToken(
        _ token: String,
        callerAgent: String,
        destination: String?,
        now: Date = Date()
    ) -> ResumeTokenPayload? {
        let parts = token.split(separator: ".", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { return nil }
        let tokenID = parts[0], sig = parts[1]
        let store = loadResumeTokens()
        guard let payload = store[tokenID] else { return nil }
        guard constantTimeEqual(signResumePayload(payload), sig) else { return nil }
        guard payload.callerAgent == callerAgent else { return nil }
        if let rawDest = destination?.trimmingCharacters(in: .whitespacesAndNewlines), !rawDest.isEmpty {
            let normGiven = ProviderCapability.normalizeOrigin(rawDest)
            let normSaved = ProviderCapability.normalizeOrigin(payload.destination)
            let match = (normGiven.isEmpty ? rawDest.lowercased() : normGiven) == (normSaved.isEmpty ? payload.destination.lowercased() : normSaved)
            guard match else { return nil }
        }
        guard let exp = PorterDateFormat.parseISO8601(payload.expiresAt), exp > now else { return nil }
        return payload
    }

    private func loadResumeTokens() -> [String: ResumeTokenPayload] {
        readJSON([String: ResumeTokenPayload].self, from: baseDirectory.appendingPathComponent("resume-tokens.json")) ?? [:]
    }

    private func constantTimeEqual(_ a: String, _ b: String) -> Bool {
        let ab = Array(a.utf8), bb = Array(b.utf8)
        guard ab.count == bb.count else { return false }
        var diff: UInt8 = 0
        for i in 0..<ab.count { diff |= ab[i] ^ bb[i] }
        return diff == 0
    }

    private func signResumePayload(_ payload: ResumeTokenPayload) -> String {
        var canonical = "\(payload.tokenID)|\(payload.sessionID)|\(payload.callerAgent)|\(payload.destination)|\(payload.expiresAt)"
        if let cap = payload.capabilityID, !cap.isEmpty {
            canonical += "|cap:\(cap)"
        }
        if let acct = payload.accountCommitment, !acct.isEmpty {
            canonical += "|acct:\(acct)"
        }
        let key = SymmetricKey(data: Data(hmacSalt.utf8))
        let mac = HMAC<SHA256>.authenticationCode(for: Data(canonical.utf8), using: key)
        return mac.prefix(16).map { String(format: "%02x", $0) }.joined()
    }

    // MARK: - Bound Continuation Tokens (agent-safe durable continuation)

    public func mintContinuationToken(
        sessionID: String,
        receiptID: String,
        callID: String,
        callerAgent: String,
        destination: String,
        capabilityID: String,
        appBundleID: String?,
        accountAlias: String?,
        accountCommitment: String?,
        intent: AuthIntent,
        requestDestination: String,
        idempotencyScopeHash: String?,
        attempt: Int,
        expiresAt: Date,
        now: Date = Date()
    ) throws -> (token: String, expiresAt: String) {
        let tokenID = "prt_cnt_\(Self.randomHex(bytes: 12))"
        let payload = ContinuationTokenPayload(
            tokenID: tokenID,
            sessionID: sessionID,
            receiptID: receiptID,
            callID: callID,
            callerAgent: callerAgent,
            destination: destination,
            capabilityID: capabilityID,
            appBundleID: appBundleID,
            accountAlias: accountAlias,
            accountCommitment: accountCommitment,
            intent: intent,
            requestDestination: requestDestination,
            idempotencyScopeHash: idempotencyScopeHash,
            attempt: attempt,
            issuedAt: PorterDateFormat.iso8601(now),
            expiresAt: PorterDateFormat.iso8601(expiresAt)
        )
        var store = loadContinuations()
        store = store.filter { (_, p) in
            guard let exp = PorterDateFormat.parseISO8601(p.expiresAt) else { return false }
            return exp > now
        }
        store[tokenID] = payload
        try writePrivateJSON(store, to: baseDirectory.appendingPathComponent("continuations.json"))
        return ("\(tokenID).\(signContinuationPayload(payload))", payload.expiresAt)
    }

    /// Re-derives the caller's unexpired continuation after a restart (same pattern as resume tokens):
    /// the signature is recomputed from the Keychain salt, never read from disk.
    public func recoverActiveContinuationToken(
        sessionID: String,
        callerAgent: String,
        now: Date = Date()
    ) -> (token: String, expiresAt: String)? {
        let match = loadContinuations().values
            .filter { p in
                guard p.sessionID == sessionID, p.callerAgent == callerAgent,
                      let exp = PorterDateFormat.parseISO8601(p.expiresAt), exp > now else { return false }
                return true
            }
            .sorted { $0.expiresAt > $1.expiresAt }
            .first
        guard let payload = match else { return nil }
        return ("\(payload.tokenID).\(signContinuationPayload(payload))", payload.expiresAt)
    }

    public func validateContinuationToken(
        _ token: String,
        callerAgent: String,
        destination: String?,
        now: Date = Date()
    ) -> ContinuationValidation {
        let parts = token.trimmingCharacters(in: .whitespacesAndNewlines)
            .split(separator: ".", maxSplits: 1).map(String.init)
        guard parts.count == 2, parts[0].hasPrefix("prt_cnt_"),
              let payload = loadContinuations()[parts[0]],
              constantTimeEqual(signContinuationPayload(payload), parts[1]) else {
            return .refused(.continuationInvalid, nil)
        }
        guard payload.callerAgent == callerAgent else { return .refused(.callerMismatch, payload) }
        if let rawDest = destination?.trimmingCharacters(in: .whitespacesAndNewlines), !rawDest.isEmpty {
            // Exact canonical origin only; capability aliases are refused like porter_verify_resume.
            let given = ProviderCapability.normalizeOrigin(rawDest)
            guard !given.isEmpty, given == ProviderCapability.normalizeOrigin(payload.destination) else {
                return .refused(.destinationMismatch, payload)
            }
        }
        guard let exp = PorterDateFormat.parseISO8601(payload.expiresAt), exp > now else {
            return .refused(.sessionExpired, payload)
        }
        return .valid(payload)
    }

    public func revokeContinuationTokens(sessionID: String) {
        let store = loadContinuations()
        let kept = store.filter { $0.value.sessionID != sessionID }
        guard kept.count != store.count else { return }
        try? writePrivateJSON(kept, to: baseDirectory.appendingPathComponent("continuations.json"))
    }

    private func loadContinuations() -> [String: ContinuationTokenPayload] {
        readJSON([String: ContinuationTokenPayload].self, from: baseDirectory.appendingPathComponent("continuations.json")) ?? [:]
    }

    private func signContinuationPayload(_ p: ContinuationTokenPayload) -> String {
        let canonical = [
            "cnt.v1", p.tokenID, p.sessionID, p.receiptID, p.callID, p.callerAgent, p.destination, p.capabilityID,
            "app:\(p.appBundleID ?? "")", "alias:\(p.accountAlias ?? "")", "acct:\(p.accountCommitment ?? "")",
            "intent:\(p.intent.rawValue)", "req:\(p.requestDestination)", "idem:\(p.idempotencyScopeHash ?? "")",
            "attempt:\(p.attempt)", p.issuedAt, p.expiresAt,
        ].joined(separator: "|")
        let key = SymmetricKey(data: Data(hmacSalt.utf8))
        let mac = HMAC<SHA256>.authenticationCode(for: Data(canonical.utf8), using: key)
        return mac.prefix(16).map { String(format: "%02x", $0) }.joined()
    }

    // MARK: - Redacted Receipts

    public func saveReceipt(_ receipt: PorterReceipt, knownSecrets: [String] = []) throws {
        let dir = baseDirectory.appendingPathComponent("receipts", isDirectory: true)
        try ensurePrivateDir(dir)
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try enc.encode(receipt)
        try PorterRedactor.assertRedacted(data, knownSecrets: knownSecrets)
        let path = dir.appendingPathComponent("\(receipt.receiptID).json")
        try data.write(to: path, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: path.path)
    }

    public func loadReceipt(id: String) -> PorterReceipt? {
        guard id.range(of: #"^[A-Za-z0-9_-]{4,64}$"#, options: .regularExpression) != nil else { return nil }
        let path = baseDirectory.appendingPathComponent("receipts/\(id).json")
        return readJSON(PorterReceipt.self, from: path)
    }

    public func listReceipts() -> [PorterReceipt] {
        let dir = baseDirectory.appendingPathComponent("receipts", isDirectory: true)
        guard let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else {
            return []
        }
        return files
            .filter { $0.pathExtension == "json" }
            .compactMap { readJSON(PorterReceipt.self, from: $0) }
            .sorted { $0.finishedAt > $1.finishedAt }
    }

    private func readJSON<T: Decodable>(_ type: T.Type, from url: URL) -> T? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    private func writePrivateJSON<T: Encodable>(_ value: T, to url: URL) throws {
        try ensurePrivateDir(url.deletingLastPathComponent())
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try enc.encode(value)
        try PorterRedactor.assertRedacted(data)
        try data.write(to: url, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    public static func randomHex(bytes: Int) -> String {
        var buf = [UInt8](repeating: 0, count: bytes)
        for i in 0..<bytes { buf[i] = UInt8.random(in: 0...255) }
        return buf.map { String(format: "%02x", $0) }.joined()
    }
}
