import Foundation
import Testing
@testable import PorterKit

@Suite("Google Takeout & Signed-Link Redaction")
struct GoogleTakeoutAndRedactionTests {
    @Test("Redactor scrubs and rejects signed cloud URLs, auth query params, and grouped 10-digit security codes")
    func signedURLsAndSecurityCodesRedacted() {
        let samples: [(String, String)] = [
            ("storage_url", #"{"url":"https://storage.googleapis.com/takeout-bucket/part1.zip?GoogleAccessId=svc&Signature=abc123"}"#),
            ("takeout_download_url", #"{"url":"https://takeout-download.usercontent.google.com/download/archive?j=123&auth=secret"}"#),
            ("google_rart_param", #"{"url":"https://accounts.google.com/v3/signin/challenge/pwd?TL=ACai2WC1FSfvNIx&rart=ANgoxcfrpRv5LPr"}"#),
            ("grouped_gco_sc", #"{"note":"Use code 12345 67890 on screen"}"#),
            ("labeled_10_digit", #"{"security_code":"1234567890"}"#),
        ]
        for (name, sample) in samples {
            #expect(throws: PorterRedactionError.self, "Expected assertRedacted to reject \(name)") {
                try PorterRedactor.assertRedacted(Data(sample.utf8))
            }
            let scrubbed = PorterRedactor.redact(sample)
            #expect(
                (try? PorterRedactor.assertRedacted(Data(scrubbed.utf8))) != nil,
                "Expected scrubbed output for \(name) to pass assertRedacted: \(scrubbed)"
            )
        }
    }

    @Test("Multi-origin capability never marks secondary identity origin authenticated")
    func multiOriginPrimaryGuard() {
        let cap = ProviderCapabilityRegistry.resolve(destination: "https://takeout.google.com/manage/archive/04c5b246-9a29-4092-9a46-da0680a3cd69")
        #expect(cap.id == "google.takeout")
        #expect(cap.isOriginAllowed("https://accounts.google.com"))
        #expect(cap.isOriginAllowed("https://g.co"))
        #expect(cap.isOriginAllowed("https://myaccount.google.com"))

        // Even if authenticated marker words appear on accounts.google.com, classifier must NOT return .authenticated.
        let secondaryObs = SurfaceObservation(
            appBundleID: "com.google.Chrome",
            appName: "Google Chrome",
            windowTitle: "Sign in - Google Accounts",
            urlOrigin: "https://accounts.google.com",
            urlPath: "/v3/signin/challenge/pwd",
            pageText: "Manage exports available until next week",
            elements: []
        )
        let secondaryDecision = ChallengeClassifier.classify(observation: secondaryObs, capability: cap)
        #expect(secondaryDecision.authState != .authenticated)

        // On takeout.google.com primary origin with archive summary, classifier returns .authenticated.
        let primaryObs = SurfaceObservation(
            appBundleID: "com.google.Chrome",
            appName: "Google Chrome",
            windowTitle: "Google Takeout",
            urlOrigin: "https://takeout.google.com",
            urlPath: "/manage/archive/04c5b246-9a29-4092-9a46-da0680a3cd69",
            pageText: "Export summary Overall status: Completed Creation date: \"December 27, 2026\" Expiration date: \"January 3, 2027\" Total size of your export: 8.34 GB",
            elements: [
                SurfaceElement(role: "AXLink", label: "Download part 1 of 5", elementToken: "s1:1", inWebContent: true),
                SurfaceElement(role: "AXLink", label: "Download part 2 of 5", elementToken: "s1:2", inWebContent: true),
                SurfaceElement(role: "AXLink", label: "Download part 3 of 5", elementToken: "s1:3", inWebContent: true),
                SurfaceElement(role: "AXLink", label: "Download part 4 of 5", elementToken: "s1:4", inWebContent: true),
                SurfaceElement(role: "AXLink", label: "Download part 5 of 5", elementToken: "s1:5", inWebContent: true),
            ]
        )
        let primaryDecision = ChallengeClassifier.classify(observation: primaryObs, capability: cap)
        #expect(primaryDecision.authState == .authenticated)

        let meta = PorterEngine.extractTakeoutReadinessMetadata(from: primaryObs)
        #expect(meta["archive_id"] == "04c5b246-9a29-4092-9a46-da0680a3cd69")
        #expect(meta["parts_ready"] == "5")
        #expect(meta["total_size"] == "8.34 GB")
    }

    @Test("Google phone prompt and Account recovery pause cleanly at human_required")
    func phonePromptAndAccountRecoveryBoundaries() {
        let cap = ProviderCapabilityRegistry.resolve(destination: "google.takeout")

        let phoneObs = SurfaceObservation(
            appBundleID: "com.google.Chrome",
            appName: "Google Chrome",
            windowTitle: "2-Step Verification",
            urlOrigin: "https://accounts.google.com",
            urlPath: "/v3/signin/challenge/dp",
            pageText: "Check your iPhone. Google sent a notification to your iPhone. Tap Yes on the notification to verify it's you.",
            elements: []
        )
        let phoneDecision = ChallengeClassifier.classify(observation: phoneObs, capability: cap)
        #expect(phoneDecision.authState == .humanRequired)
        #expect(phoneDecision.challengeKind == .passkeyUserPresence)
        #expect(phoneDecision.refusalReason == .passkeyRequiresHuman)

        let recoveryObs = SurfaceObservation(
            appBundleID: "com.google.Chrome",
            appName: "Google Chrome",
            windowTitle: "Account recovery",
            urlOrigin: "https://accounts.google.com",
            urlPath: "/v3/signin/challenge/selection",
            pageText: "Account recovery Choose how you want to sign in: Get a verification code at user@example.com",
            elements: []
        )
        let recoveryDecision = ChallengeClassifier.classify(observation: recoveryObs, capability: cap)
        #expect(recoveryDecision.authState == .humanRequired)
        #expect(recoveryDecision.challengeKind == .captchaOrAccountProtection)
    }

    @Test("Google security code extraction parses grouped 10-digit g.co/sc code cleanly")
    func extractGoogleSecurityCode() {
        let extracted = PorterEngine.extractSameAccountSecurityCode(from: "Security codes Code 1: 48291 03948 Valid for 15 minutes")
        #expect(extracted?.raw == "48291 03948")
        #expect(extracted?.compact == "4829103948")
    }

    @Test("Google Takeout selection screen with only Password and Passkey pauses at human_required without Account Recovery")
    func takeoutSelectionPausesCleanlyForOwnerPresence() async {
        let dir = makeTempPorterDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let vault = PorterVault(baseDirectory: dir, keychain: InMemoryKeychainStore())
        let salt = await vault.salt
        let enrolledEmail = "takeout-user" + "@" + "example.com"
        try? await vault.enrollAccount(alias: "primary-email", kind: "email", rawIdentifier: enrolledEmail)
        let expectedCommit = PorterRedactor.commitment(namespace: "acct", salt: salt, secret: enrolledEmail)

        let cap = ProviderCapabilityRegistry.resolve(destination: "https://takeout.google.com/manage/archive/04c5b246-9a29-4092-9a46-da0680a3cd69")
        let pwdObs = SurfaceObservation(
            appBundleID: "com.google.Chrome",
            appName: "Google Chrome",
            windowTitle: "Sign in - Google Accounts",
            urlOrigin: "https://accounts.google.com",
            urlPath: "/v3/signin/challenge/pwd",
            pageText: "To continue, first verify it’s you",
            elements: [
                SurfaceElement(role: "AXTextField", label: "Enter your password", elementToken: "s1:21", inWebContent: true),
                SurfaceElement(role: "AXButton", label: "Next", elementToken: "s1:24", inWebContent: true),
                SurfaceElement(role: "AXButton", label: "Try another way", elementToken: "s1:25", inWebContent: true),
            ],
            detectedAccountCommitment: expectedCommit
        )
        let selectionDecision = ChallengeClassifier.classify(
            observation: SurfaceObservation(
                appBundleID: "com.google.Chrome",
                appName: "Google Chrome",
                windowTitle: "Hi User",
                urlOrigin: "https://accounts.google.com",
                urlPath: "/v3/signin/challenge/selection",
                pageText: "Choose how you want to sign in: Enter your password Use your passkey Try another way",
                elements: [
                    SurfaceElement(role: "AXLink", label: "Enter your password", elementToken: "s2:22", inWebContent: true),
                    SurfaceElement(role: "AXLink", label: "Use your passkey", elementToken: "s2:24", inWebContent: true),
                    SurfaceElement(role: "AXLink", label: "Try another way", elementToken: "s2:26", inWebContent: true),
                ],
                detectedAccountCommitment: expectedCommit
            ),
            capability: cap,
            expectedAccountCommitment: expectedCommit
        )
        #expect(selectionDecision.authState == .challengeActive)
        #expect(selectionDecision.challengeKind == .otherInteractive)

        let pwdDecision = ChallengeClassifier.classify(observation: pwdObs, capability: cap, expectedAccountCommitment: expectedCommit)
        #expect(pwdDecision.authState == .challengeActive)
        #expect(pwdDecision.challengeKind == .passwordKeychain)
    }

    @Test("Non-biometric macOS Passkey Continue sheet is active while CoreAuthUI/Touch ID stays human_required")
    func nonBiometricPasskeyVsCoreAuthBoundary() {
        let cap = ProviderCapabilityRegistry.resolve(destination: "google.takeout")

        let continueSheetObs = SurfaceObservation(
            appBundleID: "com.google.Chrome",
            appName: "Google Chrome",
            windowTitle: "Sign in - Google Accounts",
            urlOrigin: "https://accounts.google.com",
            urlPath: "/v3/signin/challenge/pk",
            pageText: "Complete sign-in using your passkey. Sign in to google.com with your passkey saved in Passwords?",
            elements: [
                SurfaceElement(role: "AXButton", label: "Cancel", elementToken: "s1:65"),
                SurfaceElement(role: "AXButton", label: "Continue", elementToken: "s1:67"),
            ]
        )
        let continueDecision = ChallengeClassifier.classify(observation: continueSheetObs, capability: cap)
        #expect(continueDecision.authState == .challengeActive)
        #expect(continueDecision.challengeKind == .passkeyUserPresence)

        let coreAuthObs = SurfaceObservation(
            appBundleID: "com.apple.CoreAuthUI",
            appName: "CoreAuthUI",
            windowTitle: "Touch ID",
            urlOrigin: "https://accounts.google.com",
            urlPath: "/v3/signin/challenge/pk",
            pageText: "Verify your identity with Touch ID to use passkey",
            elements: [
                SurfaceElement(role: "AXButton", label: "Cancel", elementToken: "s2:1"),
            ]
        )
        let coreAuthDecision = ChallengeClassifier.classify(observation: coreAuthObs, capability: cap)
        #expect(coreAuthDecision.authState == .humanRequired)
        #expect(coreAuthDecision.challengeKind == .passkeyUserPresence)
        #expect(coreAuthDecision.refusalReason == .passkeyRequiresHuman)
    }

    @Test("Scoped resume verification persists redacted 0600 receipts and honors cancellation")
    func scopedResumeVerificationPersistsRedactedReceiptsAndHonorsCancellation() async throws {
        let dir = makeTempPorterDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let vault = PorterVault(baseDirectory: dir, keychain: InMemoryKeychainStore())
        let salt = await vault.salt
        let broker = OTPBroker(salt: salt)
        let engine = PorterEngine(vault: vault, otpBroker: broker)

        let sessionID = "prt_ses_takeout_resume_test"
        let sourceReceiptID = "prt_rcpt_takeout_src_test"
        let destination = "https://takeout.google.com"
        let now = Date()
        let sourceReceipt = PorterReceipt(
            receiptID: sourceReceiptID,
            sessionID: sessionID,
            callerAgent: "pigeon",
            appBundleID: "com.google.Chrome",
            destination: destination,
            intent: .authenticate,
            grantClassification: .routineVerification,
            challengesObserved: [.existingSession],
            status: .authenticated,
            readback: ReadbackProof(
                verified: true,
                surface: "browser_native_readback",
                statusSummary: "Takeout ready",
                measuredAt: PorterDateFormat.iso8601(now),
                metadata: ["archive_id": "04c5b246-9a29-4092-9a46-da0680a3cd69", "parts_ready": "5"]
            ),
            startedAt: PorterDateFormat.iso8601(now),
            finishedAt: PorterDateFormat.iso8601(now)
        )
        try await vault.saveReceipt(sourceReceipt)
        let minted = try await vault.mintResumeToken(
            sessionID: sessionID,
            callerAgent: "pigeon",
            destination: destination,
            appBundleID: "com.google.Chrome",
            now: now
        )

        // 1. Authorized caller & destination succeeds with linked 0600 redacted receipt.
        let okRes = await engine.verifyResume(token: minted.token, callerAgent: "pigeon", destination: destination)
        #expect(okRes.valid == true)
        let okReceiptID = try #require(okRes.receiptID)
        #expect(okRes.readback?.metadata["source_receipt_id"] == sourceReceiptID)
        #expect(okRes.readback?.metadata["parts_ready"] == "5")
        let okPath = dir.appendingPathComponent("receipts/\(okReceiptID).json")
        let okData = try Data(contentsOf: okPath)
        try PorterRedactor.assertRedacted(okData, knownSecrets: [minted.token])
        let okAttrs = try FileManager.default.attributesOfItem(atPath: okPath.path)
        #expect((okAttrs[.posixPermissions] as? NSNumber)?.intValue == 0o600)

        // 2. Wrong caller fails closed and writes a redacted failed receipt.
        let wrongRes = await engine.verifyResume(token: minted.token, callerAgent: "other-agent", destination: destination)
        #expect(wrongRes.valid == false)
        #expect(wrongRes.reason == "invalid_expired_or_wrong_scope")
        let wrongReceiptID = try #require(wrongRes.receiptID)
        let wrongPath = dir.appendingPathComponent("receipts/\(wrongReceiptID).json")
        let wrongData = try Data(contentsOf: wrongPath)
        try PorterRedactor.assertRedacted(wrongData, knownSecrets: [minted.token])
        let wrongLoaded = try #require(await vault.loadReceipt(id: wrongReceiptID))
        #expect(wrongLoaded.status == .failed)

        // 3. Cancellation invalidates subsequent verifyResume calls.
        _ = await engine.cancel(sessionID: sessionID)
        let cancelledRes = await engine.verifyResume(token: minted.token, callerAgent: "pigeon", destination: destination)
        #expect(cancelledRes.valid == false)
        #expect(cancelledRes.reason == "session_cancelled")
        let cancelReceiptID = try #require(cancelledRes.receiptID)
        let cancelLoaded = try #require(await vault.loadReceipt(id: cancelReceiptID))
        #expect(cancelLoaded.status == .cancelled)
        #expect(cancelLoaded.refusalReason == .cancelled)
    }

    @Test("Ring Apple Passwords picker, non-biometric Continue sheet, and account.ring.com dashboard readback")
    func ringNonBiometricPasskeyAndDashboardReadback() {
        let cap = ProviderCapabilityRegistry.resolve(destination: "https://ring.com")
        #expect(cap.id == "ring")

        // 1. Chrome "Use a saved passkey for ring.com" picker with Apple Passwords is active (not biometric human_required).
        let pickerObs = SurfaceObservation(
            appBundleID: "com.google.Chrome",
            appName: "Google Chrome",
            windowTitle: "Welcome Back! Please Log in | Ring",
            urlOrigin: "https://ring.com",
            urlPath: "/users/sign_in",
            pageText: "Use a saved passkey for ring.com On this device",
            elements: [
                SurfaceElement(role: "AXButton", label: "Manage your passwords", elementToken: "s1:7"),
                SurfaceElement(role: "AXButton", label: "user@example.com Apple Passwords", elementToken: "s1:66"),
                SurfaceElement(role: "AXButton", label: "Cancel", elementToken: "s1:68"),
            ]
        )
        let pickerDecision = ChallengeClassifier.classify(observation: pickerObs, capability: cap)
        #expect(pickerDecision.authState == .challengeActive)
        #expect(pickerDecision.challengeKind == .passkeyUserPresence)

        // 2. macOS AuthenticationServices non-biometric shared passkey sheet ("Continue") is active even with background email field.
        let continueSheetObs = SurfaceObservation(
            appBundleID: "com.google.Chrome",
            appName: "Google Chrome",
            windowTitle: "Welcome Back! Please Log in | Ring",
            urlOrigin: "https://ring.com",
            urlPath: "/users/sign_in",
            pageText: "Sign in to “ring.com” with your shared passkey saved in “Passwords”?",
            elements: [
                SurfaceElement(role: "AXTextField", label: "Enter your email address", elementToken: "s2:21", inWebContent: true),
                SurfaceElement(role: "AXButton", label: "Cancel", elementToken: "s2:68"),
                SurfaceElement(role: "AXButton", label: "Continue", elementToken: "s2:70"),
            ]
        )
        let continueDecision = ChallengeClassifier.classify(observation: continueSheetObs, capability: cap)
        #expect(continueDecision.authState == .challengeActive)
        #expect(continueDecision.challengeKind == .passkeyUserPresence)

        // 3. Authenticated Ring dashboard on account.ring.com with Chrome's "Manage your passwords" toolbar button present.
        let dashboardObs = SurfaceObservation(
            appBundleID: "com.google.Chrome",
            appName: "Google Chrome",
            windowTitle: "Dashboard",
            urlOrigin: "https://account.ring.com",
            urlPath: "/account/dashboard",
            pageText: "Account Dashboard Your selected Ring location: Home Owner Disarmed Active Cameras 2",
            elements: [
                SurfaceElement(role: "AXButton", label: "Manage your passwords", elementToken: "s3:7"),
                SurfaceElement(role: "AXButton", label: "Your selected Ring location: Home", elementToken: "s3:17", inWebContent: true),
            ]
        )
        let dashDecision = ChallengeClassifier.classify(observation: dashboardObs, capability: cap)
        #expect(dashDecision.authState == .authenticated)
        #expect(dashDecision.challengeKind == .existingSession)

        // 4. Secondary identity origin oauth.ring.com must NOT satisfy authenticated readback.
        let oauthObs = SurfaceObservation(
            appBundleID: "com.google.Chrome",
            appName: "Google Chrome",
            windowTitle: "Dashboard",
            urlOrigin: "https://oauth.ring.com",
            urlPath: "/oauth/authorize",
            pageText: "Account Dashboard",
            elements: []
        )
        let oauthDecision = ChallengeClassifier.classify(observation: oauthObs, capability: cap)
        #expect(oauthDecision.authState != .authenticated)
    }

    @Test("Legacy PendingChallengeState JSON missing preTriggerEmailMessageIDs decodes cleanly")
    func legacyPendingChallengeStateDecodesBackwardCompatibly() throws {
        let legacyJSON = #"""
        {
          "intent": "authenticate",
          "refusalReason": "passkey_requires_human",
          "callerAgent": "pigeon",
          "capabilityID": "ring",
          "receiptID": "prt_rcpt_acf1ce4f0cec62af",
          "providerOrigin": "https://ring.com",
          "requestedScopes": ["user:email"],
          "destination": "https://ring.com",
          "challengesObserved": ["password_keychain", "passkey_user_presence"],
          "appBundleID": "com.google.Chrome",
          "accountCommitment": "sha256:b625bf8782c0f814545a5bc7bb38b4d3d11e2a4be486ae8cbe7b6bcccf94ec31",
          "sessionID": "prt_ses_2650e0ffe486423a",
          "preparedHumanStep": "Approve the passkey or Touch ID prompt in Google Chrome.",
          "trackedSurfaces": [{"identifier": "chrome:440254274:440255539", "windowID": 440254274, "kind": "chrome_tab", "tabID": 440255539}],
          "devicePollInterval": 3,
          "challengeKind": "passkey_user_presence",
          "startedAt": "2026-12-28T20:41:20.265Z",
          "updatedAt": "2026-12-28T20:41:35.846Z",
          "grantClassification": "routine_verification",
          "status": "human_required"
        }
        """#
        let decoded = try JSONDecoder().decode(PendingChallengeState.self, from: Data(legacyJSON.utf8))
        #expect(decoded.sessionID == "prt_ses_2650e0ffe486423a")
        #expect(decoded.capabilityID == "ring")
        #expect(decoded.preTriggerEmailMessageIDs.isEmpty)
        #expect(decoded.preTriggerMessagesRowID == nil)
        #expect(decoded.trackedSurfaces.count == 1)
    }
}
