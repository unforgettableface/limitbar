import Foundation
import Testing
@testable import PorterKit

@Suite("Competing Requests & Single-Claim Arbitration")
struct CompetingRequestsTests {
    @Test func refusesSecondConcurrentChallengeForSameDestinationAndAccount() async throws {
        let salt = "test-salt-competing"
        let broker = OTPBroker(salt: salt)
        let now = Date()
        let recip = PorterRedactor.commitment(namespace: "acct", salt: salt, secret: "owner@example.com")

        let t1 = ChallengeTicket(
            sessionID: "ses-1", destination: "vercel", accountCommitment: recip,
            expectedRecipientCommitment: recip, channel: .email,
            senderDomains: ["vercel.com"], brandKeywords: ["vercel"], issuedAt: now
        )
        let t2 = ChallengeTicket(
            sessionID: "ses-2", destination: "vercel", accountCommitment: recip,
            expectedRecipientCommitment: recip, channel: .email,
            senderDomains: ["vercel.com"], brandKeywords: ["vercel"], issuedAt: now
        )

        _ = try await broker.beginChallenge(t1)
        await #expect(throws: RefusalReason.competingRequest) {
            _ = try await broker.beginChallenge(t2)
        }
    }

    @Test func refusesOverlappingSenderDomainChallengesAsAmbiguous() async throws {
        let salt = "test-salt-ambig"
        let broker = OTPBroker(salt: salt)
        let now = Date()
        let recipA = PorterRedactor.commitment(namespace: "acct", salt: salt, secret: "a@example.com")
        let recipB = PorterRedactor.commitment(namespace: "acct", salt: salt, secret: "b@example.com")

        let t1 = ChallengeTicket(
            sessionID: "ses-a", destination: "ring", accountCommitment: recipA,
            expectedRecipientCommitment: recipA, channel: .messages,
            senderDomains: ["ring.com"], brandKeywords: ["ring"], issuedAt: now
        )
        let t2 = ChallengeTicket(
            sessionID: "ses-b", destination: "ring-home", accountCommitment: recipB,
            expectedRecipientCommitment: recipB, channel: .messages,
            senderDomains: ["ring.com"], brandKeywords: ["ring"], issuedAt: now
        )

        _ = try await broker.beginChallenge(t1)
        await #expect(throws: RefusalReason.ambiguousChallenge) {
            _ = try await broker.beginChallenge(t2)
        }
    }

    @Test func atomicSingleClaimPreventsTwoSessionsUsingSameCode() async throws {
        let salt = "test-salt-cas"
        let broker = OTPBroker(salt: salt)
        let now = Date()
        let recip = PorterRedactor.commitment(namespace: "acct", salt: salt, secret: "owner@example.com")

        let t1 = ChallengeTicket(
            sessionID: "ses-first", destination: "vercel", accountCommitment: recip,
            expectedRecipientCommitment: recip, channel: .email,
            senderDomains: ["vercel.com"], brandKeywords: ["vercel"], issuedAt: now
        )
        _ = try await broker.beginChallenge(t1)
        let cand = RawOTPCandidate(
            channel: .email, messageID: "m-1", receivedAt: now.addingTimeInterval(2),
            senderDomain: "vercel.com", senderBrand: "vercel", recipientCommitment: recip, code: "842195"
        )
        let bound = try await broker.evaluateCandidate(cand, for: "ses-first", now: now.addingTimeInterval(3))
        _ = try await broker.armSubmission(boundOTP: bound, fieldFingerprint: "field-1", now: now.addingTimeInterval(3))
        await broker.finish("ses-first")

        let t2 = ChallengeTicket(
            sessionID: "ses-second", destination: "vercel", accountCommitment: recip,
            expectedRecipientCommitment: recip, channel: .email,
            senderDomains: ["vercel.com"], brandKeywords: ["vercel"], issuedAt: now
        )
        _ = try await broker.beginChallenge(t2)
        await #expect(throws: RefusalReason.duplicateSubmission) {
            _ = try await broker.evaluateCandidate(cand, for: "ses-second", now: now.addingTimeInterval(4))
        }
    }
}
