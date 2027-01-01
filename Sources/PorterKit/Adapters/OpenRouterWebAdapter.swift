import Foundation

/// First concrete `WebAuthAdapter`: OpenRouter website authentication (`https://openrouter.ai`).
/// Strictly separate from `roomies.openrouter` (which remains Roomies' embedded `WKWebsiteDataStore` reconnect).
///
/// Enforces:
/// - Exact canonical allowlisted origins (`https://openrouter.ai`, `https://accounts.openrouter.ai`, `https://clerk.openrouter.ai`)
/// - Strict authenticated origin (`https://openrouter.ai` only; secondary Clerk/accounts subdomains never satisfy success)
/// - Explicit enrolled email account binding (never guesses accounts)
/// - Deterministic non-secret readback of the complete identifier before any submission
/// - Routine Email OTP automation via Porter's local broker (`OTPBroker`) with single-submission arming
/// - Hard owner-presence stops for CAPTCHA/Turnstile, Passkeys, TOTP/authenticator MFA, un-autofilled passwords, and social-OAuth-only flows
public struct OpenRouterWebAdapter: WebAuthAdapter, Sendable {
    public static let capabilityID = "web.openrouter"
    public static let canonicalOrigin = "https://openrouter.ai"
    public static let defaultLoginURL = "https://openrouter.ai/sign-in"

    public let adapterID: String = "openrouter"
    public let contract: WebAuthContract
    public let capability: ProviderCapability

    public init(isolationMode: WebSurfaceIsolationMode = .trackedBrowserTab) {
        let webContract = WebAuthContract(
            adapterID: "openrouter",
            canonicalOrigin: Self.canonicalOrigin,
            allowedOrigins: [
                "https://openrouter.ai",
                "https://accounts.openrouter.ai",
                "https://clerk.openrouter.ai",
            ],
            authenticatedOrigins: [
                "https://openrouter.ai",
            ],
            loginURL: Self.defaultLoginURL,
            accountContract: WebAccountContract(
                bindingMode: .explicitAliasRequired,
                acceptedIdentifierKinds: ["email"],
                requireIdentifierReadbackBeforeSubmit: true,
                requireAuthenticatedAccountReadback: true
            ),
            supportedMethods: [
                .existingSession,
                .emailOTP,
                .osPasswordAutofill,
            ],
            secureReferencePolicy: .enrolledAccountAliasOnly,
            isolationMode: isolationMode,
            cleanupPolicy: .closeOwnedSurfacesOnTerminalState,
            requireOwnerForAllPasskeys: true,
            allowLocalHTTP: false
        )
        self.contract = webContract
        self.capability = ProviderCapability(
            id: Self.capabilityID,
            displayName: "OpenRouter (Web)",
            aliases: ["openrouter"],
            allowedOrigins: webContract.allowedOrigins,
            authenticatedOrigins: webContract.authenticatedOrigins,
            preferredMechanism: .genericWeb(webContract),
            otpSenderDomains: ["openrouter.ai", "clerk.openrouter.ai", "accounts.openrouter.ai"],
            otpBrandKeywords: ["openrouter"],
            readbackSpec: .surfaceMarkers(
                authenticatedAny: [
                    "api keys",
                    "provisioning keys",
                    "credits",
                    "add credits",
                    "activity",
                    "manage account",
                    "account settings",
                    "sign out",
                    "billing",
                    "keys",
                ],
                signedOutAny: [
                    "sign in to openrouter",
                    "sign up for openrouter",
                    "create your account",
                    "continue with google",
                    "continue with github",
                    "continue with metamask",
                    "enter verification code",
                    "check your email",
                    "verify your email",
                    "enter your password",
                    "please sign in",
                    "log in to openrouter",
                ]
            ),
            allowLocalHTTP: false,
            preferSystemBrowserAutofill: true,
            preferCleanBrowserWindow: isolationMode == .cleanBrowserWindow
        )
    }

    public var emailEntryTriggerKeywords: [String] {
        ["continue with email", "sign in with email", "use email", "sign in"]
    }

    public var identifierSubmitButtonKeywords: [String] {
        ["continue", "sign in", "next", "send code"]
    }

    public var otpSubmitButtonKeywords: [String] {
        ["continue", "verify", "submit", "sign in"]
    }

    public func verifyAuthenticatedReadback(
        observation: SurfaceObservation,
        expectedAccountCommitment: String?,
        salt: String
    ) -> WebAuthenticatedReadback {
        defaultVerifyAuthenticatedReadback(
            observation: observation,
            expectedAccountCommitment: expectedAccountCommitment,
            salt: salt,
            disallowedAuthPaths: [
                "/sign-in", "/signin", "/sign-up", "/signup", "/login", "/logout",
                "/sso-callback", "/oauth", "/verify", "/verify-email",
                "/factor-one", "/factor-two", "/reset-password", "/auth",
            ]
        )
    }

    public func refineChallengeDecision(
        observation: SurfaceObservation,
        baseDecision: ClassificationDecision,
        intent: AuthIntent
    ) -> ClassificationDecision {
        // 1. Preserve all hard failures and existing human_required stops.
        if baseDecision.authState == .failed || baseDecision.authState == .humanRequired {
            return baseDecision
        }

        // 2. Enforce owner presence for ALL passkey prompts (never auto-continue passkeys on OpenRouter).
        if baseDecision.challengeKind == .passkeyUserPresence {
            return ClassificationDecision(
                authState: .humanRequired,
                challengeKind: .passkeyUserPresence,
                grantClassification: baseDecision.grantClassification,
                refusalReason: .passkeyRequiresHuman,
                preparedHumanStep: "Approve the OpenRouter passkey prompt in \(observation.appName) (\(PorterRedactor.redact(observation.windowTitle))); Porter will resume automatically."
            )
        }

        // 3. Detect Clerk/OpenRouter social-OAuth-only screens (no email input and no email trigger).
        let hasTextInput = observation.elements.contains {
            ($0.role == "AXTextField" || $0.role == "AXSecureTextField" || $0.role == "AXTextArea")
                && $0.enabled
                && !$0.label.lowercased().contains("address and search")
                && !$0.label.lowercased().contains("search or type")
        }
        if !hasTextInput && baseDecision.challengeKind == .otherInteractive {
            let lowerLabels = observation.elements
                .filter { ($0.role == "AXButton" || $0.role == "AXLink") && $0.enabled }
                .map { $0.label.lowercased() }
            let hasSocialOnly = lowerLabels.contains { label in
                label.contains("continue with google")
                    || label.contains("continue with github")
                    || label.contains("continue with metamask")
                    || label.contains("continue with apple")
            }
            let hasEmailTrigger = lowerLabels.contains { label in
                label.contains("continue with email")
                    || label.contains("sign in with email")
                    || label.contains("use email")
                    || label == "sign in"
            }
            if hasSocialOnly && !hasEmailTrigger {
                return ClassificationDecision(
                    authState: .humanRequired,
                    challengeKind: .otherInteractive,
                    grantClassification: intent == .recoverSession ? .existingSessionRecovery : .routineVerification,
                    refusalReason: .ownerPresenceRequired,
                    preparedHumanStep: "OpenRouter offered only owner-presence social sign-in methods; complete sign-in in the prepared \(observation.appName) tab and Porter will verify and resume."
                )
            }
        }

        return baseDecision
    }
}
