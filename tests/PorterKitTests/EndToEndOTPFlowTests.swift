import Foundation
import Testing
@testable import PorterKit

@Suite("End-to-End Engine Flows (Email OTP, Messages OTP, Device Auth)")
struct EndToEndOTPFlowTests {
    @Test func emailOTPFlowRejectsStaleCodeBindsFreshCodeFillsOnceAndRedactsReceipt() async throws {
        let tmp = makeTempPorterDir()
        defer { try? FileManager.default.removeItem(at: tmp) }
        let vault = PorterVault(baseDirectory: tmp, keychain: InMemoryKeychainStore())
        _ = try await vault.enrollAccount(alias: "work-email", kind: "email", rawIdentifier: "owner@example.com")
        let salt = await vault.salt
        let recip = PorterRedactor.commitment(namespace: "acct", salt: salt, secret: "owner@example.com")
        let broker = OTPBroker(salt: salt)

        let now = Date()
        let stale = RawOTPCandidate(
            channel: .email, messageID: "old-1", receivedAt: now.addingTimeInterval(-60),
            senderDomain: "vercel.com", senderBrand: "vercel", recipientCommitment: recip, code: "111111"
        )
        let fresh = RawOTPCandidate(
            channel: .email, messageID: "new-2", receivedAt: now.addingTimeInterval(2),
            senderDomain: "vercel.com", senderBrand: "vercel", recipientCommitment: recip, code: "648291"
        )
        let emailSource = FakeOTPSource(channel: .email, baselineIDs: ["old-1"], candidates: [stale, fresh])
        let otpObs = SurfaceObservation(
            appBundleID: "local.porter.webkit", appName: "Porter Auth Window", windowTitle: "Vercel Login",
            urlOrigin: "https://vercel.com", urlPath: "/login",
            pageText: "Check your email and enter your 6-digit security code",
            elements: [
                SurfaceElement(role: "AXTextField", label: "Verification code", autocomplete: "one-time-code"),
                SurfaceElement(role: "AXButton", label: "Continue"),
            ]
        )
        let authedObs = SurfaceObservation(
            appBundleID: "local.porter.webkit", appName: "Porter Auth Window", windowTitle: "Dashboard – Vercel",
            urlOrigin: "https://vercel.com", urlPath: "/dashboard",
            pageText: "Overview Projects Account Settings"
        )
        let driver = FakeSurfaceDriver(observations: [otpObs, authedObs])
        let engine = PorterEngine(vault: vault, otpBroker: broker, surfaceDriver: driver, emailSource: emailSource)

        let res = await engine.authenticate(AuthenticateRequest(
            callerAgent: "test-agent", destination: "https://vercel.com", accountAlias: "work-email", otpTimeoutSeconds: 10
        ))
        #expect(res.status == .authenticated)
        #expect(res.challengeKind == .emailOTP)
        #expect(res.resumeToken?.hasPrefix("prt_res_") == true)
        #expect(driver.fillLog.count == 1)
        #expect(driver.fillLog.first?.1 == "648291")

        let receipt = try #require(await vault.loadReceipt(id: res.receiptID))
        #expect(receipt.singleSubmissionArmed == true)
        #expect(receipt.otpChannel == .email)
        let receiptData = try JSONEncoder().encode(receipt)
        try PorterRedactor.assertRedacted(receiptData, knownSecrets: ["648291", "111111"])
    }

    @Test func messagesOTPFlowRejectsWrongRecipientAndAuthenticatesOnFreshSMS() async throws {
        let tmp = makeTempPorterDir()
        defer { try? FileManager.default.removeItem(at: tmp) }
        let vault = PorterVault(baseDirectory: tmp, keychain: InMemoryKeychainStore())
        _ = try await vault.enrollAccount(alias: "owner-phone", kind: "phone", rawIdentifier: "+15551234567")
        let salt = await vault.salt
        let recip = PorterRedactor.commitment(namespace: "acct", salt: salt, secret: "+15551234567")
        let wrongRecip = PorterRedactor.commitment(namespace: "acct", salt: salt, secret: "+15559990000")
        let broker = OTPBroker(salt: salt)

        let now = Date()
        let wrong = RawOTPCandidate(
            channel: .messages, messageID: "sms-501", rowID: 501, receivedAt: now.addingTimeInterval(1),
            senderBrand: "ring", recipientCommitment: wrongRecip, code: "000111"
        )
        let good = RawOTPCandidate(
            channel: .messages, messageID: "sms-502", rowID: 502, receivedAt: now.addingTimeInterval(2),
            senderBrand: "ring", recipientCommitment: recip, code: "729405"
        )
        let msgSource = FakeOTPSource(channel: .messages, baselineRowID: 500, candidates: [wrong, good])
        let smsObs = SurfaceObservation(
            appBundleID: "com.apple.Safari", appName: "Safari", windowTitle: "Ring Two-Step Verification",
            urlOrigin: "https://ring.com", urlPath: "/users/verify",
            pageText: "Enter the 6-digit verification code sent via text message to your phone ending in 67",
            elements: [
                SurfaceElement(role: "AXTextField", label: "Verification code", autocomplete: "one-time-code"),
                SurfaceElement(role: "AXButton", label: "Verify"),
            ]
        )
        let authedObs = SurfaceObservation(
            appBundleID: "com.apple.Safari", appName: "Safari", windowTitle: "Ring Control Center",
            urlOrigin: "https://ring.com", urlPath: "/account",
            pageText: "Control Center Devices Account Settings Sign Out"
        )
        let driver = FakeSurfaceDriver(observations: [smsObs, authedObs])
        let engine = PorterEngine(vault: vault, otpBroker: broker, surfaceDriver: driver, messagesSource: msgSource)

        let res = await engine.authenticate(AuthenticateRequest(
            callerAgent: "test-agent", destination: "https://ring.com", accountAlias: "owner-phone", otpTimeoutSeconds: 10
        ))
        #expect(res.status == .authenticated)
        #expect(res.challengeKind == .smsIMessageOTP)
        #expect(driver.fillLog.count == 1)
        #expect(driver.fillLog.first?.1 == "729405")

        let receipt = try #require(await vault.loadReceipt(id: res.receiptID))
        let receiptData = try JSONEncoder().encode(receipt)
        try PorterRedactor.assertRedacted(receiptData, knownSecrets: ["729405", "000111", "+15551234567"])
    }

    @Test func deviceAuthorizationStopsOnNewGrantThenResumesAfterOwnerApprovalWithKeychainStorage() async throws {
        let tmp = makeTempPorterDir()
        defer { try? FileManager.default.removeItem(at: tmp) }
        let keychain = InMemoryKeychainStore()
        let vault = PorterVault(baseDirectory: tmp, keychain: keychain)
        let broker = OTPBroker(salt: await vault.salt)

        let deviceEntryObs = SurfaceObservation(
            appBundleID: "com.google.Chrome", appName: "Google Chrome", windowTitle: "Device Activation",
            urlOrigin: "https://github.com", urlPath: "/login/device",
            pageText: "Device Activation Enter the code displayed on your device",
            elements: [
                SurfaceElement(role: "AXTextField", label: "Code"),
                SurfaceElement(role: "AXButton", label: "Continue"),
            ]
        )
        let consentObs = SurfaceObservation(
            appBundleID: "com.google.Chrome", appName: "Google Chrome", windowTitle: "Authorize Public Paper",
            urlOrigin: "https://github.com", urlPath: "/login/device/confirmation",
            pageText: "Authorize Public Paper wants to access your account",
            elements: [SurfaceElement(role: "AXButton", label: "Authorize Public Paper")],
            requestedScopes: ["read:user"],
            targetAppName: "Public Paper"
        )
        let driver = FakeSurfaceDriver(observations: [deviceEntryObs, consentObs, consentObs])
        let fakeIssuedToken = "pp_" + "VerifiedSecret" + "9876543210"
        let device = FakeDeviceAuthClient(
            initResponse: DeviceAuthInitResponse(
                deviceCode: "dev-code-secret-99", userCode: "ABCD-5678",
                verificationURI: "https://github.com/login/device", interval: 1
            ),
            pollSequence: [.pending, .approved(token: fakeIssuedToken)],
            readback: ReadbackProof(verified: true, surface: "authenticated_http_readback", statusSummary: "HTTP 200", metadata: ["active_token_id": "tok_1"])
        )
        let engine = PorterEngine(vault: vault, otpBroker: broker, surfaceDriver: driver, deviceClient: device)

        // 1. Agent call MUST halt at human_required on new_access_grant after entering user_code.
        let paused = await engine.authenticate(AuthenticateRequest(callerAgent: "research-agent", destination: "https://publicpaper.org"))
        #expect(paused.status == .humanRequired)
        #expect(paused.grantClassification == .newAccessGrant)
        #expect(paused.refusalReason == .newAccessGrantRequiresHuman)
        #expect(driver.fillLog.first?.1 == "ABCD-5678")

        // 2. Owner approves strictly within read-only scope -> auto-resumes, stores in Keychain, closes tab, returns resume_token.
        let resumed = await engine.ownerApprovePreparedStep(sessionID: paused.sessionID, maxAllowedScopes: ["read:user", "user:email"])
        #expect(resumed.status == .authenticated)
        #expect(resumed.resumeToken?.hasPrefix("prt_res_") == true)
        #expect(resumed.readback?.verified == true)
        #expect(driver.closedTabs.count == 1)
        #expect(keychain.getSecret(service: "local.porter.vault.publicpaper.org", account: "default") == fakeIssuedToken)
        #expect(keychain.getSecret(service: "local.porter.ephemeral.device", account: paused.sessionID) == nil)

        // Ensure neither live result nor persisted receipt contains raw token or codes (and receipt has no signed resume token).
        let resData = try JSONEncoder().encode(resumed)
        try PorterRedactor.assertRedacted(resData, knownSecrets: [fakeIssuedToken, "dev-code-secret-99", "ABCD-5678"], allowScopedResumeToken: true)
        let receipt = try #require(await vault.loadReceipt(id: resumed.receiptID))
        let receiptData = try JSONEncoder().encode(receipt)
        try PorterRedactor.assertRedacted(receiptData, knownSecrets: [fakeIssuedToken, "dev-code-secret-99", "ABCD-5678"])
    }

    @Test func deviceAuthorizationHandlesPreConfirmationContinueBeforeUserCode() async throws {
        let tmp = makeTempPorterDir()
        defer { try? FileManager.default.removeItem(at: tmp) }
        let vault = PorterVault(baseDirectory: tmp, keychain: InMemoryKeychainStore())
        let broker = OTPBroker(salt: await vault.salt)

        let preConfirmObs = SurfaceObservation(
            appBundleID: "com.google.Chrome", appName: "Google Chrome", windowTitle: "Device Activation",
            urlOrigin: "https://github.com", urlPath: "/login/device",
            pageText: "Device Activation Continue as owner-handle",
            elements: [SurfaceElement(role: "AXButton", label: "Continue")]
        )
        let deviceEntryObs = SurfaceObservation(
            appBundleID: "com.google.Chrome", appName: "Google Chrome", windowTitle: "Device Activation",
            urlOrigin: "https://github.com", urlPath: "/login/device",
            pageText: "Device Activation Enter the code displayed on your device",
            elements: [
                SurfaceElement(role: "AXTextField", label: "Code"),
                SurfaceElement(role: "AXButton", label: "Continue"),
            ]
        )
        let consentObs = SurfaceObservation(
            appBundleID: "com.google.Chrome", appName: "Google Chrome", windowTitle: "Authorize Public Paper",
            urlOrigin: "https://github.com", urlPath: "/login/device/confirmation",
            pageText: "Authorize Public Paper wants to access your account",
            elements: [SurfaceElement(role: "AXButton", label: "Authorize Public Paper")],
            requestedScopes: ["read:user"],
            targetAppName: "Public Paper"
        )
        let driver = FakeSurfaceDriver(observations: [preConfirmObs, deviceEntryObs, consentObs])
        let device = FakeDeviceAuthClient(
            initResponse: DeviceAuthInitResponse(
                deviceCode: "dev-code-2", userCode: "WXYZ-1234",
                verificationURI: "https://github.com/login/device", interval: 1
            ),
            pollSequence: [.pending],
            readback: ReadbackProof(verified: true, surface: "authenticated_http_readback", statusSummary: "HTTP 200")
        )
        let engine = PorterEngine(vault: vault, otpBroker: broker, surfaceDriver: driver, deviceClient: device)
        let paused = await engine.authenticate(AuthenticateRequest(callerAgent: "research-agent", destination: "https://publicpaper.org"))
        #expect(paused.status == .humanRequired)
        #expect(paused.grantClassification == .newAccessGrant)
        #expect(driver.clickLog.count == 2)
        #expect(driver.fillLog.first?.1 == "WXYZ-1234")
    }

    #if os(macOS)
    @Test func messagesRecipientNormalizationMatchesPhoneAndEmailFormats() {
        #expect(MessagesOTPLiveSource.normalizeRecipient("+1 (555) 123-4567") == "+15551234567")
        #expect(MessagesOTPLiveSource.normalizeRecipient("555-123-4567") == "+15551234567")
        #expect(MessagesOTPLiveSource.normalizeRecipient("15551234567") == "+15551234567")
        #expect(MessagesOTPLiveSource.normalizeRecipient("  Owner@" + "Example.COM ") == "owner@example.com")
    }
    #endif
}
