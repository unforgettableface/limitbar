import Foundation
import Testing
@testable import PorterKit

@Suite("Wrong Recipient OTP Protection")
struct WrongRecipientTests {
    @Test func emailOTPRejectsWrongRecipientAndWrongSenderDomain() async throws {
        let salt = "test-salt-wrong-recipient"
        let broker = OTPBroker(salt: salt)
        let now = Date()
        let expectedRecip = PorterRedactor.commitment(namespace: "acct", salt: salt, secret: "owner@example.com")
        let wrongRecip = PorterRedactor.commitment(namespace: "acct", salt: salt, secret: "other@example.com")

        let ticket = ChallengeTicket(
            sessionID: "ses-wrong-email",
            destination: "vercel",
            accountCommitment: expectedRecip,
            expectedRecipientCommitment: expectedRecip,
            channel: .email,
            senderDomains: ["vercel.com"],
            brandKeywords: ["vercel"],
            issuedAt: now
        )
        _ = try await broker.beginChallenge(ticket)

        let wrongTo = RawOTPCandidate(
            channel: .email,
            messageID: "msg-1",
            receivedAt: now.addingTimeInterval(2),
            senderDomain: "vercel.com",
            senderBrand: "vercel",
            recipientCommitment: wrongRecip,
            code: "482910"
        )
        await #expect(throws: RefusalReason.wrongRecipient) {
            _ = try await broker.evaluateCandidate(wrongTo, for: ticket.sessionID, now: now.addingTimeInterval(3))
        }

        let wrongSender = RawOTPCandidate(
            channel: .email,
            messageID: "msg-2",
            receivedAt: now.addingTimeInterval(2),
            senderDomain: "phish-site.example",
            senderBrand: "other",
            recipientCommitment: expectedRecip,
            code: "482910"
        )
        await #expect(throws: RefusalReason.wrongRecipient) {
            _ = try await broker.evaluateCandidate(wrongSender, for: ticket.sessionID, now: now.addingTimeInterval(3))
        }
    }

    @Test func messagesOTPRejectsWrongRecipientAndWrongBrand() async throws {
        let salt = "test-salt-wrong-sms"
        let broker = OTPBroker(salt: salt)
        let now = Date()
        let expectedRecip = PorterRedactor.commitment(namespace: "acct", salt: salt, secret: "+15550001111")
        let wrongRecip = PorterRedactor.commitment(namespace: "acct", salt: salt, secret: "+15550002222")

        let ticket = ChallengeTicket(
            sessionID: "ses-wrong-sms",
            destination: "ring",
            accountCommitment: expectedRecip,
            expectedRecipientCommitment: expectedRecip,
            channel: .messages,
            senderDomains: ["ring.com"],
            brandKeywords: ["ring"],
            baselineRowID: 100,
            issuedAt: now
        )
        _ = try await broker.beginChallenge(ticket)

        let wrongPhone = RawOTPCandidate(
            channel: .messages,
            messageID: "sms-101",
            rowID: 101,
            receivedAt: now.addingTimeInterval(2),
            senderDomain: nil,
            senderBrand: "ring",
            recipientCommitment: wrongRecip,
            code: "654321"
        )
        await #expect(throws: RefusalReason.wrongRecipient) {
            _ = try await broker.evaluateCandidate(wrongPhone, for: ticket.sessionID, now: now.addingTimeInterval(3))
        }

        let wrongBrand = RawOTPCandidate(
            channel: .messages,
            messageID: "sms-102",
            rowID: 102,
            receivedAt: now.addingTimeInterval(2),
            senderDomain: nil,
            senderBrand: "unrelated-bank",
            recipientCommitment: expectedRecip,
            code: "654321"
        )
        await #expect(throws: RefusalReason.wrongRecipient) {
            _ = try await broker.evaluateCandidate(wrongBrand, for: ticket.sessionID, now: now.addingTimeInterval(3))
        }
    }
}
