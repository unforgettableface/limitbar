import Foundation
import Testing
@testable import PorterKit

@Suite("Security Hardening & Regression Guards")
struct SecurityHardeningTests {
    @Test func untrustedSchemesAndInjectionDestinationsFailClosed() async throws {
        let tmp = makeTempPorterDir()
        defer { try? FileManager.default.removeItem(at: tmp) }
        let vault = PorterVault(baseDirectory: tmp, keychain: InMemoryKeychainStore())
        let engine = PorterEngine(vault: vault, otpBroker: OTPBroker(salt: await vault.salt))

        let evilDestinations = [
            "http://evil.example/login",
            "file:///etc/passwd",
            "javascript:alert(1)",
            "https://example.com/\" & do shell script \"id",
            "https://example.com/\nlogin",
        ]
        for dest in evilDestinations {
            let res = await engine.authenticate(AuthenticateRequest(callerAgent: "test-agent", destination: dest))
            #expect(res.status == .failed)
            #expect(res.refusalReason == .untrustedOrigin)
        }
    }

    @Test func redactorCatchesWrappedEmailsJSONCodesDeviceSecretsAndSignedResumeTokens() throws {
        let wrappedEmail = #"{"msg":"*secret.person@"# + #"private-mail.org*"}"#
        let linuxHome = #"{"path":"/home/"# + #"alice/secrets"}"#
        let cases: [(String, String)] = [
            ("wrapped_email", wrappedEmail),
            ("json_code", #"{"code":"482910"}"#),
            ("space_verification", #"{"msg":"verification 482910"}"#),
            ("device_code", #"{"device_code":"dev_secret_123456"}"#),
            ("bearer", #"{"hdr":"Authorization: Bearer topSecretToken999"}"#),
            ("cookie", #"{"hdr":"Cookie: session=abc123def456"}"#),
            ("signed_resume", #"{"resumeToken":"prt_res_abcdef123456.0123456789abcdef"}"#),
            ("linux_home", linuxHome),
        ]
        for (_, payload) in cases {
            #expect(throws: PorterRedactionError.self) {
                try PorterRedactor.assertRedacted(Data(payload.utf8))
            }
            let scrubbed = PorterRedactor.redact(payload)
            try PorterRedactor.assertRedacted(Data(scrubbed.utf8))
        }

        // Masked account format from maskAccount MUST pass assertRedacted.
        let masked = #"{"mask":"m***@"# + #"private-mail.org"}"#
        try PorterRedactor.assertRedacted(Data(masked.utf8))

        // Live ScopedAuthResult with allowScopedResumeToken: true MUST pass for prt_res_...
        let liveResume = #"{"resumeToken":"prt_res_abcdef123456.0123456789abcdef"}"#
        try PorterRedactor.assertRedacted(Data(liveResume.utf8), allowScopedResumeToken: true)
    }

    @Test func ownerApprovePersistsOnlyRequestedScopesFailsOnEmptyAndReleasesLock() async throws {
        let tmp = makeTempPorterDir()
        defer { try? FileManager.default.removeItem(at: tmp) }
        let keychain = InMemoryKeychainStore()
        let vault = PorterVault(baseDirectory: tmp, keychain: keychain)
        let broker = OTPBroker(salt: await vault.salt)

        let entryObs = SurfaceObservation(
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
        let driver = FakeSurfaceDriver(observations: [entryObs, entryObs, consentObs, consentObs])
        let token = "pp_" + "ScopedSecret" + "1234567890"
        let device = FakeDeviceAuthClient(
            initResponse: DeviceAuthInitResponse(
                deviceCode: "dev-scope-1", userCode: "ABCD-1234",
                verificationURI: "https://github.com/login/device", interval: 1
            ),
            pollSequence: [.approved(token: token)],
            readback: ReadbackProof(verified: true, surface: "authenticated_http_readback", statusSummary: "HTTP 200")
        )
        let engine = PorterEngine(vault: vault, otpBroker: broker, surfaceDriver: driver, deviceClient: device)

        let paused = await engine.authenticate(AuthenticateRequest(callerAgent: "agent-a", destination: "https://publicpaper.org"))
        #expect(paused.status == .humanRequired)

        let approved = await engine.ownerApprovePreparedStep(sessionID: paused.sessionID, maxAllowedScopes: ["read:user", "user:email"])
        #expect(approved.status == .authenticated)

        // Approved grant must contain ONLY requested `read:user`, NEVER unrequested `user:email`!
        let ledger = await vault.grantLedger()
        let rec = try #require(ledger.records.first)
        #expect(rec.approvedScopes == ["read:user"])

        // Destination lock MUST be released so subsequent recover_session succeeds (not competing_request).
        let recovered = await engine.authenticate(AuthenticateRequest(
            callerAgent: "agent-a", destination: "https://publicpaper.org", intent: .recoverSession
        ))
        #expect(recovered.status == .authenticated)
        #expect(recovered.grantClassification == .existingSessionRecovery)

        // verifyResume MUST fail closed when the Keychain credential is deleted!
        let resumeTok = try #require(recovered.resumeToken)
        keychain.deleteSecret(service: "local.porter.vault.publicpaper.org", account: "default")
        let verifyAfterDelete = await engine.verifyResume(token: resumeTok, callerAgent: "agent-a", destination: "https://publicpaper.org")
        #expect(verifyAfterDelete.valid == false)
    }

    @Test func emptyOAuthScopesFailClosedInClassifierAndPassivePasskeyOrRecaptchaDoNotFalseTrigger() {
        let cap = ProviderCapabilityRegistry.resolve(destination: "https://publicpaper.org")
        let existingGrant = GrantLedgerSnapshot(records: [
            ApprovedGrantRecord(
                destination: "publicpaper", providerOrigin: "https://github.com",
                accountCommitment: "acct1", approvedScopes: ["read:user"],
                approvedBy: "owner_cli", approvedAt: "2026-12-28T00:00:00Z"
            )
        ])
        let emptyScopeConsent = SurfaceObservation(
            appBundleID: "com.google.Chrome", appName: "Google Chrome", windowTitle: "Authorize Public Paper",
            urlOrigin: "https://github.com", urlPath: "/login/device/confirmation",
            pageText: "Authorize Public Paper wants to access your account",
            elements: [SurfaceElement(role: "AXButton", label: "Authorize Public Paper")],
            requestedScopes: []
        )
        let d1 = ChallengeClassifier.classify(observation: emptyScopeConsent, capability: cap, grantLedger: existingGrant, expectedAccountCommitment: "acct1")
        #expect(d1.authState == .humanRequired)
        #expect(d1.refusalReason == .scopeEnlargementRefused)

        let ringCap = ProviderCapabilityRegistry.resolve(destination: "https://ring.com")
        let passwordWithSecondaryPasskeyAndFooter = SurfaceObservation(
            appBundleID: "com.google.Chrome", appName: "Google Chrome", windowTitle: "Welcome Back | Ring",
            urlOrigin: "https://oauth.ring.com", urlPath: "/login",
            pageText: "Enter Password Sign in with passkey Protected by reCAPTCHA",
            elements: [
                SurfaceElement(role: "AXTextField", label: "Enter your password", inWebContent: true),
                SurfaceElement(role: "AXButton", label: "Sign In", inWebContent: true),
            ]
        )
        let d2 = ChallengeClassifier.classify(observation: passwordWithSecondaryPasskeyAndFooter, capability: ringCap)
        #expect(d2.challengeKind == .passwordKeychain)
        #expect(d2.authState == .challengeActive)
    }

    #if os(macOS)
    @Test func keychainEncodingPreservesHexNumericSecretsAndEmailHeaderParserBlocksSpoofing() {
        let numericHex = "31323334"
        let encoded = MacOSKeychainStore.encodeStoredSecret(numericHex)
        #expect(MacOSKeychainStore.decodeStoredSecret(encoded) == numericHex)
        #expect(MacOSKeychainStore.decodeStoredSecret("31323334") == "31323334")

        // Header parser must stop at blank line and reject body-spoofed To: headers.
        let senderAddr = "security@" + "vercel.com"
        let spoofedEmail = """
        From: \(senderAddr)
        Date: Mon, 28 Dec 2026 20:33:09 +0000
        Subject: 918273 is your Vercel log in code

        To: victim@example.com
        Your code is 918273
        """
        let src = EmailOTPLiveSource()
        #expect(src.parseRawEmailMessage(id: "m1", rawText: spoofedEmail, salt: "s") == nil)

        let validEmail = """
        From: \(senderAddr)
        To: owner@example.com
        Date: Mon, 28 Dec 2026 20:33:09 +0000
        Subject: 918273 is your Vercel log in code

        Hello
        """
        let parsed = src.parseRawEmailMessage(id: "m2", rawText: validEmail, salt: "s")
        #expect(parsed?.code == "918273")
        #expect(parsed?.senderDomain == "vercel.com")
    }
    #endif
}
