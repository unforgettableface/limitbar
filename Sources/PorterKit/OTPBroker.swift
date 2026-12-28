import Foundation

public struct RawOTPCandidate: Sendable, Equatable {
    public var channel: OTPChannel
    public var messageID: String
    public var rowID: Int64?
    public var receivedAt: Date
    public var senderDomain: String?
    public var senderBrand: String?
    public var recipientCommitment: String
    public var code: String

    public init(
        channel: OTPChannel,
        messageID: String,
        rowID: Int64? = nil,
        receivedAt: Date,
        senderDomain: String? = nil,
        senderBrand: String? = nil,
        recipientCommitment: String,
        code: String
    ) {
        self.channel = channel
        self.messageID = messageID
        self.rowID = rowID
        self.receivedAt = receivedAt
        self.senderDomain = senderDomain
        self.senderBrand = senderBrand
        self.recipientCommitment = recipientCommitment
        self.code = code
    }
}

public struct ChallengeTicket: Sendable, Equatable {
    public var sessionID: String
    public var destination: String
    public var accountCommitment: String
    public var expectedRecipientCommitment: String
    public var channel: OTPChannel
    public var senderDomains: [String]
    public var brandKeywords: [String]
    public var baselineRowID: Int64?
    public var baselineMessageIDs: Set<String>
    public var issuedAt: Date
    public var ttl: TimeInterval

    public init(
        sessionID: String,
        destination: String,
        accountCommitment: String,
        expectedRecipientCommitment: String,
        channel: OTPChannel,
        senderDomains: [String],
        brandKeywords: [String],
        baselineRowID: Int64? = nil,
        baselineMessageIDs: Set<String> = [],
        issuedAt: Date,
        ttl: TimeInterval = 300
    ) {
        self.sessionID = sessionID
        self.destination = destination
        self.accountCommitment = accountCommitment
        self.expectedRecipientCommitment = expectedRecipientCommitment
        self.channel = channel
        self.senderDomains = senderDomains.map { $0.lowercased() }
        self.brandKeywords = brandKeywords.map { $0.lowercased() }
        self.baselineRowID = baselineRowID
        self.baselineMessageIDs = baselineMessageIDs
        self.issuedAt = issuedAt
        self.ttl = ttl
    }
}

public struct BoundOTP: Sendable, Equatable {
    public var sessionID: String
    public var channel: OTPChannel
    public var code: String
    public var codeCommitment: String
    public var messageCommitment: String
    public var receivedAt: Date

    public init(
        sessionID: String,
        channel: OTPChannel,
        code: String,
        codeCommitment: String,
        messageCommitment: String,
        receivedAt: Date
    ) {
        self.sessionID = sessionID
        self.channel = channel
        self.code = code
        self.codeCommitment = codeCommitment
        self.messageCommitment = messageCommitment
        self.receivedAt = receivedAt
    }
}

public struct ArmedSubmission: Sendable, Equatable {
    public var sessionID: String
    public var codeCommitment: String
    public var messageCommitment: String
    public var fieldFingerprint: String
    public var armedAt: Date
}

public struct ConsumedCodeEntry: Codable, Sendable, Equatable {
    public var codeCommitment: String
    public var messageCommitment: String
    public var sessionID: String
    public var consumedAt: String
}

/// Persists ONLY SHA-256 commitments of consumed OTPs and message IDs (zero plaintext codes).
public protocol ConsumedCodeLedgerStore: Sendable {
    func load() -> [ConsumedCodeEntry]
    func save(_ entries: [ConsumedCodeEntry]) throws
}

public final class FileConsumedCodeLedgerStore: ConsumedCodeLedgerStore, @unchecked Sendable {
    private let fileURL: URL

    public init(fileURL: URL) {
        self.fileURL = fileURL
    }

    public func load() -> [ConsumedCodeEntry] {
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode([ConsumedCodeEntry].self, from: data) else {
            return []
        }
        return decoded
    }

    public func save(_ entries: [ConsumedCodeEntry]) throws {
        let dir = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let data = try JSONEncoder().encode(entries)
        try PorterRedactor.assertRedacted(data)
        try data.write(to: fileURL, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
    }
}

public final class InMemoryConsumedCodeLedgerStore: ConsumedCodeLedgerStore, @unchecked Sendable {
    private let lock = NSLock()
    private var entries: [ConsumedCodeEntry] = []

    public init() {}

    public func load() -> [ConsumedCodeEntry] {
        lock.lock(); defer { lock.unlock() }
        return entries
    }

    public func save(_ entries: [ConsumedCodeEntry]) throws {
        lock.lock(); defer { lock.unlock() }
        self.entries = entries
    }
}

/// Concurrency-safe challenge broker enforcing recipient binding, freshness, single-claim
/// arbitration across competing requests, immediate cancellation, and single-submission arming.
public actor OTPBroker {
    private let salt: String
    private let ledgerStore: ConsumedCodeLedgerStore
    private var activeBySession: [String: ChallengeTicket] = [:]
    private var armedBySession: [String: ArmedSubmission] = [:]
    private var claimedCommitments: [String: String] = [:] // codeCommitment -> sessionID
    private var cancelledSessions: Set<String> = []
    private var consumedEntries: [ConsumedCodeEntry]

    public init(salt: String, ledgerStore: ConsumedCodeLedgerStore = InMemoryConsumedCodeLedgerStore()) {
        self.salt = salt
        self.ledgerStore = ledgerStore
        self.consumedEntries = ledgerStore.load()
    }

    public func beginChallenge(_ ticket: ChallengeTicket) throws -> ChallengeTicket {
        if cancelledSessions.contains(ticket.sessionID) {
            throw RefusalReason.cancelled
        }

        // 1. Refuse competing requests targeting the exact same (destination, account).
        for (_, existing) in activeBySession where existing.sessionID != ticket.sessionID {
            if existing.destination.lowercased() == ticket.destination.lowercased()
                && existing.accountCommitment == ticket.accountCommitment {
                throw RefusalReason.competingRequest
            }
        }

        // 2. Refuse overlapping ambiguous OTP challenges on the same channel + sender domain/brand.
        for (_, existing) in activeBySession where existing.sessionID != ticket.sessionID {
            guard existing.channel == ticket.channel else { continue }
            let overlappingDomain = !Set(existing.senderDomains).isDisjoint(with: Set(ticket.senderDomains))
            let overlappingBrand = !Set(existing.brandKeywords).isDisjoint(with: Set(ticket.brandKeywords))
            if overlappingDomain || overlappingBrand {
                throw RefusalReason.ambiguousChallenge
            }
        }

        activeBySession[ticket.sessionID] = ticket
        return ticket
    }

    private func refreshConsumedFromLedger() {
        let onDisk = ledgerStore.load()
        for entry in onDisk where !consumedEntries.contains(where: {
            $0.codeCommitment == entry.codeCommitment && $0.messageCommitment == entry.messageCommitment
        }) {
            consumedEntries.append(entry)
        }
    }

    public func evaluateCandidate(_ candidate: RawOTPCandidate, for sessionID: String, now: Date = Date()) throws -> BoundOTP {
        refreshConsumedFromLedger()
        if cancelledSessions.contains(sessionID) {
            throw RefusalReason.cancelled
        }
        guard let ticket = activeBySession[sessionID] else {
            throw RefusalReason.cancelled
        }
        guard candidate.channel == ticket.channel else {
            throw RefusalReason.wrongRecipient
        }

        // 1. Strict recipient binding.
        guard candidate.recipientCommitment == ticket.expectedRecipientCommitment else {
            throw RefusalReason.wrongRecipient
        }

        // 2. Strict sender domain / brand attribution.
        let senderDomainMatch: Bool = {
            guard !ticket.senderDomains.isEmpty else { return true }
            guard let dom = candidate.senderDomain?.lowercased(), !dom.isEmpty else { return false }
            return ticket.senderDomains.contains { expected in
                dom == expected || dom.hasSuffix(".\(expected)")
            }
        }()
        let senderBrandMatch: Bool = {
            guard !ticket.brandKeywords.isEmpty else { return true }
            let brandText = [candidate.senderBrand, candidate.senderDomain].compactMap { $0?.lowercased() }.joined(separator: " ")
            return ticket.brandKeywords.contains { brandText.contains($0) }
        }()
        if candidate.channel == .email {
            guard senderDomainMatch else { throw RefusalReason.wrongRecipient }
        } else {
            guard senderDomainMatch || senderBrandMatch else { throw RefusalReason.wrongRecipient }
        }

        // 3. Strict freshness & baseline checks (stale code refusal).
        if let rowID = candidate.rowID, let baseline = ticket.baselineRowID, rowID <= baseline {
            throw RefusalReason.staleCode
        }
        if ticket.baselineMessageIDs.contains(candidate.messageID) {
            throw RefusalReason.staleCode
        }
        if candidate.receivedAt < ticket.issuedAt.addingTimeInterval(-5) {
            throw RefusalReason.staleCode
        }
        if now.timeIntervalSince(candidate.receivedAt) > ticket.ttl {
            throw RefusalReason.staleCode
        }

        // 4. Validate OTP shape (4-8 digits).
        let cleanCode = candidate.code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard cleanCode.range(of: #"^\d{4,8}$"#, options: .regularExpression) != nil else {
            throw RefusalReason.staleCode
        }

        let codeCommitment = PorterRedactor.commitment(namespace: "otp", salt: salt, secret: "\(ticket.destination):\(cleanCode)")
        let messageCommitment = PorterRedactor.commitment(namespace: "msg", salt: salt, secret: "\(candidate.channel.rawValue):\(candidate.messageID)")

        // 5. Anti-replay & single-claim CAS across all sessions.
        if let owner = claimedCommitments[codeCommitment], owner != sessionID {
            throw RefusalReason.competingRequest
        }
        if consumedEntries.contains(where: { $0.codeCommitment == codeCommitment || $0.messageCommitment == messageCommitment }) {
            throw RefusalReason.duplicateSubmission
        }

        claimedCommitments[codeCommitment] = sessionID
        return BoundOTP(
            sessionID: sessionID,
            channel: candidate.channel,
            code: cleanCode,
            codeCommitment: codeCommitment,
            messageCommitment: messageCommitment,
            receivedAt: candidate.receivedAt
        )
    }

    public func armSubmission(boundOTP: BoundOTP, fieldFingerprint: String, now: Date = Date()) throws -> ArmedSubmission {
        refreshConsumedFromLedger()
        if cancelledSessions.contains(boundOTP.sessionID) {
            throw RefusalReason.cancelled
        }
        guard activeBySession[boundOTP.sessionID] != nil else {
            throw RefusalReason.cancelled
        }
        if armedBySession[boundOTP.sessionID] != nil {
            throw RefusalReason.duplicateSubmission
        }
        if consumedEntries.contains(where: {
            $0.codeCommitment == boundOTP.codeCommitment || $0.messageCommitment == boundOTP.messageCommitment
        }) {
            throw RefusalReason.duplicateSubmission
        }

        let armed = ArmedSubmission(
            sessionID: boundOTP.sessionID,
            codeCommitment: boundOTP.codeCommitment,
            messageCommitment: boundOTP.messageCommitment,
            fieldFingerprint: fieldFingerprint,
            armedAt: now
        )
        armedBySession[boundOTP.sessionID] = armed
        consumedEntries.append(ConsumedCodeEntry(
            codeCommitment: boundOTP.codeCommitment,
            messageCommitment: boundOTP.messageCommitment,
            sessionID: boundOTP.sessionID,
            consumedAt: PorterDateFormat.iso8601(now)
        ))
        // Keep last 500 commitments so ledger stays bounded.
        if consumedEntries.count > 500 {
            consumedEntries.removeFirst(consumedEntries.count - 500)
        }
        try? ledgerStore.save(consumedEntries)
        return armed
    }

    public func checkNotCancelled(_ sessionID: String) throws {
        if cancelledSessions.contains(sessionID) {
            throw RefusalReason.cancelled
        }
    }

    public func isArmed(_ sessionID: String) -> Bool {
        armedBySession[sessionID] != nil
    }

    public func cancel(_ sessionID: String) {
        cancelledSessions.insert(sessionID)
        activeBySession.removeValue(forKey: sessionID)
        claimedCommitments = claimedCommitments.filter { $0.value != sessionID }
    }

    public func finish(_ sessionID: String) {
        activeBySession.removeValue(forKey: sessionID)
        claimedCommitments = claimedCommitments.filter { $0.value != sessionID }
    }

    public static func extractOTPCode(from text: String) -> String? {
        // Prioritize explicit verification/security/passcode context first (both keyword-before-code and code-before-keyword).
        let patterns = [
            #"(?i)(?:verification|security|log[- ]?in|sign[- ]?in|one[- ]?time|passcode|otp)[^0-9]{0,28}\b(\d{6,8})\b"#,
            #"(?i)\b(\d{6,8})\b[^0-9\n]{0,36}\b(?:verification|security|log[- ]?in|sign[- ]?in|one[- ]?time|passcode|otp|code)\b"#,
            #"(?i)\bcode\s*(?:is|:)?\s*(\d{6,8})\b"#,
            #"\b(\d{6})\b"#,
        ]
        for pattern in patterns {
            if let regex = try? NSRegularExpression(pattern: pattern),
               let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
               match.numberOfRanges >= 2,
               let r = Range(match.range(at: 1), in: text) {
                return String(text[r])
            }
        }
        return nil
    }
}
