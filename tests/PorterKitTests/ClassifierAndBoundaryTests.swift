import Foundation
import Testing
@testable import PorterKit

@Suite("Challenge Classification & Platform Safety Boundaries")
struct ClassifierAndBoundaryTests {
    @Test func distinguishesNewAccessGrantExistingSessionRecoveryAndScopeEnlargement() {
        let cap = ProviderCapabilityRegistry.resolve(destination: "https://publicpaper.org")
        let acct = "sha256:owner-commit"
        let consentObs = SurfaceObservation(
            appBundleID: "com.google.Chrome",
            appName: "Google Chrome",
            windowTitle: "Authorize Public Paper",
            urlOrigin: "https://github.com",
            urlPath: "/login/oauth/authorize",
            pageText: "Authorize Public Paper wants to access your account",
            elements: [SurfaceElement(role: "AXButton", label: "Authorize")],
            detectedAccountCommitment: acct,
            requestedScopes: ["read:user"],
            targetAppName: "Public Paper"
        )

        // 1. Empty GrantLedger -> new_access_grant requires human approval.
        let newGrant = ChallengeClassifier.classify(
            observation: consentObs, capability: cap, grantLedger: GrantLedgerSnapshot(), expectedAccountCommitment: acct
        )
        #expect(newGrant.authState == .humanRequired)
        #expect(newGrant.grantClassification == .newAccessGrant)
        #expect(newGrant.refusalReason == .newAccessGrantRequiresHuman)

        // 2. Existing GrantLedger with read:user -> existing_session_recovery.
        let ledger = GrantLedgerSnapshot(records: [
            ApprovedGrantRecord(
                destination: "publicpaper", providerOrigin: "https://github.com",
                accountCommitment: acct, approvedScopes: ["read:user"],
                approvedBy: "owner", approvedAt: "2026-12-28T00:00:00Z"
            )
        ])
        let recovery = ChallengeClassifier.classify(
            observation: consentObs, capability: cap, grantLedger: ledger, expectedAccountCommitment: acct
        )
        #expect(recovery.grantClassification == .existingSessionRecovery)
        #expect(recovery.authState == .challengeActive)

        // 3. Enlarged scopes (adds repo) -> scope_enlargement refused to auto-approve!
        var enlargedObs = consentObs
        enlargedObs.requestedScopes = ["read:user", "repo"]
        let enlarged = ChallengeClassifier.classify(
            observation: enlargedObs, capability: cap, grantLedger: ledger, expectedAccountCommitment: acct
        )
        #expect(enlarged.authState == .humanRequired)
        #expect(enlarged.grantClassification == .scopeEnlargement)
        #expect(enlarged.refusalReason == .scopeEnlargementRefused)
    }

    @Test func preservesCaptchaPasskeyAccountMismatchAndPasswordResetBoundaries() {
        let cap = ProviderCapabilityRegistry.resolve(destination: "https://vercel.com")

        // CAPTCHA
        let captcha = ChallengeClassifier.classify(
            observation: SurfaceObservation(
                appBundleID: "com.google.Chrome", appName: "Chrome",
                urlOrigin: "https://vercel.com", pageText: "Verify you are human with Cloudflare Turnstile"
            ),
            capability: cap
        )
        #expect(captcha.authState == .humanRequired)
        #expect(captcha.challengeKind == .captchaOrAccountProtection)
        #expect(captcha.refusalReason == .captchaRequiresHuman)

        // Passkey / Touch ID
        let passkey = ChallengeClassifier.classify(
            observation: SurfaceObservation(
                appBundleID: "com.apple.CoreAuthUI", appName: "CoreAuthUI",
                urlOrigin: "https://vercel.com", pageText: "Use Passkey with Touch ID to sign in"
            ),
            capability: cap
        )
        #expect(passkey.authState == .humanRequired)
        #expect(passkey.challengeKind == .passkeyUserPresence)
        #expect(passkey.refusalReason == .passkeyRequiresHuman)

        // Silent account switch refused
        let mismatch = ChallengeClassifier.classify(
            observation: SurfaceObservation(
                appBundleID: "com.google.Chrome", appName: "Chrome",
                urlOrigin: "https://vercel.com", detectedAccountCommitment: "sha256:wrong-account"
            ),
            capability: cap,
            expectedAccountCommitment: "sha256:expected-account"
        )
        #expect(mismatch.authState == .failed)
        #expect(mismatch.refusalReason == .accountMismatch)

        // Password reset forbidden
        let reset = ChallengeClassifier.classify(
            observation: SurfaceObservation(
                appBundleID: "com.google.Chrome", appName: "Chrome",
                urlOrigin: "https://vercel.com", urlPath: "/reset-password",
                pageText: "Reset your password"
            ),
            capability: cap
        )
        #expect(reset.authState == .failed)
        #expect(reset.refusalReason == .passwordResetForbidden)
    }
}
