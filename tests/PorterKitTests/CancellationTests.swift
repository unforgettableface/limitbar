import Foundation
import Testing
@testable import PorterKit

@Suite("Cancellation Safety & Cleanup")
struct CancellationTests {
    @Test func cancellationPreventsClaimAndSubmissionOfLateOTP() async throws {
        let salt = "test-salt-cancel"
        let broker = OTPBroker(salt: salt)
        let now = Date()
        let recip = PorterRedactor.commitment(namespace: "acct", salt: salt, secret: "owner@example.com")

        let ticket = ChallengeTicket(
            sessionID: "ses-cancel-1", destination: "vercel", accountCommitment: recip,
            expectedRecipientCommitment: recip, channel: .email,
            senderDomains: ["vercel.com"], brandKeywords: ["vercel"], issuedAt: now
        )
        _ = try await broker.beginChallenge(ticket)
        await broker.cancel(ticket.sessionID)

        let lateValidOTP = RawOTPCandidate(
            channel: .email, messageID: "msg-late", receivedAt: now.addingTimeInterval(2),
            senderDomain: "vercel.com", senderBrand: "vercel", recipientCommitment: recip, code: "551920"
        )
        await #expect(throws: RefusalReason.cancelled) {
            _ = try await broker.evaluateCandidate(lateValidOTP, for: ticket.sessionID, now: now.addingTimeInterval(3))
        }
        #expect(await broker.isArmed(ticket.sessionID) == false)
    }

    @Test func cancellationBetweenEvaluateAndArmBlocksSubmit() async throws {
        let salt = "test-salt-cancel-2"
        let broker = OTPBroker(salt: salt)
        let now = Date()
        let recip = PorterRedactor.commitment(namespace: "acct", salt: salt, secret: "owner@example.com")

        let ticket = ChallengeTicket(
            sessionID: "ses-cancel-2", destination: "vercel", accountCommitment: recip,
            expectedRecipientCommitment: recip, channel: .email,
            senderDomains: ["vercel.com"], brandKeywords: ["vercel"], issuedAt: now
        )
        _ = try await broker.beginChallenge(ticket)
        let validOTP = RawOTPCandidate(
            channel: .email, messageID: "msg-mid", receivedAt: now.addingTimeInterval(2),
            senderDomain: "vercel.com", senderBrand: "vercel", recipientCommitment: recip, code: "391844"
        )
        let bound = try await broker.evaluateCandidate(validOTP, for: ticket.sessionID, now: now.addingTimeInterval(3))
        await broker.cancel(ticket.sessionID)

        await #expect(throws: RefusalReason.cancelled) {
            _ = try await broker.armSubmission(boundOTP: bound, fieldFingerprint: "otp-box", now: now.addingTimeInterval(4))
        }
    }

    @Test func engineCancelClosesTrackedSurfaceAndRecordsCancelledReceipt() async throws {
        let tmp = makeTempPorterDir()
        defer { try? FileManager.default.removeItem(at: tmp) }
        let vault = PorterVault(baseDirectory: tmp, keychain: InMemoryKeychainStore())
        let broker = OTPBroker(salt: await vault.salt)
        let consentObs = SurfaceObservation(
            appBundleID: "com.google.Chrome",
            appName: "Google Chrome",
            windowTitle: "Authorize Public Paper",
            urlOrigin: "https://github.com",
            urlPath: "/login/oauth/authorize",
            pageText: "Authorize Public Paper wants to access your account",
            elements: [SurfaceElement(role: "AXButton", label: "Authorize Public Paper")],
            requestedScopes: ["read:user"],
            targetAppName: "Public Paper"
        )
        let driver = FakeSurfaceDriver(observations: [consentObs])
        let device = FakeDeviceAuthClient(
            initResponse: DeviceAuthInitResponse(
                deviceCode: "dev-code-cancel-test",
                userCode: "WXYZ-1234",
                verificationURI: "https://github.com/login/device",
                interval: 2
            ),
            pollSequence: [.pending],
            readback: ReadbackProof(verified: false, surface: "http", statusSummary: "pending")
        )
        let engine = PorterEngine(vault: vault, otpBroker: broker, surfaceDriver: driver, deviceClient: device)

        let paused = await engine.authenticate(AuthenticateRequest(destination: "https://publicpaper.org"))
        #expect(paused.status == .humanRequired)
        #expect(driver.openedTabs.count == 1)
        #expect(driver.closedTabs.isEmpty)

        let cancelled = await engine.cancel(sessionID: paused.sessionID)
        #expect(cancelled.status == .cancelled)
        #expect(cancelled.refusalReason == .cancelled)
        #expect(driver.closedTabs.count == 1)
    }
}
