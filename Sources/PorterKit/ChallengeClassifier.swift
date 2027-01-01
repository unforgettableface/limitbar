import Foundation

public struct ApprovedGrantRecord: Codable, Sendable, Equatable {
    public var destination: String
    public var providerOrigin: String
    public var accountCommitment: String
    public var approvedScopes: [String]
    public var approvedBy: String
    public var approvedAt: String

    public init(
        destination: String,
        providerOrigin: String,
        accountCommitment: String,
        approvedScopes: [String],
        approvedBy: String,
        approvedAt: String
    ) {
        self.destination = destination
        self.providerOrigin = providerOrigin
        self.accountCommitment = accountCommitment
        self.approvedScopes = approvedScopes
        self.approvedBy = approvedBy
        self.approvedAt = approvedAt
    }
}

public struct GrantLedgerSnapshot: Sendable, Equatable {
    public var records: [ApprovedGrantRecord]

    public init(records: [ApprovedGrantRecord] = []) {
        self.records = records
    }

    public func matchingGrant(destination: String, providerOrigin: String, accountCommitment: String?) -> ApprovedGrantRecord? {
        let normDest = ProviderCapability.normalizeOrigin(destination)
        let destKey = normDest.isEmpty ? destination.lowercased() : normDest
        let normProv = ProviderCapability.normalizeOrigin(providerOrigin)
        let provKey = normProv.isEmpty ? providerOrigin.lowercased() : normProv
        return records.first { rec in
            let rDest = ProviderCapability.normalizeOrigin(rec.destination)
            let rProv = ProviderCapability.normalizeOrigin(rec.providerOrigin)
            let dMatch = (rDest.isEmpty ? rec.destination.lowercased() : rDest) == destKey
            let pMatch = (rProv.isEmpty ? rec.providerOrigin.lowercased() : rProv) == provKey
            let aMatch = accountCommitment == nil || rec.accountCommitment == accountCommitment
            return dMatch && pMatch && aMatch
        }
    }
}

public struct ClassificationDecision: Sendable, Equatable {
    public var authState: AuthSessionStatus
    public var challengeKind: ChallengeKind
    public var grantClassification: GrantClassification
    public var refusalReason: RefusalReason?
    public var preparedHumanStep: String?

    public init(
        authState: AuthSessionStatus,
        challengeKind: ChallengeKind,
        grantClassification: GrantClassification,
        refusalReason: RefusalReason? = nil,
        preparedHumanStep: String? = nil
    ) {
        self.authState = authState
        self.challengeKind = challengeKind
        self.grantClassification = grantClassification
        self.refusalReason = refusalReason
        self.preparedHumanStep = preparedHumanStep
    }
}

/// Pure, deterministic challenge classifier over normalized AX/WebKit/browser surface observations.
public enum ChallengeClassifier {
    public static func classify(
        observation: SurfaceObservation,
        capability: ProviderCapability,
        grantLedger: GrantLedgerSnapshot = GrantLedgerSnapshot(),
        expectedAccountCommitment: String? = nil,
        intent: AuthIntent = .authenticate
    ) -> ClassificationDecision {
        // 1. Validate origin when a URL origin is present.
        if let rawOrigin = observation.urlOrigin, !rawOrigin.isEmpty {
            let normOrigin = ProviderCapability.normalizeOrigin(rawOrigin)
            if normOrigin.isEmpty || !capability.isOriginAllowed(normOrigin) {
                return ClassificationDecision(
                    authState: .failed,
                    challengeKind: .none,
                    grantClassification: .routineVerification,
                    refusalReason: .untrustedOrigin
                )
            }
        }

        // 2. Never switch accounts silently.
        if let expected = expectedAccountCommitment,
           let detected = observation.detectedAccountCommitment,
           !expected.isEmpty, !detected.isEmpty, expected != detected {
            return ClassificationDecision(
                authState: .failed,
                challengeKind: .otherInteractive,
                grantClassification: .routineVerification,
                refusalReason: .accountMismatch
            )
        }

        let corpus = buildCorpus(observation)
        let pathLower = (observation.urlPath ?? "").lowercased()

        // 3. Password reset / account recovery mutation is strictly forbidden.
        if matchesAny(corpus, [
            "reset your password", "create a new password", "choose a new password",
            "forgot password recovery", "set new password"
        ]) || pathLower.contains("password_reset") || pathLower.contains("reset-password") {
            return ClassificationDecision(
                authState: .failed,
                challengeKind: .otherInteractive,
                grantClassification: .routineVerification,
                refusalReason: .passwordResetForbidden
            )
        }

        // 4. CAPTCHA, anti-bot, or account protection gate -> human required, NEVER bypass.
        // Ignore passive footer notices ("protected by recaptcha/hcaptcha") unless active challenge cues appear.
        let sanitizedCaptchaCorpus = corpus
            .replacingOccurrences(of: "protected by recaptcha", with: "")
            .replacingOccurrences(of: "protected by hcaptcha", with: "")
            .replacingOccurrences(of: "recaptcha privacy", with: "")
        if matchesAny(sanitizedCaptchaCorpus, [
            "verify you are human", "cloudflare turnstile", "challenges.cloudflare.com",
            "recaptcha", "hcaptcha", "altcha", "i'm not a robot", "i am not a robot",
            "complete the captcha", "security check to continue", "unusual sign-in activity",
            "account locked", "suspicious login",
            "couldn't verify it's you", "couldn’t verify it’s you", "could not verify it's you",
            "verify it's you to protect your account", "verify it’s you to protect your account"
        ]) {
            return ClassificationDecision(
                authState: .humanRequired,
                challengeKind: .captchaOrAccountProtection,
                grantClassification: .routineVerification,
                refusalReason: .captchaRequiresHuman,
                preparedHumanStep: "Complete the verification/security check in \(observation.appName) (\(PorterRedactor.redact(observation.windowTitle))); Porter will resume automatically."
            )
        }

        // 4B. Account recovery screen (e.g. Google "Account recovery" after exhausting primary verification methods).
        // Preserve account-protection boundaries and never trigger password recovery/reset flows.
        if matchesAny(corpus, ["account recovery"]) {
            return ClassificationDecision(
                authState: .humanRequired,
                challengeKind: .captchaOrAccountProtection,
                grantClassification: .routineVerification,
                refusalReason: .captchaRequiresHuman,
                preparedHumanStep: "Account recovery screen reached in \(observation.appName); Porter refuses to trigger account recovery or password resets. Complete normal verification manually."
            )
        }

        // 4C. Owner-presence MFA (Authenticator app / TOTP / backup code / hardware token).
        // Must stop cleanly for the owner and never be misclassified as Email/SMS OTP or bypassed.
        let isMethodSelector = matchesAny(corpus, [
            "choose how you want to sign in", "choose an account", "more ways to verify", "select a way to sign in"
        ])
        if !isMethodSelector && matchesAny(corpus, [
            "authenticator app", "authentication app", "from your authenticator",
            "google authenticator", "totp", "two-factor authentication app",
            "multi-factor authentication app", "enter a backup code", "use a backup code",
            "backup code", "recovery code", "hardware token", "yubikey"
        ]) {
            return ClassificationDecision(
                authState: .humanRequired,
                challengeKind: .mfaOwnerPresence,
                grantClassification: .routineVerification,
                refusalReason: .ownerPresenceRequired,
                preparedHumanStep: "Complete the authenticator app, backup code, or MFA challenge for \(capability.displayName) in \(observation.appName) (\(PorterRedactor.redact(observation.windowTitle))); Porter will resume automatically."
            )
        }

        // 5. Passkey / WebAuthn / Touch ID / Phone prompt user presence -> human required, preserve platform boundary.
        // Require CoreAuthUI or an active user-presence prompt (not a passive secondary "Continue with Passkey" link
        // alongside an email/password/OTP form or a multi-method "Choose how you want to sign in" selector).
        let hasActiveTextOrOTPField = observation.elements.contains {
            ($0.role == "AXTextField" || $0.role == "AXSecureTextField")
                && !$0.label.lowercased().contains("address and search")
        }
        let hasActivePhonePrompt = !isMethodSelector && matchesAny(corpus, [
            "check your phone", "check your iphone", "tap yes on the notification",
            "google sent a notification", "open the gmail app", "open the google app",
            "open the youtube app"
        ])
        let hasBiometricOrHardwarePasskey = observation.appBundleID == "com.apple.CoreAuthUI"
            || hasActivePhonePrompt
            || matchesAny(corpus, [
                "touch id to sign in", "touch id to fill", "verify your identity with touch id",
                "insert your security key", "tap your security key"
            ])
        // Non-biometric OS Passkey picker sheet (Chrome "Use a saved passkey" -> "Apple Passwords",
        // or macOS AuthenticationServices sheet with "Continue" on a Mac without Touch ID):
        // allow supported picker/Continue actions while preserving CoreAuthUI / Touch ID /
        // hardware key / phone-tap prompts as strict human_required boundaries.
        let hasSavedPasskeyPicker = !hasBiometricOrHardwarePasskey
            && !isMethodSelector
            && matchesAny(corpus, ["use a saved passkey"])
            && hasButton(observation, matching: ["apple passwords"])
        let hasNonBiometricPasskeyContinueSheet = !hasBiometricOrHardwarePasskey
            && !isMethodSelector
            && matchesAny(corpus, ["passkey", "complete sign-in using your passkey", "with your shared passkey", "saved in “passwords”", "saved in \"passwords\""])
            && hasButton(observation, matching: ["continue"])
            && (!hasActiveTextOrOTPField || matchesAny(corpus, ["saved in", "complete sign-in using your passkey", "with your shared passkey", "with your passkey"]))
        if hasSavedPasskeyPicker || hasNonBiometricPasskeyContinueSheet {
            return ClassificationDecision(
                authState: .challengeActive,
                challengeKind: .passkeyUserPresence,
                grantClassification: intent == .recoverSession ? .existingSessionRecovery : .routineVerification
            )
        }
        let hasActivePasskeyPrompt = hasBiometricOrHardwarePasskey
            || matchesAny(corpus, ["waiting for passkey", "webauthn"])
            || (!hasActiveTextOrOTPField && !isMethodSelector && matchesAny(corpus, ["use passkey", "use your passkey", "sign in with passkey", "security key"]))
        if hasActivePasskeyPrompt {
            return ClassificationDecision(
                authState: .humanRequired,
                challengeKind: .passkeyUserPresence,
                grantClassification: .routineVerification,
                refusalReason: .passkeyRequiresHuman,
                preparedHumanStep: "Approve the passkey, Touch ID, or device prompt in \(observation.appName) (\(PorterRedactor.redact(observation.windowTitle))); Porter will resume automatically."
            )
        }

        // 6. OAuth consent / Device authorization screens.
        let isAuthorizeConsent = matchesAny(corpus, [
            "authorize ", "wants to access your", "grant access", "permissions requested",
            "authorize application", "allow access to your account"
        ]) && (hasButton(observation, matching: ["authorize", "allow", "approve", "grant"]) || !observation.requestedScopes.isEmpty)

        if isAuthorizeConsent {
            let providerOrigin = observation.urlOrigin ?? capability.allowedOrigins.first ?? ""
            let existing = grantLedger.matchingGrant(
                destination: capability.id,
                providerOrigin: providerOrigin,
                accountCommitment: observation.detectedAccountCommitment ?? expectedAccountCommitment
            )
            let requestedSet = Set(observation.requestedScopes.map { $0.lowercased() }.filter { !$0.isEmpty })

            // Fail closed whenever parsed scopes are empty or contain unrecognized/elevated permission cues.
            if requestedSet.isEmpty || requestedSet.contains("unrecognized_scope") {
                return ClassificationDecision(
                    authState: .humanRequired,
                    challengeKind: .oauthConsentGrant,
                    grantClassification: existing == nil ? .newAccessGrant : .scopeEnlargement,
                    refusalReason: existing == nil ? .newAccessGrantRequiresHuman : .scopeEnlargementRefused,
                    preparedHumanStep: "Review requested permissions on \(providerOrigin) in \(observation.appName); Porter refuses to auto-approve unrecognized scopes and will resume once approved."
                )
            }

            if let grant = existing {
                let approvedSet = Set(grant.approvedScopes.map { $0.lowercased() }.filter { !$0.isEmpty })
                if requestedSet.isSubset(of: approvedSet) {
                    return ClassificationDecision(
                        authState: .challengeActive,
                        challengeKind: .oauthConsentGrant,
                        grantClassification: .existingSessionRecovery
                    )
                }
                let added = requestedSet.subtracting(approvedSet).sorted().joined(separator: ", ")
                return ClassificationDecision(
                    authState: .humanRequired,
                    challengeKind: .oauthConsentGrant,
                    grantClassification: .scopeEnlargement,
                    refusalReason: .scopeEnlargementRefused,
                    preparedHumanStep: "Review enlarged permissions (\(added)) on \(providerOrigin) in \(observation.appName); Porter refuses to enlarge scopes silently and will resume once approved."
                )
            } else {
                let scopeDesc = requestedSet.sorted().joined(separator: ", ")
                return ClassificationDecision(
                    authState: .humanRequired,
                    challengeKind: .oauthConsentGrant,
                    grantClassification: .newAccessGrant,
                    refusalReason: .newAccessGrantRequiresHuman,
                    preparedHumanStep: "Review and approve new access grant for \(observation.targetAppName ?? capability.displayName) (scopes: \(scopeDesc)) in \(observation.appName); Porter will resume automatically."
                )
            }
        }

        let isDeviceCodeScreen = pathLower.contains("/login/device")
            || matchesAny(corpus, ["device activation", "enter the code displayed on your device", "user code", "one-time code shown on your device"])
        if isDeviceCodeScreen {
            return ClassificationDecision(
                authState: .challengeActive,
                challengeKind: .oauthDeviceAuthorization,
                grantClassification: intent == .recoverSession ? .existingSessionRecovery : .routineVerification
            )
        }

        // 6B. Multi-method selector or Account Chooser -> active interactive step (explore offered methods safely).
        if isMethodSelector || pathLower.contains("/accountchooser") || pathLower.contains("/challenge/selection") {
            return ClassificationDecision(
                authState: .challengeActive,
                challengeKind: .otherInteractive,
                grantClassification: intent == .recoverSession ? .existingSessionRecovery : .routineVerification
            )
        }

        // 7. OTP challenges (SMS/iMessage, Email, or same-account g.co/sc security code).
        let hasGcoSecurityCodeCue = matchesAny(corpus, ["g.co/sc"]) && hasActiveTextOrOTPField
        if hasGcoSecurityCodeCue {
            return ClassificationDecision(
                authState: .challengeActive,
                challengeKind: .otherInteractive,
                grantClassification: intent == .recoverSession ? .existingSessionRecovery : .routineVerification
            )
        }

        let hasOTPInput = observation.elements.contains { el in
            el.autocomplete?.lowercased() == "one-time-code"
                || matchesAny(el.label.lowercased() + " " + (el.placeholder ?? "").lowercased(), [
                    "verification code", "security code", "one-time code", "passcode", "6-digit", "otp", "digit 1", "enter code"
                ])
        } || matchesAny(corpus, [
            "enter the code", "enter verification code", "enter your code", "enter the 6",
            "6-digit code", "one-time code", "verification code", "security code", "two-step verification",
            "we sent a code", "we've sent a code", "sent you a code", "verify your email", "confirm your email"
        ])

        if hasOTPInput {
            let hasSMSCue = matchesAny(corpus, [
                "text message", "sms", "sent to your phone", "phone number", "mobile number",
                "ending in", "imessage", "messages"
            ])
            let hasEmailCue = matchesAny(corpus, [
                "sent to your email", "check your email", "email address", "inbox", "sent a code to", "email code", "verify your email"
            ])
            if hasSMSCue && !hasEmailCue {
                return ClassificationDecision(
                    authState: .challengeActive,
                    challengeKind: .smsIMessageOTP,
                    grantClassification: intent == .recoverSession ? .existingSessionRecovery : .routineVerification
                )
            }
            if hasEmailCue {
                return ClassificationDecision(
                    authState: .challengeActive,
                    challengeKind: .emailOTP,
                    grantClassification: intent == .recoverSession ? .existingSessionRecovery : .routineVerification
                )
            }
            return ClassificationDecision(
                authState: .challengeActive,
                challengeKind: hasSMSCue ? .smsIMessageOTP : .emailOTP,
                grantClassification: intent == .recoverSession ? .existingSessionRecovery : .routineVerification
            )
        }

        // 8. Password / Keychain autofill or email-first sign-in form.
        let hasPasswordField = observation.elements.contains { el in
            el.role == "AXSecureTextField"
                || el.inputType?.lowercased() == "password"
                || el.autocomplete?.lowercased().contains("password") == true
                || (el.role == "AXTextField" && el.label.lowercased().contains("password"))
        }
        let hasEmailSignInField = observation.elements.contains { el in
            (el.role == "AXTextField" || el.inputType?.lowercased() == "email" || el.inputType?.lowercased() == "text")
                && matchesAny(el.label.lowercased() + " " + (el.placeholder ?? "").lowercased(), ["email", "username", "phone", "identifier"])
        } && matchesAny(corpus, ["sign in", "log in", "continue with email", "continue"])

        if hasPasswordField || hasEmailSignInField {
            return ClassificationDecision(
                authState: .challengeActive,
                challengeKind: .passwordKeychain,
                grantClassification: intent == .recoverSession ? .existingSessionRecovery : .routineVerification
            )
        }

        // 9. Authenticated existing session readback.
        // Guard multi-origin and generic-web capabilities so secondary identity origins (e.g. accounts.google.com,
        // oauth.ring.com, accounts.openrouter.ai, clerk.openrouter.ai) or missing origins never satisfy authenticated readback.
        let originSatisfiesPrimary: Bool = {
            if let contract = capability.webContract {
                guard let rawOrigin = observation.urlOrigin, !rawOrigin.isEmpty else { return false }
                return contract.isAuthenticatedOrigin(rawOrigin)
            }
            guard capability.allowedOrigins.count > 1,
                  let rawOrigin = observation.urlOrigin, !rawOrigin.isEmpty else { return true }
            return capability.isAuthenticatedOrigin(rawOrigin)
        }()
        if originSatisfiesPrimary, case .surfaceMarkers(let authMarkers, let signedOutMarkers) = capability.readbackSpec {
            let signedOutHit = matchesAny(corpus, signedOutMarkers)
            let authHit = matchesAny(corpus, authMarkers)
            if authHit && !signedOutHit {
                return ClassificationDecision(
                    authState: .authenticated,
                    challengeKind: .existingSession,
                    grantClassification: .existingSessionRecovery
                )
            }
        }

        if matchesAny(corpus, ["sign in", "log in", "session expired"]) {
            return ClassificationDecision(
                authState: .challengeActive,
                challengeKind: .otherInteractive,
                grantClassification: intent == .recoverSession ? .existingSessionRecovery : .routineVerification
            )
        }

        return ClassificationDecision(
            authState: .verifying,
            challengeKind: .existingSession,
            grantClassification: .existingSessionRecovery
        )
    }

    private static func buildCorpus(_ obs: SurfaceObservation) -> String {
        var parts = [obs.windowTitle, obs.pageText, obs.urlPath ?? ""]
        for el in obs.elements {
            parts.append(el.label)
            if let ph = el.placeholder { parts.append(ph) }
            if let ac = el.autocomplete { parts.append(ac) }
        }
        return parts.joined(separator: " ").lowercased()
    }

    private static func matchesAny(_ haystack: String, _ needles: [String]) -> Bool {
        for needle in needles where !needle.isEmpty {
            if haystack.contains(needle.lowercased()) { return true }
        }
        return false
    }

    private static func hasButton(_ obs: SurfaceObservation, matching keywords: [String]) -> Bool {
        obs.elements.contains { el in
            let isBtn = el.role == "AXButton" || el.role == "button" || el.inputType?.lowercased() == "submit"
            guard isBtn else { return false }
            let text = el.label.lowercased()
            return keywords.contains { text.contains($0) }
        }
    }
}
