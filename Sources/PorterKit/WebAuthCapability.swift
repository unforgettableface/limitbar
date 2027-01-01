import Foundation

// MARK: - Explicit Generic Web Authentication Contract

/// Account binding requirement for a generic web authentication capability.
public enum WebAccountBindingMode: String, Codable, Sendable, Equatable {
    /// Caller must provide an enrolled `account_alias` whose identifier kind is permitted by the contract.
    /// Porter refuses to guess accounts or proceed anonymously.
    case explicitAliasRequired = "explicit_alias_required"
    /// Caller may omit `account_alias` only when verifying an existing session; if provided,
    /// the alias must exist in Keychain and match the contract's accepted identifier kinds.
    case optionalAlias = "optional_alias"
}

/// Supported challenge methods explicitly declared by a web capability contract.
/// Methods not listed are never automated and stop cleanly for owner presence.
public enum WebAuthMethod: String, Codable, Sendable, Equatable, CaseIterable {
    case existingSession = "existing_session"
    case emailOTP = "email_otp"
    case smsIMessageOTP = "sms_imessage_otp"
    case osPasswordAutofill = "os_password_autofill"
    case passkeyUserPresence = "passkey_user_presence"
    case oauthConsentOwnerOnly = "oauth_consent_owner_only"
}

/// Secure reference reuse policy — Porter reuses ONLY already-supported Keychain/OS references
/// and never injects arbitrary credentials or stores plaintext secrets.
public enum WebSecureReferencePolicy: Codable, Sendable, Equatable {
    /// Reuse only enrolled `local.porter.account` Keychain aliases (and OS-managed autofill when supported).
    case enrolledAccountAliasOnly
    /// Reuse enrolled `local.porter.account` aliases plus an already-supported Porter Keychain service.
    case existingKeychainService(service: String)
}

/// Surface isolation strategy for a generic web capability.
public enum WebSurfaceIsolationMode: String, Codable, Sendable, Equatable {
    /// Single tracked disposable browser tab (closes on completion/failure/cancel; preserves existing tabs).
    case trackedBrowserTab = "tracked_browser_tab"
    /// Single tracked disposable incognito browser window (closes on completion/failure/cancel).
    case cleanBrowserWindow = "clean_browser_window"
    /// Ephemeral non-persistent WKWebView window.
    case isolatedWebKit = "isolated_webkit"
}

/// Cleanup policy for task-owned web surfaces.
public enum WebCleanupPolicy: String, Codable, Sendable, Equatable {
    /// Close task-owned surfaces on every terminal outcome (authenticated, failed, cancelled);
    /// keep open ONLY while paused at `human_required` for scoped owner completion + resume.
    case closeOwnedSurfacesOnTerminalState = "close_owned_surfaces_on_terminal_state"
}

/// Explicit account binding & deterministic readback contract for a generic web capability.
public struct WebAccountContract: Codable, Sendable, Equatable {
    public var bindingMode: WebAccountBindingMode
    public var acceptedIdentifierKinds: [String]
    public var requireIdentifierReadbackBeforeSubmit: Bool
    public var requireAuthenticatedAccountReadback: Bool

    public init(
        bindingMode: WebAccountBindingMode = .explicitAliasRequired,
        acceptedIdentifierKinds: [String] = ["email"],
        requireIdentifierReadbackBeforeSubmit: Bool = true,
        requireAuthenticatedAccountReadback: Bool = true
    ) {
        self.bindingMode = bindingMode
        self.acceptedIdentifierKinds = acceptedIdentifierKinds.map { $0.lowercased() }
        self.requireIdentifierReadbackBeforeSubmit = requireIdentifierReadbackBeforeSubmit
        self.requireAuthenticatedAccountReadback = requireAuthenticatedAccountReadback
    }

    public func accepts(kind: String) -> Bool {
        let lower = kind.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !lower.isEmpty else { return false }
        return acceptedIdentifierKinds.contains(lower)
    }
}

/// Explicit origin, account, method, secure-reference, and cleanup contract for generic web authentication.
/// Contains strictly non-secret declarative boundaries (safe to expose via MCP `porter_list_capabilities`).
public struct WebAuthContract: Codable, Sendable, Equatable {
    public var adapterID: String
    public var canonicalOrigin: String
    public var allowedOrigins: [String]
    public var authenticatedOrigins: [String]
    public var loginURL: String
    public var accountContract: WebAccountContract
    public var supportedMethods: [WebAuthMethod]
    public var secureReferencePolicy: WebSecureReferencePolicy
    public var isolationMode: WebSurfaceIsolationMode
    public var cleanupPolicy: WebCleanupPolicy
    public var requireOwnerForAllPasskeys: Bool
    public var allowLocalHTTP: Bool

    public init(
        adapterID: String,
        canonicalOrigin: String,
        allowedOrigins: [String],
        authenticatedOrigins: [String],
        loginURL: String,
        accountContract: WebAccountContract = WebAccountContract(),
        supportedMethods: [WebAuthMethod] = [.existingSession, .emailOTP, .osPasswordAutofill],
        secureReferencePolicy: WebSecureReferencePolicy = .enrolledAccountAliasOnly,
        isolationMode: WebSurfaceIsolationMode = .trackedBrowserTab,
        cleanupPolicy: WebCleanupPolicy = .closeOwnedSurfacesOnTerminalState,
        requireOwnerForAllPasskeys: Bool = true,
        allowLocalHTTP: Bool = false
    ) {
        self.adapterID = adapterID
        self.canonicalOrigin = canonicalOrigin
        self.allowedOrigins = allowedOrigins
        self.authenticatedOrigins = authenticatedOrigins
        self.loginURL = loginURL
        self.accountContract = accountContract
        self.supportedMethods = supportedMethods
        self.secureReferencePolicy = secureReferencePolicy
        self.isolationMode = isolationMode
        self.cleanupPolicy = cleanupPolicy
        self.requireOwnerForAllPasskeys = requireOwnerForAllPasskeys
        self.allowLocalHTTP = allowLocalHTTP
    }

    /// Validates that the contract defines exact canonical non-wildcard origins,
    /// that `authenticatedOrigins` is a non-empty subset of `allowedOrigins`, and
    /// that `loginURL` resolves to an allowlisted origin.
    public func isValid() -> Bool {
        let normCanonical = ProviderCapability.normalizeOrigin(canonicalOrigin)
        guard !normCanonical.isEmpty, normCanonical == canonicalOrigin else { return false }
        guard isTrustedScheme(normCanonical) else { return false }
        guard !allowedOrigins.isEmpty, !authenticatedOrigins.isEmpty else { return false }

        var canonicalAllowed = Set<String>()
        for raw in allowedOrigins {
            if raw == "*" { return false }
            let norm = ProviderCapability.normalizeOrigin(raw)
            guard !norm.isEmpty, norm == raw, isTrustedScheme(norm) else { return false }
            canonicalAllowed.insert(norm)
        }
        guard canonicalAllowed.contains(normCanonical) else { return false }

        for raw in authenticatedOrigins {
            if raw == "*" { return false }
            let norm = ProviderCapability.normalizeOrigin(raw)
            guard !norm.isEmpty, norm == raw, canonicalAllowed.contains(norm) else { return false }
        }

        let loginOrigin = ProviderCapability.normalizeOrigin(loginURL)
        guard !loginOrigin.isEmpty, canonicalAllowed.contains(loginOrigin) else { return false }
        guard !accountContract.acceptedIdentifierKinds.isEmpty else { return false }
        return true
    }

    public func isOriginAllowed(_ rawOrigin: String) -> Bool {
        let norm = ProviderCapability.normalizeOrigin(rawOrigin)
        guard !norm.isEmpty, isTrustedScheme(norm) else { return false }
        return allowedOrigins.contains { ProviderCapability.normalizeOrigin($0) == norm }
    }

    public func isAuthenticatedOrigin(_ rawOrigin: String) -> Bool {
        let norm = ProviderCapability.normalizeOrigin(rawOrigin)
        guard !norm.isEmpty, isTrustedScheme(norm) else { return false }
        return authenticatedOrigins.contains { ProviderCapability.normalizeOrigin($0) == norm }
    }

    public func supportsOTPChannel(_ channel: OTPChannel) -> Bool {
        switch channel {
        case .email:
            return supportedMethods.contains(.emailOTP)
        case .messages:
            return supportedMethods.contains(.smsIMessageOTP)
        }
    }

    private func isTrustedScheme(_ normalizedOrigin: String) -> Bool {
        normalizedOrigin.hasPrefix("https://")
            || (allowLocalHTTP && ProviderCapability.isLocalHTTP(normalizedOrigin))
    }

    /// Builds a strict single-origin generic web contract for a validated HTTPS (or explicit local HTTP) origin.
    public static func strictGeneric(
        canonicalOrigin: String,
        loginURL: String,
        allowLocalHTTP: Bool = false
    ) -> WebAuthContract {
        let host = URLComponents(string: canonicalOrigin)?.host?.lowercased() ?? "web"
        return WebAuthContract(
            adapterID: "generic.\(host)",
            canonicalOrigin: canonicalOrigin,
            allowedOrigins: [canonicalOrigin],
            authenticatedOrigins: [canonicalOrigin],
            loginURL: loginURL,
            accountContract: WebAccountContract(
                bindingMode: .explicitAliasRequired,
                acceptedIdentifierKinds: ["email", "phone", "handle"],
                requireIdentifierReadbackBeforeSubmit: true,
                requireAuthenticatedAccountReadback: true
            ),
            supportedMethods: [.existingSession, .emailOTP, .smsIMessageOTP, .osPasswordAutofill],
            secureReferencePolicy: .enrolledAccountAliasOnly,
            isolationMode: .trackedBrowserTab,
            cleanupPolicy: .closeOwnedSurfacesOnTerminalState,
            requireOwnerForAllPasskeys: true,
            allowLocalHTTP: allowLocalHTTP
        )
    }
}

// MARK: - Deterministic Non-Secret Identifier Readback Proof

/// Non-secret verification record produced by reading back the complete filled identifier
/// from the live surface BEFORE clicking submit. Never contains raw identifiers.
public struct IdentifierSubmissionReadback: Codable, Sendable, Equatable {
    public var verified: Bool
    public var origin: String
    public var fieldFingerprint: String
    public var expectedAccountCommitment: String
    public var observedAccountCommitment: String?
    public var expectedLength: Int
    public var observedLength: Int?
    public var accountMask: String
    public var verifiedAt: String

    public init(
        verified: Bool,
        origin: String,
        fieldFingerprint: String,
        expectedAccountCommitment: String,
        observedAccountCommitment: String?,
        expectedLength: Int,
        observedLength: Int?,
        accountMask: String,
        verifiedAt: String
    ) {
        self.verified = verified
        self.origin = origin
        self.fieldFingerprint = fieldFingerprint
        self.expectedAccountCommitment = expectedAccountCommitment
        self.observedAccountCommitment = observedAccountCommitment
        self.expectedLength = expectedLength
        self.observedLength = observedLength
        self.accountMask = accountMask
        self.verifiedAt = verifiedAt
    }

    public func toRedactedMetadata() -> [String: String] {
        var meta: [String: String] = [
            "identifier_readback_verified": verified ? "true" : "false",
            "identifier_origin": origin,
            "identifier_field_fingerprint": PorterRedactor.redact(fieldFingerprint),
            "identifier_expected_commitment": expectedAccountCommitment,
            "identifier_expected_length": "\(expectedLength)",
            "identifier_account_mask": accountMask,
            "identifier_verified_at": verifiedAt,
        ]
        if let obsCommit = observedAccountCommitment {
            meta["identifier_observed_commitment"] = obsCommit
        }
        if let obsLen = observedLength {
            meta["identifier_observed_length"] = "\(obsLen)"
        }
        return meta
    }
}

/// Deterministic verifier comparing the complete live field value against the bound expected identifier.
/// Performs exact comparison strictly in memory and returns only commitments, lengths, and masks.
public enum WebIdentifierReadbackVerifier {
    public static func canonicalizeIdentifier(_ raw: String, kind: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        switch kind.lowercased() {
        case "phone":
            let hasPlus = trimmed.hasPrefix("+")
            let digits = trimmed.filter(\.isNumber)
            guard !digits.isEmpty else { return trimmed.lowercased() }
            if hasPlus { return "+\(digits)" }
            if digits.count == 10 { return "+1\(digits)" }
            return "+\(digits)"
        default:
            return trimmed.lowercased()
        }
    }

    public static func verify(
        observedRawValue: String?,
        expectedRawIdentifier: String,
        identifierKind: String,
        expectedAccountCommitment: String,
        origin: String,
        fieldFingerprint: String,
        salt: String,
        now: Date = Date()
    ) -> IdentifierSubmissionReadback {
        let expectedTrimmed = expectedRawIdentifier.trimmingCharacters(in: .whitespacesAndNewlines)
        let expectedCanonical = canonicalizeIdentifier(expectedTrimmed, kind: identifierKind)
        let mask = PorterRedactor.maskAccount(expectedTrimmed)
        let ts = PorterDateFormat.iso8601(now)

        guard let rawObserved = observedRawValue else {
            return IdentifierSubmissionReadback(
                verified: false,
                origin: origin,
                fieldFingerprint: fieldFingerprint,
                expectedAccountCommitment: expectedAccountCommitment,
                observedAccountCommitment: nil,
                expectedLength: expectedCanonical.count,
                observedLength: nil,
                accountMask: mask,
                verifiedAt: ts
            )
        }

        let observedTrimmed = rawObserved.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !observedTrimmed.isEmpty else {
            return IdentifierSubmissionReadback(
                verified: false,
                origin: origin,
                fieldFingerprint: fieldFingerprint,
                expectedAccountCommitment: expectedAccountCommitment,
                observedAccountCommitment: nil,
                expectedLength: expectedCanonical.count,
                observedLength: 0,
                accountMask: mask,
                verifiedAt: ts
            )
        }

        let observedCanonical = canonicalizeIdentifier(observedTrimmed, kind: identifierKind)
        let observedCommit = PorterRedactor.commitment(namespace: "acct", salt: salt, secret: observedCanonical)
        let expectedCommit = PorterRedactor.commitment(namespace: "acct", salt: salt, secret: expectedCanonical)

        let exactMatch = (observedCanonical == expectedCanonical)
            && (observedCanonical.count == expectedCanonical.count)
            && (observedCommit == expectedAccountCommitment && expectedCommit == expectedAccountCommitment)

        return IdentifierSubmissionReadback(
            verified: exactMatch,
            origin: origin,
            fieldFingerprint: fieldFingerprint,
            expectedAccountCommitment: expectedAccountCommitment,
            observedAccountCommitment: observedCommit,
            expectedLength: expectedCanonical.count,
            observedLength: observedCanonical.count,
            accountMask: mask,
            verifiedAt: ts
        )
    }
}

// MARK: - Authenticated Origin & Account Readback

/// Non-secret verification result proving both authenticated canonical origin and bound account.
public struct WebAuthenticatedReadback: Sendable, Equatable {
    public var verified: Bool
    public var origin: String
    public var routePath: String
    public var accountCommitment: String?
    public var accountMask: String?
    public var accountVerified: Bool
    public var refusalReason: RefusalReason?
    public var summary: String
    public var metadata: [String: String]

    public init(
        verified: Bool,
        origin: String,
        routePath: String,
        accountCommitment: String? = nil,
        accountMask: String? = nil,
        accountVerified: Bool = false,
        refusalReason: RefusalReason? = nil,
        summary: String,
        metadata: [String: String] = [:]
    ) {
        self.verified = verified
        self.origin = origin
        self.routePath = routePath
        self.accountCommitment = accountCommitment
        self.accountMask = accountMask
        self.accountVerified = accountVerified
        self.refusalReason = refusalReason
        self.summary = summary
        self.metadata = metadata
    }
}

// MARK: - Generic Web Capability Adapter Protocol & Registry

/// Pluggable adapter contract for first-party websites authenticated through Porter's local broker.
/// Adapters declare explicit origin/account contracts, surface readback rules, and challenge refinements
/// without embedding credentials or bypassing platform security boundaries.
public protocol WebAuthAdapter: Sendable {
    var adapterID: String { get }
    var capability: ProviderCapability { get }
    var contract: WebAuthContract { get }

    /// Resolves a caller destination into a sanitized entry URL on an allowlisted origin,
    /// returning `nil` if the destination violates the contract's canonical origin allowlist.
    func resolveEntryURL(for destination: String) -> String?

    /// Verifies both canonical authenticated origin and bound account readback before success.
    /// Must never leak raw account identifiers, tokens, or secrets in returned metadata.
    func verifyAuthenticatedReadback(
        observation: SurfaceObservation,
        expectedAccountCommitment: String?,
        salt: String
    ) -> WebAuthenticatedReadback

    /// Refines a base `ChallengeClassifier` decision with adapter-specific owner-presence rules.
    /// Core hard refusals (untrusted origin, account mismatch, password reset, CAPTCHA) always win.
    func refineChallengeDecision(
        observation: SurfaceObservation,
        baseDecision: ClassificationDecision,
        intent: AuthIntent
    ) -> ClassificationDecision

    var emailEntryTriggerKeywords: [String] { get }
    var identifierSubmitButtonKeywords: [String] { get }
    var otpSubmitButtonKeywords: [String] { get }
}

public extension WebAuthAdapter {
    var emailEntryTriggerKeywords: [String] {
        ["continue with email", "sign in with email", "use email", "sign in", "log in"]
    }

    var identifierSubmitButtonKeywords: [String] {
        ["continue with email", "continue", "next", "send code", "sign in", "log in"]
    }

    var otpSubmitButtonKeywords: [String] {
        ["verify", "continue", "submit", "sign in", "log in"]
    }

    func resolveEntryURL(for destination: String) -> String? {
        guard contract.isValid() else { return nil }
        let trimmed = destination.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.lowercased()
        if lower == capability.id.lowercased()
            || lower == adapterID.lowercased()
            || capability.aliases.contains(where: { $0.lowercased() == lower }) {
            return contract.loginURL
        }
        let normOrigin = ProviderCapability.normalizeOrigin(trimmed)
        guard !normOrigin.isEmpty, contract.isOriginAllowed(normOrigin) else {
            return nil
        }
        if normOrigin == contract.canonicalOrigin,
           var comp = URLComponents(string: trimmed),
           !comp.path.isEmpty, comp.path != "/" {
            comp.query = nil
            comp.fragment = nil
            if let clean = comp.url?.absoluteString,
               ProviderCapability.normalizeOrigin(clean) == contract.canonicalOrigin {
                return clean
            }
        }
        return contract.loginURL
    }

    func refineChallengeDecision(
        observation: SurfaceObservation,
        baseDecision: ClassificationDecision,
        intent: AuthIntent
    ) -> ClassificationDecision {
        _ = intent
        // Enforce owner-presence stop for all passkey prompts when required by the contract.
        if contract.requireOwnerForAllPasskeys,
           baseDecision.challengeKind == .passkeyUserPresence,
           baseDecision.authState != .humanRequired {
            return ClassificationDecision(
                authState: .humanRequired,
                challengeKind: .passkeyUserPresence,
                grantClassification: baseDecision.grantClassification,
                refusalReason: .passkeyRequiresHuman,
                preparedHumanStep: "Approve the passkey or device prompt for \(capability.displayName) in \(observation.appName) (\(PorterRedactor.redact(observation.windowTitle))); Porter will resume automatically."
            )
        }
        return baseDecision
    }

    func defaultVerifyAuthenticatedReadback(
        observation: SurfaceObservation,
        expectedAccountCommitment: String?,
        salt: String,
        disallowedAuthPaths: [String] = [
            "/sign-in", "/signin", "/sign-up", "/signup", "/login", "/logout",
            "/sso-callback", "/oauth", "/verify", "/factor-one", "/factor-two",
            "/reset-password", "/password_reset", "/challenge",
        ]
    ) -> WebAuthenticatedReadback {
        let rawOrigin = observation.urlOrigin ?? ""
        let normOrigin = ProviderCapability.normalizeOrigin(rawOrigin)
        let routePath = observation.urlPath ?? "/"
        let pathLower = routePath.lowercased()

        guard contract.accountContract.bindingMode != .explicitAliasRequired
                || !(expectedAccountCommitment?.isEmpty ?? true) else {
            return WebAuthenticatedReadback(
                verified: false, origin: normOrigin, routePath: routePath,
                refusalReason: .accountBindingRequired, summary: "Explicit enrolled account binding is required"
            )
        }

        guard !normOrigin.isEmpty, contract.isOriginAllowed(normOrigin) else {
            return WebAuthenticatedReadback(
                verified: false,
                origin: normOrigin,
                routePath: routePath,
                refusalReason: .untrustedOrigin,
                summary: "Observed origin is outside canonical allowlist"
            )
        }

        // Check account commitment mismatch immediately (even before checking authenticated origin).
        let detected = extractNonInputAccountReadback(
            from: observation,
            salt: salt,
            expectedCommitment: expectedAccountCommitment
        )
        if detected.ambiguous {
            return WebAuthenticatedReadback(
                verified: false,
                origin: normOrigin,
                routePath: routePath,
                accountVerified: false,
                refusalReason: .accountMismatch,
                summary: "Signed-in account evidence is ambiguous or incomplete"
            )
        }
        if let expected = expectedAccountCommitment,
           let observedCommit = detected.commitment,
           !expected.isEmpty, !observedCommit.isEmpty,
           observedCommit != expected {
            return WebAuthenticatedReadback(
                verified: false,
                origin: normOrigin,
                routePath: routePath,
                accountCommitment: observedCommit,
                accountMask: detected.mask,
                accountVerified: false,
                refusalReason: .accountMismatch,
                summary: "Authenticated surface account does not match bound account"
            )
        }

        guard contract.isAuthenticatedOrigin(normOrigin) else {
            return WebAuthenticatedReadback(
                verified: false,
                origin: normOrigin,
                routePath: routePath,
                accountCommitment: detected.commitment,
                accountMask: detected.mask,
                accountVerified: false,
                summary: "Origin \(normOrigin) is an allowed auth origin, not an authenticated origin"
            )
        }

        if disallowedAuthPaths.contains(where: { pathLower == $0 || pathLower.hasPrefix($0 + "/") }) {
            return WebAuthenticatedReadback(
                verified: false,
                origin: normOrigin,
                routePath: routePath,
                accountCommitment: detected.commitment,
                accountMask: detected.mask,
                accountVerified: false,
                summary: "Route \(PorterRedactor.redact(routePath)) is still an authentication path"
            )
        }

        // Verify authenticated markers & absence of signed-out markers.
        guard case .surfaceMarkers(let authMarkers, let signedOutMarkers) = capability.readbackSpec else {
            return WebAuthenticatedReadback(
                verified: false,
                origin: normOrigin,
                routePath: routePath,
                summary: "Missing surface marker readback contract"
            )
        }

        var parts = [observation.windowTitle, observation.pageText, routePath]
        for el in observation.elements where el.role != "AXTextField" && el.role != "AXSecureTextField" && el.role != "AXTextArea" {
            parts.append(el.label)
        }
        let corpus = parts.joined(separator: " ").lowercased()
        let hasSignInActionButton = observation.elements.contains { el in
            guard (el.role == "AXButton" || el.role == "AXLink") && el.enabled else { return false }
            let trimmedLabel = el.label.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            return trimmedLabel == "sign in" || trimmedLabel == "log in"
        }
        let signedOutHit = hasSignInActionButton || signedOutMarkers.contains { !$0.isEmpty && corpus.contains($0.lowercased()) }
        let authHit = authMarkers.contains { !$0.isEmpty && corpus.contains($0.lowercased()) }
        guard authHit && !signedOutHit else {
            return WebAuthenticatedReadback(
                verified: false,
                origin: normOrigin,
                routePath: routePath,
                accountCommitment: detected.commitment,
                accountMask: detected.mask,
                accountVerified: false,
                summary: "Authenticated markers not satisfied on \(normOrigin)"
            )
        }

        // Enforce authenticated account readback before declaring success.
        let accountVerified: Bool
        if let expected = expectedAccountCommitment, !expected.isEmpty {
            if let observedCommit = detected.commitment {
                accountVerified = (observedCommit == expected)
            } else {
                accountVerified = false
            }
            if contract.accountContract.requireAuthenticatedAccountReadback && !accountVerified {
                return WebAuthenticatedReadback(
                    verified: false,
                    origin: normOrigin,
                    routePath: routePath,
                    accountCommitment: detected.commitment,
                    accountMask: detected.mask,
                    accountVerified: false,
                    summary: "Authenticated origin matched \(normOrigin), but bound account readback was not confirmed"
                )
            }
        } else {
            accountVerified = detected.commitment != nil
        }

        if contract.accountContract.requireAuthenticatedAccountReadback && !accountVerified {
            return WebAuthenticatedReadback(
                verified: false, origin: normOrigin, routePath: routePath,
                accountVerified: false, summary: "Required authenticated account readback is missing"
            )
        }

        var meta: [String: String] = [
            "adapter_id": adapterID,
            "authenticated_origin": normOrigin,
            "route_state": "authenticated_route",
            "route_path": PorterRedactor.redact(routePath),
            "account_verified": accountVerified ? "true" : "false",
        ]
        if let commit = detected.commitment {
            meta["account_commitment"] = commit
        }
        if let mask = detected.mask {
            meta["account_mask"] = mask
        }

        return WebAuthenticatedReadback(
            verified: true,
            origin: normOrigin,
            routePath: routePath,
            accountCommitment: detected.commitment,
            accountMask: detected.mask,
            accountVerified: accountVerified,
            summary: "Verified authenticated origin \(normOrigin) and account binding for \(capability.displayName)",
            metadata: meta
        )
    }

    /// Reads one explicitly identified signed-in account from its own rendered web element.
    /// Aggregate page text and legacy inferred metadata have no account-region provenance, so neither
    /// can prove authentication. The expected account never selects among conflicting candidates.
    func extractNonInputAccountReadback(
        from observation: SurfaceObservation,
        salt: String,
        expectedCommitment _: String? = nil
    ) -> (commitment: String?, mask: String?, ambiguous: Bool) {
        let textRoles: Set<String> = ["AXStaticText", "AXHeading"]
        let controlRoles: Set<String> = ["AXButton", "AXMenuButton", "AXPopUpButton", "AXMenuItem", "AXLink"]
        var candidates = Set<String>()
        let placeholders: Set<String> = ["name@example.com", "you@example.com", "user@example.com", "email@example.com"]
        let signedInPrefix = #"(?:signed in as|logged in as|signed-in account|current signed-in account)"#
        let menuPrefix = #"(?:account menu|user menu|profile menu)"#
        let identifier = #"([A-Za-z0-9._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,}|@?[A-Za-z0-9][A-Za-z0-9._\-]{1,38})"#

        for element in observation.elements where element.inWebContent && element.enabled {
            let isText = textRoles.contains(element.role)
            let isControl = controlRoles.contains(element.role)
            guard isText || isControl else { continue }
            // Never join siblings, page text or input-derived values to an account label.
            let texts = Set([element.label, isText ? (element.value ?? "") : ""])
            let prefix = isControl ? "(?:\(signedInPrefix)|\(menuPrefix))" : signedInPrefix
            guard let marker = try? NSRegularExpression(pattern: "(?i)^\(prefix)(?:\\s|:|$)"),
                  let complete = try? NSRegularExpression(pattern: "(?i)^\(prefix)\\s*[:–—-]?\\s+\(identifier)\\s*$") else {
                return (nil, nil, true)
            }
            for rawText in texts {
                let text = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
                let range = NSRange(text.startIndex..., in: text)
                guard marker.firstMatch(in: text, range: range) != nil else { continue }
                // A bare menu button identifies navigation, not an account declaration.
                if isControl && ["account menu", "user menu", "profile menu"].contains(text.lowercased()) {
                    continue
                }
                // A recognized identity element with partial/multiple identifiers is not missing evidence.
                // It is ambiguous evidence and must prevent prior pre-submit proof from bypassing it.
                guard let match = complete.firstMatch(in: text, range: range),
                      let identifierRange = Range(match.range(at: 1), in: text) else {
                    return (nil, nil, true)
                }
                let raw = String(text[identifierRange])
                let kind = raw.hasPrefix("@") ? "handle" : PorterVault.inferIdentifierKind(raw)
                let canonical = WebIdentifierReadbackVerifier.canonicalizeIdentifier(raw, kind: kind)
                guard contract.accountContract.accepts(kind: kind), !placeholders.contains(canonical) else {
                    return (nil, nil, true)
                }
                candidates.insert(canonical)
            }
        }
        guard candidates.count == 1, let account = candidates.first else {
            return (nil, nil, candidates.count > 1)
        }
        return (PorterRedactor.commitment(namespace: "acct", salt: salt, secret: account),
                PorterRedactor.maskAccount(account), false)
    }
}

/// Concrete generic adapter backed by any explicit `WebAuthContract`.
public struct GenericWebAdapter: WebAuthAdapter, Sendable {
    public let adapterID: String
    public let capability: ProviderCapability
    public let contract: WebAuthContract

    public init(
        capability: ProviderCapability,
        contract: WebAuthContract
    ) {
        self.adapterID = contract.adapterID
        self.capability = capability
        self.contract = contract
    }

    public init(
        contract: WebAuthContract,
        displayName: String? = nil,
        aliases: [String] = [],
        otpSenderDomains: [String]? = nil,
        otpBrandKeywords: [String]? = nil,
        authenticatedMarkers: [String] = ["dashboard", "settings", "sign out", "log out", "account", "billing", "api keys"],
        signedOutMarkers: [String] = ["sign in", "log in", "sign up", "enter code", "verification code"]
    ) {
        let host = URLComponents(string: contract.canonicalOrigin)?.host?.lowercased() ?? contract.adapterID
        let brand = host.split(separator: ".").dropLast().last.map(String.init) ?? host
        let capID = contract.adapterID.hasPrefix("web.") || contract.adapterID.hasPrefix("generic.")
            ? contract.adapterID
            : "web.\(contract.adapterID)"
        self.adapterID = contract.adapterID
        self.contract = contract
        self.capability = ProviderCapability(
            id: capID,
            displayName: displayName ?? host,
            aliases: aliases,
            allowedOrigins: contract.allowedOrigins,
            authenticatedOrigins: contract.authenticatedOrigins,
            preferredMechanism: .genericWeb(contract),
            otpSenderDomains: otpSenderDomains ?? [host],
            otpBrandKeywords: otpBrandKeywords ?? [brand],
            readbackSpec: .surfaceMarkers(
                authenticatedAny: authenticatedMarkers,
                signedOutAny: signedOutMarkers
            ),
            allowLocalHTTP: contract.allowLocalHTTP,
            preferSystemBrowserAutofill: contract.supportedMethods.contains(.osPasswordAutofill),
            preferCleanBrowserWindow: contract.isolationMode == .cleanBrowserWindow
        )
    }

    public func verifyAuthenticatedReadback(
        observation: SurfaceObservation,
        expectedAccountCommitment: String?,
        salt: String
    ) -> WebAuthenticatedReadback {
        defaultVerifyAuthenticatedReadback(
            observation: observation,
            expectedAccountCommitment: expectedAccountCommitment,
            salt: salt
        )
    }
}

/// Registry of built-in generic web capability adapters.
/// OpenRouter is registered as the first adapter, strictly separate from `roomies.openrouter`.
public enum WebAuthAdapterRegistry {
    public static let builtIn: [any WebAuthAdapter] = [
        OpenRouterWebAdapter(),
    ]

    public static func adapter(
        for capability: ProviderCapability,
        customAdapters: [any WebAuthAdapter] = []
    ) -> (any WebAuthAdapter)? {
        let pool = customAdapters + builtIn
        if let exact = pool.first(where: { $0.capability.id.lowercased() == capability.id.lowercased() }) {
            return exact
        }
        if case .genericWeb(let contract) = capability.preferredMechanism {
            if let byAdapterID = pool.first(where: { $0.adapterID.lowercased() == contract.adapterID.lowercased() }) {
                return byAdapterID
            }
            return GenericWebAdapter(capability: capability, contract: contract)
        }
        return nil
    }
}
