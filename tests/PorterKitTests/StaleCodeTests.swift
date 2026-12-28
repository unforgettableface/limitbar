import Foundation
import Testing
@testable import PorterKit

@Suite("Stale Code Rejection & Fresh Binding")
struct StaleCodeTests {
    @Test func rejectsPreBaselineRowIDPreBaselineMsgIDPreChallengeTimestampAndExpiredTTLThenAcceptsFresh() async throws {
        let salt = "test-salt-stale"
        let broker = OTPBroker(salt: salt)
        let now = Date()
        let recip = PorterRedactor.commitment(namespace: "acct", salt: salt, secret: "owner@example.com")

        let ticket = ChallengeTicket(
            sessionID: "ses-stale",
            destination: "vercel",
            accountCommitment: recip,
            expectedRecipientCommitment: recip,
            channel: .messages,
            senderDomains: ["vercel.com"],
            brandKeywords: ["vercel"],
            baselineRowID: 500,
            baselineMessageIDs: ["old-msg-id"],
            issuedAt: now,
            ttl: 300
        )
        _ = try await broker.beginChallenge(ticket)

        // 1. rowID <= baselineRowID
        let oldRow = RawOTPCandidate(
            channel: .messages, messageID: "msg-500", rowID: 500,
            receivedAt: now.addingTimeInterval(1), senderBrand: "vercel",
            recipientCommitment: recip, code: "111222"
        )
        await #expect(throws: RefusalReason.staleCode) {
            _ = try await broker.evaluateCandidate(oldRow, for: ticket.sessionID, now: now.addingTimeInterval(2))
        }

        // 2. messageID present in pre-trigger baseline snapshot
        let oldMsg = RawOTPCandidate(
            channel: .messages, messageID: "old-msg-id", rowID: 501,
            receivedAt: now.addingTimeInterval(1), senderBrand: "vercel",
            recipientCommitment: recip, code: "111222"
        )
        await #expect(throws: RefusalReason.staleCode) {
            _ = try await broker.evaluateCandidate(oldMsg, for: ticket.sessionID, now: now.addingTimeInterval(2))
        }

        // 3. Timestamp before challenge issuedAt (-30s)
        let preIssued = RawOTPCandidate(
            channel: .messages, messageID: "msg-502", rowID: 502,
            receivedAt: now.addingTimeInterval(-30), senderBrand: "vercel",
            recipientCommitment: recip, code: "111222"
        )
        await #expect(throws: RefusalReason.staleCode) {
            _ = try await broker.evaluateCandidate(preIssued, for: ticket.sessionID, now: now.addingTimeInterval(2))
        }

        // 4. Expired beyond TTL (+301s)
        let expired = RawOTPCandidate(
            channel: .messages, messageID: "msg-503", rowID: 503,
            receivedAt: now.addingTimeInterval(1), senderBrand: "vercel",
            recipientCommitment: recip, code: "111222"
        )
        await #expect(throws: RefusalReason.staleCode) {
            _ = try await broker.evaluateCandidate(expired, for: ticket.sessionID, now: now.addingTimeInterval(302))
        }

        // 5. Fresh valid matching OTP -> accepted
        let fresh = RawOTPCandidate(
            channel: .messages, messageID: "msg-504", rowID: 504,
            receivedAt: now.addingTimeInterval(3), senderBrand: "vercel",
            recipientCommitment: recip, code: "739201"
        )
        let bound = try await broker.evaluateCandidate(fresh, for: ticket.sessionID, now: now.addingTimeInterval(5))
        #expect(bound.sessionID == ticket.sessionID)
        #expect(bound.code == "739201")
        #expect(bound.codeCommitment.hasPrefix("sha256:"))
    }
}
