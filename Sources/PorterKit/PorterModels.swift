import Foundation

public enum ChallengeKind: String, Codable, Sendable, CaseIterable {
    case existingSession = "existing_session"
    case passwordKeychain = "password_keychain"
    case emailOTP = "email_otp"
    case smsIMessageOTP = "sms_imessage_otp"
    case oauthDeviceAuthorization = "oauth_device_authorization"
    case oauthConsentGrant = "oauth_consent_grant"
    case passkeyUserPresence = "passkey_user_presence"
    case mfaOwnerPresence = "mfa_owner_presence"
    case captchaOrAccountProtection = "captcha_or_account_protection"
    case otherInteractive = "other_interactive"
    case none
}

public enum GrantClassification: String, Codable, Sendable {
    case existingSessionRecovery = "existing_session_recovery"
    case routineVerification = "routine_verification"
    case newAccessGrant = "new_access_grant"
    case scopeEnlargement = "scope_enlargement"
}

public enum AuthSessionStatus: String, Codable, Sendable {
    case authenticated
    case challengeActive = "challenge_active"
    case humanRequired = "human_required"
    case verifying
    case cancelled
    case failed
}

public enum AuthIntent: String, Codable, Sendable {
    case recoverSession = "recover_session"
    case authenticate
}

public enum OTPChannel: String, Codable, Sendable {
    case email
    case messages
}

public enum RefusalReason: String, Error, Codable, Sendable, Equatable {
    case wrongRecipient = "wrong_recipient"
    case staleCode = "stale_code"
    case competingRequest = "competing_request"
    case ambiguousChallenge = "ambiguous_challenge"
    case cancelled
    case duplicateSubmission = "duplicate_submission"
    case accountMismatch = "account_mismatch"
    case accountBindingRequired = "account_binding_required"
    case identifierReadbackMismatch = "identifier_readback_mismatch"
    case ownerPresenceRequired = "owner_presence_required"
    case scopeEnlargementRefused = "scope_enlargement_refused"
    case newAccessGrantRequiresHuman = "new_access_grant_requires_human"
    case passkeyRequiresHuman = "passkey_requires_human"
    case captchaRequiresHuman = "captcha_requires_human"
    case passwordResetForbidden = "password_reset_forbidden"
    case untrustedOrigin = "untrusted_origin"
    case readbackFailed = "readback_failed"
    case sessionExpired = "session_expired"
    case missingCapabilityOrSource = "missing_capability_or_source"
    /// An external authentication effect may have happened but authoritative readback has not
    /// proven the outcome. Never a permission to resubmit; continue with readback only.
    case ambiguousResult = "ambiguous_result"
    /// A temporary provider, Roomies route or browser-surface failure before any external auth effect.
    case transientUnavailable = "transient_unavailable"
    case retryAttemptsExhausted = "retry_attempts_exhausted"
    case callerMismatch = "caller_mismatch"
    case destinationMismatch = "destination_mismatch"
    case continuationInvalid = "continuation_invalid"
}

/// Furthest point an authentication call reached. `impliesExternalEffect` marks stages that may
/// already have produced a provider-side or Roomies-side effect (submission, reconnect route, grant).
public enum AuthStage: String, Codable, Sendable, Equatable {
    case preflight
    case reserved
    case surfaceOpened = "surface_opened"
    case deviceCodeIssued = "device_code_issued"
    case reconnectTriggered = "reconnect_triggered"
    case identifierSubmitted = "identifier_submitted"
    case credentialSubmitted = "credential_submitted"
    case passkeyContinued = "passkey_continued"
    case codeSubmitted = "code_submitted"
    case grantAuthorized = "grant_authorized"
    case awaitingHuman = "awaiting_human"
    case readback
    case completed

    var rank: Int {
        switch self {
        case .preflight: return 0
        case .reserved: return 1
        case .surfaceOpened: return 2
        case .deviceCodeIssued, .reconnectTriggered: return 3
        case .identifierSubmitted: return 4
        case .credentialSubmitted, .passkeyContinued: return 5
        case .codeSubmitted, .grantAuthorized: return 6
        case .awaitingHuman: return 7
        case .readback: return 8
        case .completed: return 9
        }
    }

    /// Stages that, once attempted, may have produced a provider-side or Roomies-side effect.
    public var impliesExternalEffect: Bool {
        switch self {
        // A device code alone cannot authenticate or message the user, so it is not counted.
        case .reconnectTriggered, .identifierSubmitted, .credentialSubmitted,
             .passkeyContinued, .codeSubmitted, .grantAuthorized:
            return true
        default:
            return false
        }
    }
}

/// Why an authentication call is not (yet) authenticated. The class, not the session status,
/// decides whether an agent may continue, must wait for a person, or must stop.
public enum BlockerClass: String, Codable, Sendable, Equatable {
    /// Another execution (same call, same destination/account, or a continuation lease) owns the work.
    case inProgress = "in_progress"
    /// Temporary provider/Roomies/browser failure with no external auth effect. Same call may retry.
    case transientProviderOrBrowser = "transient_provider_or_browser"
    /// An effect may have happened; outcome unknown. Readback only, never resubmission.
    case ambiguousResult = "ambiguous_result"
    /// The enrolled owner must be physically present (Touch ID, passkey, password autofill unlock).
    case ownerPresence = "owner_presence"
    /// Only the user may decide (CAPTCHA/account protection, new access grant, scope enlargement).
    case userOnlyChallenge = "user_only_challenge"
    /// Fail-closed policy (wrong account/origin/caller/destination, reset, duplicate submission).
    case policyRefusal = "policy_refusal"
    /// Porter lacks a configured capability/source (not expected to clear by retrying).
    case capabilityUnavailable = "capability_unavailable"
    /// A previously ambiguous call was reconciled by authoritative readback: the bound account is
    /// NOT signed in, so the earlier step did not complete authentication. The call is closed.
    case resolvedNotAuthenticated = "resolved_not_authenticated"
    case cancelled
    case expired
}

public enum RetrySafety: String, Codable, Sendable, Equatable {
    /// No external auth effect happened; `porter_continue` (or the same idempotency key) starts
    /// the next bounded attempt of the SAME call.
    case safeToRetrySameCall = "safe_to_retry_same_call"
    /// Paused for a person; `porter_continue` watches the prepared surface and finishes automatically.
    case continueAfterHumanAction = "continue_after_human_action"
    /// An effect may exist; `porter_continue` only re-reads authoritative state and never resubmits.
    case readbackOnly = "readback_only"
    /// Another execution owns the call; poll `porter_status` and do not start work.
    case observeOnly = "observe_only"
    /// This call ended with a possible unresolved effect; inspect/owner review before any new call.
    case verifyBeforeNewCall = "verify_before_new_call"
    /// This call ended without a completed external effect; a NEW call is allowed.
    case newCallAllowed = "new_call_allowed"
    /// Policy refusal; fix binding/inputs or obtain an owner decision first.
    case doNotRetry = "do_not_retry"
}

public enum BlockerNextAction: String, Codable, Sendable, Equatable {
    case none
    case porterContinue = "porter_continue"
    case porterStatus = "porter_status"
    case ownerActionThenContinue = "owner_action_then_continue"
    case userDecisionRequired = "user_decision_required"
    case inspectThenDecide = "porter_inspect_then_decide"
    case fixBindingOrInputs = "fix_binding_or_inputs"
    case newAuthenticateCall = "new_authenticate_call"
}

/// Redacted, machine-actionable explanation attached to every non-authenticated result and receipt.
public struct BlockerDisposition: Codable, Sendable, Equatable {
    public var blockerClass: BlockerClass
    public var stage: AuthStage
    public var retrySafety: RetrySafety
    public var nextAction: BlockerNextAction
    public var externalEffectPossible: Bool
    public var detail: String
    public var underlyingReason: RefusalReason?
    public var retryAfterSeconds: Int?
    public var attempt: Int?
    public var maxAttempts: Int?

    public init(
        blockerClass: BlockerClass,
        stage: AuthStage,
        retrySafety: RetrySafety,
        nextAction: BlockerNextAction,
        externalEffectPossible: Bool,
        detail: String,
        underlyingReason: RefusalReason? = nil,
        retryAfterSeconds: Int? = nil,
        attempt: Int? = nil,
        maxAttempts: Int? = nil
    ) {
        self.blockerClass = blockerClass
        self.stage = stage
        self.retrySafety = retrySafety
        self.nextAction = nextAction
        self.externalEffectPossible = externalEffectPossible
        self.detail = detail
        self.underlyingReason = underlyingReason
        self.retryAfterSeconds = retryAfterSeconds
        self.attempt = attempt
        self.maxAttempts = maxAttempts
    }
}

public struct SurfaceElement: Codable, Sendable, Equatable {
    public var role: String
    public var label: String
    public var value: String?
    public var placeholder: String?
    public var autocomplete: String?
    public var inputType: String?
    public var elementToken: String?
    public var enabled: Bool
    public var inWebContent: Bool

    public init(
        role: String,
        label: String = "",
        value: String? = nil,
        placeholder: String? = nil,
        autocomplete: String? = nil,
        inputType: String? = nil,
        elementToken: String? = nil,
        enabled: Bool = true,
        inWebContent: Bool = false
    ) {
        self.role = role
        self.label = label
        self.value = value
        self.placeholder = placeholder
        self.autocomplete = autocomplete
        self.inputType = inputType
        self.elementToken = elementToken
        self.enabled = enabled
        self.inWebContent = inWebContent
    }
}

public struct SurfaceObservation: Codable, Sendable, Equatable {
    public var appBundleID: String
    public var appName: String
    public var pid: Int?
    public var windowID: Int?
    public var windowTitle: String
    public var urlOrigin: String?
    public var urlPath: String?
    public var pageText: String
    public var elements: [SurfaceElement]
    public var detectedAccountMask: String?
    public var detectedAccountCommitment: String?
    public var requestedScopes: [String]
    public var targetAppName: String?
    /// Transient raw account identifier extracted in-memory from visible AX/DOM text.
    /// Excluded from CodingKeys so it can NEVER be serialized to disk, MCP, or logs.
    public var detectedAccountRaw: String?

    enum CodingKeys: String, CodingKey {
        case appBundleID, appName, pid, windowID, windowTitle, urlOrigin, urlPath
        case pageText, elements, detectedAccountMask, detectedAccountCommitment
        case requestedScopes, targetAppName
    }

    public init(
        appBundleID: String,
        appName: String,
        pid: Int? = nil,
        windowID: Int? = nil,
        windowTitle: String = "",
        urlOrigin: String? = nil,
        urlPath: String? = nil,
        pageText: String = "",
        elements: [SurfaceElement] = [],
        detectedAccountMask: String? = nil,
        detectedAccountCommitment: String? = nil,
        requestedScopes: [String] = [],
        targetAppName: String? = nil,
        detectedAccountRaw: String? = nil
    ) {
        self.appBundleID = appBundleID
        self.appName = appName
        self.pid = pid
        self.windowID = windowID
        self.windowTitle = windowTitle
        self.urlOrigin = urlOrigin
        self.urlPath = urlPath
        self.pageText = pageText
        self.elements = elements
        self.detectedAccountMask = detectedAccountMask
        self.detectedAccountCommitment = detectedAccountCommitment
        self.requestedScopes = requestedScopes
        self.targetAppName = targetAppName
        self.detectedAccountRaw = detectedAccountRaw
    }
}

public struct ActiveSurfaceContext: Codable, Sendable, Equatable {
    public var appBundleID: String
    public var appName: String
    public var pid: Int?
    public var windowID: Int?
    public var windowTitle: String
    public var destinationOrigin: String
    public var detectedAccountCommitment: String?
    public var detectedAccountMask: String?
    public var authState: AuthSessionStatus
    public var challengeKind: ChallengeKind
    public var grantClassification: GrantClassification
    public var refusalReason: RefusalReason?
    public var requestedScopes: [String]

    public init(
        appBundleID: String,
        appName: String,
        pid: Int? = nil,
        windowID: Int? = nil,
        windowTitle: String,
        destinationOrigin: String,
        detectedAccountCommitment: String? = nil,
        detectedAccountMask: String? = nil,
        authState: AuthSessionStatus,
        challengeKind: ChallengeKind,
        grantClassification: GrantClassification,
        refusalReason: RefusalReason? = nil,
        requestedScopes: [String] = []
    ) {
        self.appBundleID = appBundleID
        self.appName = appName
        self.pid = pid
        self.windowID = windowID
        self.windowTitle = windowTitle
        self.destinationOrigin = destinationOrigin
        self.detectedAccountCommitment = detectedAccountCommitment
        self.detectedAccountMask = detectedAccountMask
        self.authState = authState
        self.challengeKind = challengeKind
        self.grantClassification = grantClassification
        self.refusalReason = refusalReason
        self.requestedScopes = requestedScopes
    }
}

public struct ReadbackProof: Codable, Sendable, Equatable {
    public var verified: Bool
    public var surface: String
    public var statusSummary: String
    public var measuredAt: String?
    public var previousMeasuredAt: String?
    public var metadata: [String: String]

    public init(
        verified: Bool,
        surface: String,
        statusSummary: String,
        measuredAt: String? = nil,
        previousMeasuredAt: String? = nil,
        metadata: [String: String] = [:]
    ) {
        self.verified = verified
        self.surface = surface
        self.statusSummary = statusSummary
        self.measuredAt = measuredAt
        self.previousMeasuredAt = previousMeasuredAt
        self.metadata = metadata
    }
}

public struct ScopedAuthResult: Codable, Sendable, Equatable {
    public var sessionID: String
    public var status: AuthSessionStatus
    public var challengeKind: ChallengeKind
    public var grantClassification: GrantClassification
    public var appBundleID: String?
    public var destination: String
    public var accountMatch: String
    public var resumeToken: String?
    public var resumeExpiresAt: String?
    public var preparedHumanStep: String?
    public var readback: ReadbackProof?
    public var receiptID: String
    public var refusalReason: RefusalReason?
    /// Present on every non-authenticated outcome: class, stage, retry safety and next action.
    public var blocker: BlockerDisposition?
    /// Caller-, session-, canonical-origin- and account-bound continuation (`prt_cnt_<id>.<sig>`),
    /// returned ONLY to the bound caller. Never persisted in receipts, pending state or logs.
    public var continuationToken: String?
    public var continuationExpiresAt: String?
    /// Stable identity of the logical call across bounded transient attempts (first session ID).
    public var callID: String?
    public var attempt: Int?

    public init(
        sessionID: String,
        status: AuthSessionStatus,
        challengeKind: ChallengeKind,
        grantClassification: GrantClassification,
        appBundleID: String? = nil,
        destination: String,
        accountMatch: String,
        resumeToken: String? = nil,
        resumeExpiresAt: String? = nil,
        preparedHumanStep: String? = nil,
        readback: ReadbackProof? = nil,
        receiptID: String,
        refusalReason: RefusalReason? = nil,
        blocker: BlockerDisposition? = nil,
        continuationToken: String? = nil,
        continuationExpiresAt: String? = nil,
        callID: String? = nil,
        attempt: Int? = nil
    ) {
        self.blocker = blocker
        self.continuationToken = continuationToken
        self.continuationExpiresAt = continuationExpiresAt
        self.callID = callID
        self.attempt = attempt
        self.sessionID = sessionID
        self.status = status
        self.challengeKind = challengeKind
        self.grantClassification = grantClassification
        self.appBundleID = appBundleID
        self.destination = destination
        self.accountMatch = accountMatch
        self.resumeToken = resumeToken
        self.resumeExpiresAt = resumeExpiresAt
        self.preparedHumanStep = preparedHumanStep
        self.readback = readback
        self.receiptID = receiptID
        self.refusalReason = refusalReason
    }
}

public struct PorterReceipt: Codable, Sendable, Equatable {
    public var receiptID: String
    public var sessionID: String
    public var callerAgent: String
    public var appBundleID: String?
    public var destination: String
    public var intent: AuthIntent
    public var grantClassification: GrantClassification
    public var challengesObserved: [ChallengeKind]
    public var status: AuthSessionStatus
    public var refusalReason: RefusalReason?
    public var otpChannel: OTPChannel?
    public var messageCommitment: String?
    public var codeCommitment: String?
    public var singleSubmissionArmed: Bool
    public var readback: ReadbackProof?
    public var preparedHumanStep: String?
    public var cleanedUpSurfaces: [String]
    public var startedAt: String
    public var finishedAt: String
    public var blocker: BlockerDisposition?
    public var callID: String?
    public var attempt: Int?

    public init(
        receiptID: String,
        sessionID: String,
        callerAgent: String,
        appBundleID: String? = nil,
        destination: String,
        intent: AuthIntent,
        grantClassification: GrantClassification,
        challengesObserved: [ChallengeKind],
        status: AuthSessionStatus,
        refusalReason: RefusalReason? = nil,
        otpChannel: OTPChannel? = nil,
        messageCommitment: String? = nil,
        codeCommitment: String? = nil,
        singleSubmissionArmed: Bool = false,
        readback: ReadbackProof? = nil,
        preparedHumanStep: String? = nil,
        cleanedUpSurfaces: [String] = [],
        startedAt: String,
        finishedAt: String,
        blocker: BlockerDisposition? = nil,
        callID: String? = nil,
        attempt: Int? = nil
    ) {
        self.blocker = blocker
        self.callID = callID
        self.attempt = attempt
        self.receiptID = receiptID
        self.sessionID = sessionID
        self.callerAgent = callerAgent
        self.appBundleID = appBundleID
        self.destination = destination
        self.intent = intent
        self.grantClassification = grantClassification
        self.challengesObserved = challengesObserved
        self.status = status
        self.refusalReason = refusalReason
        self.otpChannel = otpChannel
        self.messageCommitment = messageCommitment
        self.codeCommitment = codeCommitment
        self.singleSubmissionArmed = singleSubmissionArmed
        self.readback = readback
        self.preparedHumanStep = preparedHumanStep
        self.cleanedUpSurfaces = cleanedUpSurfaces
        self.startedAt = startedAt
        self.finishedAt = finishedAt
    }
}

public enum PorterDateFormat {
    public static func iso8601(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: date)
    }

    public static func parseISO8601(_ value: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = formatter.date(from: value) { return date }
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: value)
    }
}
