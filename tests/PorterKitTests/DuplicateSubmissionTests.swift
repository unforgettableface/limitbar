import Foundation
import Testing
@testable import PorterKit

@Suite("Duplicate Submission & Anti-Replay Protection")
struct DuplicateSubmissionTests {
    @Test func singleArmSubmissionBlocksSecondSubmitAndMirroredOTPChannel() async throws {
        let salt = "test-salt-dup"
        let store = InMemoryConsumedCodeLedgerStore()
        let broker = OTPBroker(salt: salt, ledgerStore: store)
        let now = Date()
        let recip = PorterRedactor.commitment(namespace: "acct", salt: salt, secret: "owner@example.com")

        let ticket = ChallengeTicket(
            sessionID: "ses-dup-1", destination: "vercel", accountCommitment: recip,
            expectedRecipientCommitment: recip, channel: .email,
            senderDomains: ["vercel.com"], brandKeywords: ["vercel"], issuedAt: now
        )
        _ = try await broker.beginChallenge(ticket)
        let cand = RawOTPCandidate(
            channel: .email, messageID: "msg-dup-1", receivedAt: now.addingTimeInterval(2),
            senderDomain: "vercel.com", senderBrand: "vercel", recipientCommitment: recip, code: "904122"
        )
        let bound = try await broker.evaluateCandidate(cand, for: ticket.sessionID, now: now.addingTimeInterval(3))
        _ = try await broker.armSubmission(boundOTP: bound, fieldFingerprint: "otp-1", now: now.addingTimeInterval(3))

        // Duplicate armSubmission on the same session must be refused.
        await #expect(throws: RefusalReason.duplicateSubmission) {
            _ = try await broker.armSubmission(boundOTP: bound, fieldFingerprint: "otp-1", now: now.addingTimeInterval(4))
        }

        // Same OTP mirrored on SMS channel with a different messageID must also be refused via codeCommitment ledger.
        await broker.finish(ticket.sessionID)
        let smsTicket = ChallengeTicket(
            sessionID: "ses-dup-2", destination: "vercel", accountCommitment: recip,
            expectedRecipientCommitment: recip, channel: .messages,
            senderDomains: ["vercel.com"], brandKeywords: ["vercel"], issuedAt: now
        )
        _ = try await broker.beginChallenge(smsTicket)
        let mirrored = RawOTPCandidate(
            channel: .messages, messageID: "sms-mirror-1", rowID: 99,
            receivedAt: now.addingTimeInterval(4), senderBrand: "vercel",
            recipientCommitment: recip, code: "904122"
        )
        await #expect(throws: RefusalReason.duplicateSubmission) {
            _ = try await broker.evaluateCandidate(mirrored, for: smsTicket.sessionID, now: now.addingTimeInterval(5))
        }
    }

    @Test func idempotencyKeyPreventsDuplicateExecution() async throws {
        let tmp = makeTempPorterDir()
        defer { try? FileManager.default.removeItem(at: tmp) }
        let vault = PorterVault(baseDirectory: tmp, keychain: InMemoryKeychainStore())
        let broker = OTPBroker(salt: await vault.salt)
        let roomies = FakeRoomiesAdapter(
            reading: RoomiesCacheReading(vendor: "muse", state: "expired", measuredAt: "2026-12-25T04:23:21Z"),
            readback: ReadbackProof(verified: true, surface: "roomies_state_web", statusSummary: "ok", measuredAt: "2026-12-28T19:00:00Z")
        )
        let engine = PorterEngine(vault: vault, otpBroker: broker, roomiesAdapter: roomies)
        let req = AuthenticateRequest(
            destination: "https://muse.ai",
            appBundleID: "io.github.dancik.limitbar",
            intent: .recoverSession,
            idempotencyKey: "idem-muse-1"
        )
        let first = await engine.authenticate(req)
        let second = await engine.authenticate(req)
        #expect(first.status == .authenticated)
        #expect(second.sessionID == first.sessionID)
        #expect(roomies.reconnectCount == 1)
    }
}
