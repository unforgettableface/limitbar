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
}
