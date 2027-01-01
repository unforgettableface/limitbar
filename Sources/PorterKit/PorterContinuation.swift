import Foundation

// Durable, bound continuation for Porter's existing broker mechanisms.
//
// An agent executes through recoverable blockers with ONE agent-safe call, `porter_continue`,
// carrying a `prt_cnt_` token bound to (caller, session, receipt, call ID, canonical origin,
// capability, app, enrolled account alias + commitment, intent, attempt, expiry). Continuation:
//   * owner-presence / user-only pauses  -> watches the prepared task-owned surface (never approves);
//   * ambiguous results (possible effect) -> readback ONLY, never resubmits;
//   * transient pre-effect failures       -> the next bounded attempt of the SAME call;
//   * terminal outcomes                   -> returns the recorded receipt (and caller-bound resume).
// Overlapping callers and restarts are reconciled by a per-session single-flight lease, the
// immutable idempotency reservation, exclusive attempt records, and cross-process cancel markers.

/// Furthest stage a live session reached and whether an external effect may exist.
struct SessionTrace: Sendable, Equatable {
    var stage: AuthStage = .reserved
    var effect: Bool = false
    var transientHint: String?
}

/// Logical call identity carried across bounded transient attempts.
struct CallContext: Sendable, Equatable {
    var callID: String
    var attempt: Int
    var idempotencyScopeHash: String?
    var accountCommitment: String?
    var requestDestination: String
}

/// Everything needed to rebuild the SAME logical call for its next attempt.
struct CallBinding: Sendable, Equatable {
    var callID: String
    var sessionID: String
    var receiptID: String
    var callerAgent: String
    var destination: String
    var capabilityID: String
    var appBundleID: String?
    var accountAlias: String?
    var accountCommitment: String?
    var intent: AuthIntent
    var requestDestination: String
    var idempotencyScopeHash: String?
    var attempt: Int
}

extension CallBinding {
    init(payload p: ContinuationTokenPayload) {
        self.init(
            callID: p.callID,
            sessionID: p.sessionID,
            receiptID: p.receiptID,
            callerAgent: p.callerAgent,
            destination: p.destination,
            capabilityID: p.capabilityID,
            appBundleID: p.appBundleID,
            accountAlias: p.accountAlias,
            accountCommitment: p.accountCommitment,
            intent: p.intent,
            requestDestination: p.requestDestination,
            idempotencyScopeHash: p.idempotencyScopeHash,
            attempt: p.attempt
        )
    }
}

/// Exclusive, immutable record that attempt N of a call was started (hard-link published).
struct AttemptRecord: Codable, Sendable, Equatable {
    var callID: String
    var attempt: Int
    var sessionID: String
    var receiptID: String
    var previousSessionID: String
    var recordedAt: String
}

extension PorterEngine {
    public static let maxTransientAttempts = 3
    static let transientContinuationTTL: TimeInterval = 900
    static let continuationLeaseGrace: TimeInterval = 90
    private static let safeIDPattern = #"^[A-Za-z0-9_-]{4,64}$"#

    // MARK: - Stage / effect tracing

    /// Records that a session reached (or is about to attempt) `stage`. Called immediately BEFORE
    /// each effectful action so a crash or error afterwards is never mistaken for "no effect".
    func noteStage(_ sessionID: String, _ stage: AuthStage) {
        var trace = sessionTraces[sessionID] ?? SessionTrace()
        if stage.rank > trace.stage.rank { trace.stage = stage }
        if stage.impliesExternalEffect { trace.effect = true }
        trace.transientHint = nil
        sessionTraces[sessionID] = trace
    }

    /// Marks the next failure (until another stage is noted) as a temporary provider/browser failure.
    func noteTransient(_ sessionID: String, _ hint: String) {
        var trace = sessionTraces[sessionID] ?? SessionTrace()
        trace.transientHint = hint
        sessionTraces[sessionID] = trace
    }

    func currentTrace(_ sessionID: String, singleSubmissionArmed: Bool) -> SessionTrace {
        var trace = sessionTraces[sessionID] ?? SessionTrace()
        if singleSubmissionArmed, !trace.effect {
            trace.effect = true
            if trace.stage.rank < AuthStage.identifierSubmitted.rank { trace.stage = .identifierSubmitted }
        }
        return trace
    }

    func callContext(for sessionID: String) -> CallContext {
        callContexts[sessionID] ?? CallContext(
            callID: sessionID, attempt: 1, idempotencyScopeHash: nil, accountCommitment: nil, requestDestination: ""
        )
    }

    /// Rehydrates trace + call identity from durable pending state (after restart or in another process).
    func restoreContext(_ state: PendingChallengeState) {
        if sessionTraces[state.sessionID] == nil {
            let effect = state.externalEffectPossible || state.identifierSubmissionArmed
            sessionTraces[state.sessionID] = SessionTrace(
                stage: state.stage ?? (effect ? .identifierSubmitted : .surfaceOpened),
                effect: effect
            )
        }
        if callContexts[state.sessionID] == nil {
            callContexts[state.sessionID] = CallContext(
                callID: state.callID ?? state.sessionID,
                attempt: state.attempt ?? 1,
                idempotencyScopeHash: nil,
                accountCommitment: state.accountCommitment,
                requestDestination: state.destination
            )
        }
    }

    /// Opens a task-owned tab through the existing driver, recording the stage or a transient hint.
    func openTaskOwnedTab(
        _ driver: SurfaceDriverProtocol,
        url: String,
        incognito: Bool,
        sessionID: String
    ) async throws -> TrackedSurface {
        do {
            let tab = try await driver.openBrowserTab(url: url, incognito: incognito)
            noteStage(sessionID, .surfaceOpened)
            return tab
        } catch let reason as RefusalReason where reason == .untrustedOrigin {
            throw reason
        } catch {
            noteTransient(sessionID, "browser_surface_unavailable")
            throw error
        }
    }

    static func sanitizedRequestDestination(_ raw: String, canonical: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if !ProviderCapability.normalizeOrigin(trimmed).isEmpty,
           var comp = URLComponents(string: trimmed) {
            comp.query = nil
            comp.fragment = nil
            comp.user = nil
            comp.password = nil
            if let clean = comp.url?.absoluteString { return clean }
        }
        if trimmed.range(of: #"^[A-Za-z0-9._-]{1,64}$"#, options: .regularExpression) != nil {
            return trimmed
        }
        return canonical
    }

    // MARK: - Blocker classification (pure)

    static func classifyFailure(
        reason: RefusalReason,
        effectPossible: Bool,
        stage: AuthStage,
        transientHint: String?,
        attempt: Int,
        maxAttempts: Int
    ) -> BlockerDisposition {
        func make(
            _ cls: BlockerClass, _ safety: RetrySafety, _ next: BlockerNextAction, _ detail: String,
            retryAfter: Int? = nil, effect: Bool? = nil
        ) -> BlockerDisposition {
            BlockerDisposition(
                blockerClass: cls, stage: stage, retrySafety: safety, nextAction: next,
                externalEffectPossible: effect ?? effectPossible, detail: detail, underlyingReason: reason,
                retryAfterSeconds: retryAfter, attempt: attempt, maxAttempts: maxAttempts
            )
        }
        let inspectFirst = "An external authentication step may already have been sent; inspect the destination (porter_inspect) and have the owner confirm before any new call."
        switch reason {
        case .cancelled:
            return effectPossible
                ? make(.cancelled, .verifyBeforeNewCall, .inspectThenDecide, "Cancelled after a possible external authentication step. " + inspectFirst)
                : make(.cancelled, .newCallAllowed, .newAuthenticateCall, "Cancelled before any external authentication effect.")
        case .sessionExpired:
            return effectPossible
                ? make(.expired, .verifyBeforeNewCall, .inspectThenDecide, "The call expired (TTL) without an authoritative outcome. " + inspectFirst)
                : make(.expired, .newCallAllowed, .newAuthenticateCall, "The call expired before any external authentication effect; a new call is allowed.")
        case .duplicateSubmission:
            return make(.policyRefusal, .verifyBeforeNewCall, .inspectThenDecide,
                        "Porter refused to submit the same identifier or code twice. " + inspectFirst, effect: true)
        case .accountMismatch, .accountBindingRequired, .identifierReadbackMismatch, .untrustedOrigin,
             .passwordResetForbidden, .wrongRecipient, .callerMismatch, .destinationMismatch, .continuationInvalid:
            let detail: String
            switch reason {
            case .accountMismatch: detail = "A different or ambiguous account was observed; Porter never switches or retargets accounts."
            case .accountBindingRequired: detail = "This destination requires an explicitly enrolled account alias (owner: porter enroll-account)."
            case .identifierReadbackMismatch: detail = "The filled identifier did not read back as the complete enrolled account; nothing was submitted."
            case .untrustedOrigin: detail = "The surface left the capability's exact canonical origin allowlist."
            case .passwordResetForbidden: detail = "Password reset / recovery is never automated."
            case .wrongRecipient: detail = "A verification code was not bound to the enrolled recipient."
            case .callerMismatch: detail = "The continuation belongs to a different caller agent."
            case .destinationMismatch: detail = "The continuation is bound to a different canonical origin (pass ScopedAuthResult.destination verbatim, never an alias)."
            default: detail = "The continuation token is unknown, tampered, or does not match this session."
            }
            return effectPossible
                ? make(.policyRefusal, .verifyBeforeNewCall, .inspectThenDecide, detail + " " + inspectFirst)
                : make(.policyRefusal, .doNotRetry, .fixBindingOrInputs, detail)
        case .captchaRequiresHuman, .newAccessGrantRequiresHuman, .scopeEnlargementRefused:
            return make(.userOnlyChallenge, effectPossible ? .verifyBeforeNewCall : .newCallAllowed, .userDecisionRequired,
                        "Only the user may clear this (CAPTCHA/account protection, new access grant or larger scope); agents never automate it.")
        case .passkeyRequiresHuman, .ownerPresenceRequired:
            return make(.ownerPresence, effectPossible ? .verifyBeforeNewCall : .newCallAllowed, .ownerActionThenContinue,
                        "The enrolled owner must be present (Touch ID, hardware passkey or password autofill unlock).")
        case .competingRequest, .ambiguousChallenge:
            if effectPossible {
                return make(.ambiguousResult, .readbackOnly, .porterContinue,
                            "A possible external step overlapped another challenge; Porter will only read back the outcome.")
            }
            return make(.inProgress, .safeToRetrySameCall, .porterContinue,
                        "Another session holds this destination/account or an overlapping verification channel; this call performed no external effect. porter_continue after retry_after_seconds.",
                        retryAfter: 30)
        case .retryAttemptsExhausted:
            return make(.transientProviderOrBrowser, .newCallAllowed, .newAuthenticateCall,
                        "Bounded transient attempts for this call are exhausted without any external authentication effect; start a new call when the provider/browser is healthy.",
                        effect: false)
        case .ambiguousResult:
            return make(.ambiguousResult, .readbackOnly, .porterContinue,
                        "An external authentication step may have completed but has not been proven. porter_continue performs readback only and never resubmits.",
                        retryAfter: 10, effect: true)
        case .transientUnavailable, .readbackFailed, .missingCapabilityOrSource, .staleCode:
            if effectPossible {
                return make(.ambiguousResult, .readbackOnly, .porterContinue,
                            "An external authentication step may have been sent but authoritative readback did not prove the outcome. porter_continue performs readback only and never resubmits.",
                            retryAfter: 10)
            }
            if reason == .missingCapabilityOrSource, transientHint == nil {
                return make(.capabilityUnavailable, .newCallAllowed, .fixBindingOrInputs,
                            "A required Porter source, driver, adapter or local storage is unavailable; no external effect occurred.")
            }
            if attempt >= maxAttempts {
                return make(.transientProviderOrBrowser, .newCallAllowed, .newAuthenticateCall,
                            "Temporary \(transientHint ?? "provider/browser") failure on the final bounded attempt; no external authentication effect occurred.")
            }
            return make(.transientProviderOrBrowser, .safeToRetrySameCall, .porterContinue,
                        "Temporary \(transientHint ?? "provider/browser") failure before any external authentication effect; porter_continue runs the next bounded attempt of the same call.",
                        retryAfter: 5 * max(attempt, 1))
        }
    }

    static func classifyHumanPause(
        challengeKind: ChallengeKind,
        refusal: RefusalReason?,
        stage: AuthStage,
        effectPossible: Bool
    ) -> BlockerDisposition {
        let userOnlyRefusals: Set<RefusalReason> = [.captchaRequiresHuman, .newAccessGrantRequiresHuman, .scopeEnlargementRefused]
        let isUserOnly = refusal.map { userOnlyRefusals.contains($0) } ?? false
            || challengeKind == .captchaOrAccountProtection
            || challengeKind == .oauthConsentGrant
        if isUserOnly {
            let detail: String
            if refusal == .newAccessGrantRequiresHuman || refusal == .scopeEnlargementRefused || challengeKind == .oauthConsentGrant {
                detail = "A new or larger access grant needs the owner's decision: review the prepared consent and run `porter owner-approve --session <session_id>` (owner CLI only), then porter_continue."
            } else {
                detail = "A CAPTCHA, anti-bot or account-protection gate is shown; only the user may complete it in the prepared task-owned surface, then porter_continue."
            }
            return BlockerDisposition(
                blockerClass: .userOnlyChallenge, stage: stage, retrySafety: .continueAfterHumanAction,
                nextAction: .userDecisionRequired, externalEffectPossible: effectPossible, detail: detail,
                underlyingReason: refusal, retryAfterSeconds: 15
            )
        }
        return BlockerDisposition(
            blockerClass: .ownerPresence, stage: stage, retrySafety: .continueAfterHumanAction,
            nextAction: .ownerActionThenContinue, externalEffectPossible: effectPossible,
            detail: "The enrolled owner completes the owner-presence step (Touch ID, passkey or password autofill) in the prepared task-owned surface; porter_continue then finishes verification, code binding, readback and cleanup automatically.",
            underlyingReason: refusal, retryAfterSeconds: 10
        )
    }

    func pendingBlocker(_ state: PendingChallengeState) -> BlockerDisposition {
        let effect = state.externalEffectPossible || state.identifierSubmissionArmed
        let stage = state.stage ?? (effect ? .identifierSubmitted : .surfaceOpened)
        if state.status == .verifying {
            return Self.classifyFailure(
                reason: .ambiguousResult, effectPossible: true, stage: stage, transientHint: nil,
                attempt: state.attempt ?? 1, maxAttempts: Self.maxTransientAttempts
            )
        }
        return Self.classifyHumanPause(
            challengeKind: state.challengeKind, refusal: state.refusalReason, stage: stage, effectPossible: effect
        )
    }

    // MARK: - Continuation minting

    func mintContinuation(
        sessionID: String,
        receiptID: String,
        req: AuthenticateRequest,
        capability: ProviderCapability,
        expiresAt: Date
    ) async -> (token: String, expiresAt: String)? {
        let ctx = callContext(for: sessionID)
        let destination = capability.canonicalOrigin ?? capability.allowedOrigins.first ?? req.destination
        var commitment = ctx.accountCommitment
        if commitment == nil,
           let alias = req.accountAlias?.trimmingCharacters(in: .whitespacesAndNewlines), !alias.isEmpty {
            commitment = await vault.resolveAccountCommitment(alias: alias)
        }
        let requestDestination = ctx.requestDestination.isEmpty
            ? Self.sanitizedRequestDestination(req.destination, canonical: destination)
            : ctx.requestDestination
        return try? await vault.mintContinuationToken(
            sessionID: sessionID,
            receiptID: receiptID,
            callID: ctx.callID,
            callerAgent: req.callerAgent,
            destination: destination,
            capabilityID: capability.id,
            appBundleID: req.appBundleID,
            accountAlias: req.accountAlias,
            accountCommitment: commitment,
            intent: req.intent,
            requestDestination: requestDestination,
            idempotencyScopeHash: ctx.idempotencyScopeHash,
            attempt: ctx.attempt,
            expiresAt: expiresAt
        )
    }

    // MARK: - Ambiguous hold (verifying)

    func holdAmbiguousSession(
        sessionID: String,
        receiptID: String,
        req: AuthenticateRequest,
        capability: ProviderCapability,
        grantClassification: GrantClassification,
        challenges: [ChallengeKind],
        otpChannel: OTPChannel?,
        messageCommitment: String?,
        codeCommitment: String?,
        singleSubmissionArmed: Bool,
        readback: ReadbackProof?,
        cleanedUp: [String],
        retainedSurfaces: [TrackedSurface],
        startedAt: Date,
        knownSecrets: [String],
        disposition: BlockerDisposition
    ) async -> ScopedAuthResult {
        let now = Date()
        let destination = capability.canonicalOrigin ?? capability.allowedOrigins.first ?? req.destination
        let ctx = callContext(for: sessionID)
        let expires = now.addingTimeInterval(Self.defaultPendingTTL)
        var commitment = ctx.accountCommitment
        if commitment == nil,
           let alias = req.accountAlias?.trimmingCharacters(in: .whitespacesAndNewlines), !alias.isEmpty {
            commitment = await vault.resolveAccountCommitment(alias: alias)
        }
        var held = disposition
        let state = PendingChallengeState(
            sessionID: sessionID,
            receiptID: receiptID,
            callerAgent: req.callerAgent,
            capabilityID: capability.id,
            destination: destination,
            appBundleID: req.appBundleID,
            accountAlias: req.accountAlias,
            accountCommitment: commitment,
            identifierSubmissionArmed: true,
            intent: req.intent,
            status: .verifying,
            challengeKind: challenges.last ?? .none,
            grantClassification: grantClassification,
            trackedSurfaces: retainedSurfaces,
            challengesObserved: challenges,
            startedAt: PorterDateFormat.iso8601(startedAt),
            updatedAt: PorterDateFormat.iso8601(now),
            expiresAt: PorterDateFormat.iso8601(expires),
            readback: readback,
            refusalReason: .ambiguousResult,
            stage: held.stage,
            externalEffectPossible: true,
            callID: ctx.callID,
            attempt: ctx.attempt,
            blocker: held
        )
        let persisted = savePendingState(state)
        var cleaned = cleanedUp
        if persisted {
            if !retainedSurfaces.isEmpty { activeTrackedSurfaces[sessionID] = retainedSurfaces }
        } else {
            // Without durable pending state nothing can reconcile later: close surfaces, keep the
            // destination reserved (fail closed) and require inspection before any new call.
            activeTrackedSurfaces.removeValue(forKey: sessionID)
            await cleanupSurfaces(retainedSurfaces)
            cleaned.append(contentsOf: retainedSurfaces.map(\.identifier))
            held.retrySafety = .verifyBeforeNewCall
            held.nextAction = .inspectThenDecide
            held.detail += " Pending state could not be persisted; the destination stays reserved until porter_cancel."
        }
        let receipt = PorterReceipt(
            receiptID: receiptID,
            sessionID: sessionID,
            callerAgent: req.callerAgent,
            appBundleID: req.appBundleID,
            destination: destination,
            intent: req.intent,
            grantClassification: grantClassification,
            challengesObserved: challenges,
            status: .verifying,
            refusalReason: .ambiguousResult,
            otpChannel: otpChannel,
            messageCommitment: messageCommitment,
            codeCommitment: codeCommitment,
            singleSubmissionArmed: singleSubmissionArmed || held.externalEffectPossible,
            readback: readback,
            cleanedUpSurfaces: cleaned,
            startedAt: PorterDateFormat.iso8601(startedAt),
            finishedAt: PorterDateFormat.iso8601(now),
            blocker: held,
            callID: ctx.callID,
            attempt: ctx.attempt
        )
        try? await vault.saveReceipt(receipt, knownSecrets: knownSecrets)
        // Locks are intentionally retained: no competing sign-in while the outcome is unknown.
        var continuation: (token: String, expiresAt: String)?
        if persisted {
            continuation = await mintContinuation(
                sessionID: sessionID, receiptID: receiptID, req: req, capability: capability, expiresAt: expires
            )
        }
        return ScopedAuthResult(
            sessionID: sessionID,
            status: .verifying,
            challengeKind: challenges.last ?? .none,
            grantClassification: grantClassification,
            appBundleID: req.appBundleID,
            destination: destination,
            accountMatch: "unverified_pending_readback",
            readback: readback,
            receiptID: receiptID,
            refusalReason: .ambiguousResult,
            blocker: held,
            continuationToken: continuation?.token,
            continuationExpiresAt: continuation?.expiresAt,
            callID: ctx.callID,
            attempt: ctx.attempt
        )
    }

    // MARK: - Agent-safe continuation (porter_continue)

    /// Continues exactly the call bound into `token`. Never approves grants, never performs
    /// human-only steps, never resubmits after a possible effect, and never changes account.
    public func continueSession(
        token: String,
        callerAgent: String,
        destination: String? = nil,
        sessionID expectedSessionID: String? = nil,
        maxWaitSeconds: Int = 60
    ) async -> ScopedAuthResult {
        let started = Date()
        let wait = min(max(maxWaitSeconds, 1), 600)
        let payload: ContinuationTokenPayload
        let expected = expectedSessionID?.trimmingCharacters(in: .whitespacesAndNewlines)
        func matchesExpected(_ p: ContinuationTokenPayload) -> Bool {
            guard let expected, !expected.isEmpty else { return true }
            return expected == p.sessionID
        }
        switch await vault.validateContinuationToken(token, callerAgent: callerAgent, destination: destination) {
        case .valid(let p):
            guard matchesExpected(p) else {
                return await refuseContinuation(reason: .continuationInvalid, payload: nil, callerAgent: callerAgent, destination: destination, token: token, started: started)
            }
            payload = p
        case .refused(let reason, let p):
            // Only a correctly signed token with matching caller and origin can reach the expiry path.
            guard reason == .sessionExpired, let p, p.callerAgent == callerAgent else {
                return await refuseContinuation(reason: reason, payload: nil, callerAgent: callerAgent, destination: destination, token: token, started: started)
            }
            // A caller-supplied session constraint applies BEFORE any cleanup or terminal readback.
            guard matchesExpected(p) else {
                return await refuseContinuation(reason: .continuationInvalid, payload: nil, callerAgent: callerAgent, destination: destination, token: token, started: started)
            }
            func matchesPending(_ state: PendingChallengeState) -> Bool {
                state.receiptID == p.receiptID && state.callerAgent == p.callerAgent
                    && state.capabilityID == p.capabilityID && state.destination == p.destination
                    && state.accountAlias == p.accountAlias
                    && (p.accountAlias == nil || state.accountCommitment == p.accountCommitment)
            }
            let binding = CallBinding(payload: p)
            if let state = loadPendingState(sessionID: p.sessionID) {
                guard matchesPending(state) else {
                    return await refuseContinuation(reason: .continuationInvalid, payload: nil, callerAgent: callerAgent, destination: destination, token: token, started: started)
                }
                // The token's TTL is not proof that the retained session itself has expired.
                guard isPendingStateExpired(state) else {
                    return await refuseContinuation(reason: .sessionExpired, payload: nil, callerAgent: callerAgent, destination: destination, token: token, started: started)
                }
                guard let lease = acquireContinuationLease(sessionID: p.sessionID, ttl: TimeInterval(wait) + Self.continuationLeaseGrace) else {
                    return await inProgressObservation(binding)
                }
                defer { releaseContinuationLease(sessionID: p.sessionID, owner: lease) }
                // Re-read after obtaining the same lease used by valid continuations.
                guard let current = loadPendingState(sessionID: p.sessionID), matchesPending(current),
                      isPendingStateExpired(current) else {
                    return await refuseContinuation(reason: .sessionExpired, payload: nil, callerAgent: callerAgent, destination: destination, token: token, started: started)
                }
                return await expirePendingState(current)
            }
            // An expired token for a finished call may read only its own matching receipt.
            if let receipt = await vault.loadReceipt(id: p.receiptID),
               receipt.sessionID == p.sessionID, receipt.callerAgent == p.callerAgent,
               receipt.destination == p.destination {
                if receipt.status == .authenticated {
                    return await recoveredAuthenticated(receipt, binding: binding)
                }
                return terminalResult(receipt, binding: binding)
            }
            return await refuseContinuation(reason: reason, payload: nil, callerAgent: callerAgent, destination: destination, token: token, started: started)
        }
        let capability = resolveCapability(destination: payload.capabilityID, appBundleID: payload.appBundleID)
        guard capability.id == payload.capabilityID,
              (capability.canonicalOrigin ?? capability.allowedOrigins.first) == payload.destination else {
            return await refuseContinuation(reason: .destinationMismatch, payload: payload, callerAgent: callerAgent, destination: destination, token: token, started: started)
        }
        // The enrolled account behind the alias must still be the one this call was bound to.
        if let alias = payload.accountAlias?.trimmingCharacters(in: .whitespacesAndNewlines), !alias.isEmpty {
            let current = await vault.resolveAccountCommitment(alias: alias)
            if current != payload.accountCommitment {
                if let state = loadPendingState(sessionID: payload.sessionID), state.receiptID == payload.receiptID {
                    return await failRetargetedPendingState(state)
                }
                return await refuseContinuation(reason: .accountMismatch, payload: payload, callerAgent: callerAgent, destination: destination, token: token, started: started)
            }
        }
        let binding = CallBinding(payload: payload)
        if isSessionCancelled(payload.sessionID) || isSessionCancelled(payload.callID) {
            return await cancel(sessionID: payload.sessionID)
        }
        guard let lease = acquireContinuationLease(
            sessionID: payload.sessionID, ttl: TimeInterval(wait) + Self.continuationLeaseGrace
        ) else {
            return await inProgressObservation(binding)
        }
        let result = await continueLeased(payload: payload, binding: binding, wait: wait, token: token, started: started)
        releaseContinuationLease(sessionID: payload.sessionID, owner: lease)
        return await decorate(result, callerAgent: callerAgent, binding: binding)
    }

    private func continueLeased(
        payload: ContinuationTokenPayload,
        binding: CallBinding,
        wait: Int,
        token: String,
        started: Date
    ) async -> ScopedAuthResult {
        if let state = loadPendingState(sessionID: payload.sessionID) {
            guard state.receiptID == payload.receiptID,
                  state.callerAgent == payload.callerAgent,
                  state.capabilityID == payload.capabilityID,
                  state.destination == payload.destination,
                  state.accountAlias == payload.accountAlias,
                  payload.accountAlias == nil || state.accountCommitment == payload.accountCommitment else {
                return await refuseContinuation(reason: .continuationInvalid, payload: payload, callerAgent: payload.callerAgent, destination: payload.destination, token: token, started: started)
            }
            restoreContext(state)
            if isPendingStateExpired(state) {
                return await expirePendingState(state)
            }
            switch state.status {
            case .verifying:
                return await reconcileAmbiguous(state, maxWaitSeconds: wait)
            case .humanRequired:
                return await resumePendingChallengeCore(sessionID: state.sessionID, maxWaitSeconds: wait)
            default:
                if let current = await status(sessionID: state.sessionID) { return current }
            }
        }
        if let receipt = await vault.loadReceipt(id: payload.receiptID),
           receipt.sessionID == payload.sessionID,
           receipt.callerAgent == payload.callerAgent,
           receipt.destination == payload.destination {
            switch receipt.status {
            case .authenticated:
                return await recoveredAuthenticated(receipt, binding: binding)
            case .failed where receipt.blocker?.retrySafety == .safeToRetrySameCall:
                return await startNextAttempt(binding)
            default:
                return terminalResult(receipt, binding: binding)
            }
        }
        // Another caller may already have advanced this call to a later attempt.
        if let latest = latestAttemptRecord(callID: payload.callID), latest.sessionID != payload.sessionID {
            return await observeAttempt(latest, binding: binding)
        }
        return await refuseContinuation(reason: .continuationInvalid, payload: payload, callerAgent: payload.callerAgent, destination: payload.destination, token: token, started: started)
    }

    /// Owner CLI `porter resume` and internal callers share the same single-flight lease, and an
    /// ambiguous (`verifying`) session is only ever reconciled by readback.
    public func resumePendingChallenge(sessionID: String, maxWaitSeconds: Int = 120) async -> ScopedAuthResult {
        if isSessionCancelled(sessionID) {
            return await cancel(sessionID: sessionID)
        }
        guard let lease = acquireContinuationLease(
            sessionID: sessionID, ttl: TimeInterval(max(maxWaitSeconds, 15)) + Self.continuationLeaseGrace
        ) else {
            if var observed = await status(sessionID: sessionID) {
                observed.blocker = inProgressBlocker(base: observed.blocker, attempt: observed.attempt)
                return observed
            }
            return ScopedAuthResult(
                sessionID: sessionID, status: .failed, challengeKind: .none, grantClassification: .routineVerification,
                destination: "unknown", accountMatch: "none", receiptID: "prt_rcpt_\(PorterVault.randomHex(bytes: 8))",
                refusalReason: .competingRequest, blocker: inProgressBlocker(base: nil, attempt: nil)
            )
        }
        var result: ScopedAuthResult
        if let state = loadPendingState(sessionID: sessionID), state.status == .verifying {
            restoreContext(state)
            if isPendingStateExpired(state) {
                result = await expirePendingState(state)
            } else {
                result = await reconcileAmbiguous(state, maxWaitSeconds: maxWaitSeconds)
            }
        } else {
            result = await resumePendingChallengeCore(sessionID: sessionID, maxWaitSeconds: maxWaitSeconds)
        }
        releaseContinuationLease(sessionID: sessionID, owner: lease)
        if result.blocker == nil, result.status != .authenticated,
           let state = loadPendingState(sessionID: sessionID) {
            result.blocker = state.blocker ?? pendingBlocker(state)
            result.callID = result.callID ?? state.callID ?? state.sessionID
            result.attempt = result.attempt ?? state.attempt ?? 1
        }
        return result
    }

    // MARK: - Bounded transient attempts of the SAME call

    func startNextAttempt(_ b: CallBinding) async -> ScopedAuthResult {
        let next = b.attempt + 1
        if isSessionCancelled(b.callID) || isSessionCancelled(b.sessionID) {
            return await cancel(sessionID: b.sessionID)
        }
        if let existing = loadAttempt(callID: b.callID, attempt: next) {
            return await observeAttempt(existing, binding: b)
        }
        guard next <= Self.maxTransientAttempts else {
            return ScopedAuthResult(
                sessionID: b.sessionID, status: .failed, challengeKind: .none, grantClassification: .routineVerification,
                appBundleID: b.appBundleID, destination: b.destination, accountMatch: "unverified", receiptID: b.receiptID,
                refusalReason: .retryAttemptsExhausted,
                blocker: Self.classifyFailure(
                    reason: .retryAttemptsExhausted, effectPossible: false, stage: .reserved, transientHint: nil,
                    attempt: b.attempt, maxAttempts: Self.maxTransientAttempts
                ),
                callID: b.callID, attempt: b.attempt
            )
        }
        if let alias = b.accountAlias?.trimmingCharacters(in: .whitespacesAndNewlines), !alias.isEmpty,
           await vault.resolveAccountCommitment(alias: alias) != b.accountCommitment {
            return bindingRefusal(b, reason: .accountMismatch)
        }
        let capability = resolveCapability(destination: b.capabilityID, appBundleID: b.appBundleID)
        guard capability.id == b.capabilityID,
              (capability.canonicalOrigin ?? capability.allowedOrigins.first) == b.destination else {
            return bindingRefusal(b, reason: .destinationMismatch)
        }
        let now = Date()
        let sessionID = "prt_ses_\(PorterVault.randomHex(bytes: 8))"
        let receiptID = "prt_rcpt_\(PorterVault.randomHex(bytes: 8))"
        let lockKey = "\(capability.id)|\(b.accountCommitment ?? "default")"
        if let owner = activeDestinationLocks[lockKey], isSessionCancelled(owner) {
            activeDestinationLocks.removeValue(forKey: lockKey)
        }
        let acquired: Bool
        if activeDestinationLocks[lockKey] == nil {
            acquired = await acquireCrossProcessLock(lockKey: lockKey, sessionID: sessionID)
        } else {
            acquired = false
        }
        guard acquired else {
            return ScopedAuthResult(
                sessionID: b.sessionID, status: .failed, challengeKind: .none, grantClassification: .routineVerification,
                appBundleID: b.appBundleID, destination: b.destination, accountMatch: "unverified", receiptID: b.receiptID,
                refusalReason: .competingRequest,
                blocker: Self.classifyFailure(
                    reason: .competingRequest, effectPossible: false, stage: .reserved, transientHint: nil,
                    attempt: b.attempt, maxAttempts: Self.maxTransientAttempts
                ),
                callID: b.callID, attempt: b.attempt
            )
        }
        let record = AttemptRecord(
            callID: b.callID, attempt: next, sessionID: sessionID, receiptID: receiptID,
            previousSessionID: b.sessionID, recordedAt: PorterDateFormat.iso8601(now)
        )
        guard reserveAttempt(record) else {
            releaseLocks(forSession: sessionID)
            if let existing = loadAttempt(callID: b.callID, attempt: next) {
                return await observeAttempt(existing, binding: b)
            }
            return bindingRefusal(b, reason: .missingCapabilityOrSource)
        }
        activeDestinationLocks[lockKey] = sessionID
        callContexts[sessionID] = CallContext(
            callID: b.callID, attempt: next, idempotencyScopeHash: b.idempotencyScopeHash,
            accountCommitment: b.accountCommitment, requestDestination: b.requestDestination
        )
        sessionTraces[sessionID] = SessionTrace(stage: .reserved)
        let req = AuthenticateRequest(
            callerAgent: b.callerAgent,
            destination: b.requestDestination,
            appBundleID: b.appBundleID,
            accountAlias: b.accountAlias,
            intent: b.intent
        )
        let result = await executeMechanism(
            sessionID: sessionID, receiptID: receiptID, req: req, capability: capability,
            expectedCommitment: b.accountCommitment, startedAt: now
        )
        if result.status != .humanRequired, result.status != .verifying, activeDestinationLocks[lockKey] == sessionID {
            activeDestinationLocks.removeValue(forKey: lockKey)
        }
        return result
    }

    private func bindingRefusal(_ b: CallBinding, reason: RefusalReason) -> ScopedAuthResult {
        ScopedAuthResult(
            sessionID: b.sessionID, status: .failed, challengeKind: .none, grantClassification: .routineVerification,
            appBundleID: b.appBundleID, destination: b.destination,
            accountMatch: reason == .accountMismatch ? "mismatch_refused" : "refused",
            receiptID: b.receiptID, refusalReason: reason,
            blocker: Self.classifyFailure(
                reason: reason, effectPossible: false, stage: .reserved, transientHint: nil,
                attempt: b.attempt, maxAttempts: Self.maxTransientAttempts
            ),
            callID: b.callID, attempt: b.attempt
        )
    }

    private func observeAttempt(_ existing: AttemptRecord, binding b: CallBinding) async -> ScopedAuthResult {
        if let receipt = await vault.loadReceipt(id: existing.receiptID),
           receipt.sessionID == existing.sessionID, receipt.status == .authenticated {
            return await recoveredAuthenticated(receipt, binding: b)
        }
        if var observed = await status(sessionID: existing.sessionID) {
            observed.callID = b.callID
            observed.attempt = existing.attempt
            if observed.continuationToken == nil,
               observed.status == .humanRequired || observed.status == .verifying
                || observed.blocker?.retrySafety == .safeToRetrySameCall,
               let c = await vault.recoverActiveContinuationToken(sessionID: existing.sessionID, callerAgent: b.callerAgent) {
                observed.continuationToken = c.token
                observed.continuationExpiresAt = c.expiresAt
            }
            return observed
        }
        // Reserved but not visible yet: executing elsewhere or stopped after a possible effect.
        return ScopedAuthResult(
            sessionID: existing.sessionID, status: .failed, challengeKind: .none, grantClassification: .routineVerification,
            appBundleID: b.appBundleID, destination: b.destination, accountMatch: "in_progress_or_uncertain",
            receiptID: existing.receiptID, refusalReason: .competingRequest,
            blocker: inProgressBlocker(base: nil, attempt: existing.attempt),
            callID: b.callID, attempt: existing.attempt
        )
    }

    // MARK: - Terminal / observation helpers

    private func recoveredAuthenticated(_ receipt: PorterReceipt, binding b: CallBinding) async -> ScopedAuthResult {
        guard receipt.readback?.verified == true else { return terminalResult(receipt, binding: b) }
        if let recovered = await vault.recoverActiveResumeToken(
            sessionID: receipt.sessionID, callerAgent: b.callerAgent, destination: receipt.destination
        ), let tokenPayload = await vault.validateResumeToken(recovered.token, callerAgent: b.callerAgent, destination: receipt.destination),
           tokenPayload.capabilityID == b.capabilityID,
           b.accountAlias == nil || tokenPayload.accountCommitment == b.accountCommitment {
            if isSessionCancelled(receipt.sessionID) || isSessionCancelled(b.callID) {
                return await cancel(sessionID: receipt.sessionID)
            }
            return ScopedAuthResult(
                sessionID: receipt.sessionID, status: .authenticated,
                challengeKind: receipt.challengesObserved.last ?? .existingSession,
                grantClassification: receipt.grantClassification, appBundleID: receipt.appBundleID,
                destination: receipt.destination, accountMatch: "verified",
                resumeToken: recovered.token, resumeExpiresAt: recovered.expiresAt,
                readback: receipt.readback, receiptID: receipt.receiptID,
                callID: receipt.callID ?? b.callID, attempt: receipt.attempt ?? b.attempt
            )
        }
        return ScopedAuthResult(
            sessionID: receipt.sessionID, status: .failed,
            challengeKind: receipt.challengesObserved.last ?? .existingSession,
            grantClassification: receipt.grantClassification, appBundleID: receipt.appBundleID,
            destination: receipt.destination, accountMatch: "expired", receiptID: receipt.receiptID,
            refusalReason: .sessionExpired,
            blocker: BlockerDisposition(
                blockerClass: .expired, stage: .completed, retrySafety: .newCallAllowed,
                nextAction: .newAuthenticateCall, externalEffectPossible: false,
                detail: "This call authenticated earlier, but its scoped resume token expired; a new recover_session call reuses the existing session when it is still healthy.",
                underlyingReason: .sessionExpired
            ),
            callID: receipt.callID ?? b.callID, attempt: receipt.attempt ?? b.attempt
        )
    }

    private func terminalResult(_ receipt: PorterReceipt, binding b: CallBinding) -> ScopedAuthResult {
        var blocker = receipt.blocker ?? Self.classifyFailure(
            reason: receipt.refusalReason ?? .readbackFailed,
            effectPossible: receipt.singleSubmissionArmed || receipt.codeCommitment != nil,
            stage: .reserved, transientHint: nil, attempt: receipt.attempt ?? b.attempt,
            maxAttempts: Self.maxTransientAttempts
        )
        if receipt.status == .verifying || receipt.status == .humanRequired {
            // The durable pending record is gone; the outcome can no longer be reconciled here.
            blocker.retrySafety = blocker.externalEffectPossible ? .verifyBeforeNewCall : .newCallAllowed
            blocker.nextAction = blocker.externalEffectPossible ? .inspectThenDecide : .newAuthenticateCall
            blocker.detail = "The pending record for this call no longer exists, so Porter cannot continue it. " + blocker.detail
        }
        return ScopedAuthResult(
            sessionID: receipt.sessionID, status: receipt.status,
            challengeKind: receipt.challengesObserved.last ?? .none,
            grantClassification: receipt.grantClassification, appBundleID: receipt.appBundleID,
            destination: receipt.destination,
            accountMatch: receipt.status == .cancelled ? "cancelled"
                : (receipt.refusalReason == .accountMismatch ? "mismatch_refused" : "recorded"),
            preparedHumanStep: receipt.preparedHumanStep, readback: receipt.readback,
            receiptID: receipt.receiptID, refusalReason: receipt.refusalReason,
            blocker: blocker, callID: receipt.callID ?? b.callID, attempt: receipt.attempt ?? b.attempt
        )
    }

    private func inProgressBlocker(base: BlockerDisposition?, attempt: Int?) -> BlockerDisposition {
        BlockerDisposition(
            blockerClass: .inProgress,
            stage: base?.stage ?? .reserved,
            retrySafety: .observeOnly,
            nextAction: .porterStatus,
            externalEffectPossible: base?.externalEffectPossible ?? true,
            detail: "Another continuation of this exact call holds its single-flight lease; observe with porter_status and call porter_continue again after retry_after_seconds.",
            underlyingReason: base?.underlyingReason,
            retryAfterSeconds: 5,
            attempt: attempt,
            maxAttempts: Self.maxTransientAttempts
        )
    }

    private func inProgressObservation(_ b: CallBinding) async -> ScopedAuthResult {
        var observed = await status(sessionID: b.sessionID) ?? ScopedAuthResult(
            sessionID: b.sessionID, status: .verifying, challengeKind: .none, grantClassification: .routineVerification,
            appBundleID: b.appBundleID, destination: b.destination, accountMatch: "in_progress_or_uncertain",
            receiptID: b.receiptID, refusalReason: .competingRequest
        )
        observed.blocker = inProgressBlocker(base: observed.blocker, attempt: b.attempt)
        observed.callID = b.callID
        observed.attempt = observed.attempt ?? b.attempt
        return observed
    }

    /// Adds the authoritative blocker and (only for the bound caller) a live continuation token.
    private func decorate(_ result: ScopedAuthResult, callerAgent: String, binding b: CallBinding) async -> ScopedAuthResult {
        var r = result
        if r.callID == nil { r.callID = b.callID }
        if r.status != .authenticated, r.blocker == nil {
            if let state = loadPendingState(sessionID: r.sessionID) {
                r.blocker = state.blocker ?? pendingBlocker(state)
            } else if let receipt = await vault.loadReceipt(id: r.receiptID) {
                r.blocker = receipt.blocker
            }
        }
        let continuable = r.status == .humanRequired || r.status == .verifying
            || (r.status == .failed && r.blocker?.retrySafety == .safeToRetrySameCall)
        if continuable, r.continuationToken == nil,
           let c = await vault.recoverActiveContinuationToken(sessionID: r.sessionID, callerAgent: callerAgent) {
            r.continuationToken = c.token
            r.continuationExpiresAt = c.expiresAt
        }
        return r
    }

    private func refuseContinuation(
        reason: RefusalReason,
        payload: ContinuationTokenPayload?,
        callerAgent: String,
        destination: String?,
        token: String,
        started: Date
    ) async -> ScopedAuthResult {
        let receiptID = "prt_rcpt_\(PorterVault.randomHex(bytes: 8))"
        let disposition = Self.classifyFailure(
            reason: reason, effectPossible: false, stage: .preflight, transientHint: nil,
            attempt: payload?.attempt ?? 1, maxAttempts: Self.maxTransientAttempts
        )
        let sameCaller = payload?.callerAgent == callerAgent
        let receipt = PorterReceipt(
            receiptID: receiptID,
            sessionID: payload?.sessionID ?? "prt_ses_unverified",
            callerAgent: PorterRedactor.redact(callerAgent),
            appBundleID: payload?.appBundleID,
            destination: payload?.destination ?? PorterRedactor.redact(destination ?? "unspecified"),
            intent: payload?.intent ?? .authenticate,
            grantClassification: .routineVerification,
            challengesObserved: [],
            status: .failed,
            refusalReason: reason,
            startedAt: PorterDateFormat.iso8601(started),
            finishedAt: PorterDateFormat.iso8601(Date()),
            blocker: disposition,
            callID: payload?.callID,
            attempt: payload?.attempt
        )
        try? await vault.saveReceipt(receipt, knownSecrets: [token])
        // A different caller never learns whose session or origin the token belongs to.
        return ScopedAuthResult(
            sessionID: sameCaller ? (payload?.sessionID ?? "prt_ses_unverified") : "prt_ses_unverified",
            status: .failed,
            challengeKind: .none,
            grantClassification: .routineVerification,
            destination: sameCaller ? (payload?.destination ?? "unknown") : PorterRedactor.redact(destination ?? "unknown"),
            accountMatch: reason == .accountMismatch ? "mismatch_refused" : "refused",
            receiptID: receiptID,
            refusalReason: reason,
            blocker: disposition
        )
    }

    // MARK: - Readback-only reconciliation of ambiguous results

    private enum AmbiguousResolution { case accountMismatch, notAuthenticated }

    private static func isSignInChallenge(_ decision: ClassificationDecision) -> Bool {
        guard decision.authState == .challengeActive || decision.authState == .humanRequired else { return false }
        switch decision.challengeKind {
        case .passwordKeychain, .emailOTP, .smsIMessageOTP, .passkeyUserPresence, .mfaOwnerPresence, .otherInteractive:
            return true
        default:
            return false
        }
    }

    /// Re-reads authoritative state for a `verifying` session. It observes, never fills or clicks.
    func reconcileAmbiguous(_ state: PendingChallengeState, maxWaitSeconds: Int) async -> ScopedAuthResult {
        restoreContext(state)
        let capability = resolveCapability(destination: state.capabilityID, appBundleID: state.appBundleID)
        let req = AuthenticateRequest(
            callerAgent: state.callerAgent,
            destination: state.destination,
            appBundleID: state.appBundleID,
            accountAlias: state.accountAlias,
            intent: state.intent
        )
        let started = PorterDateFormat.parseISO8601(state.startedAt) ?? Date()
        let wait = TimeInterval(min(max(maxWaitSeconds, 1), 600))
        let deadline = Date().addingTimeInterval(wait)
        let expected = state.accountCommitment

        switch capability.preferredMechanism {
        case .roomiesReconnect(let vendor):
            guard let roomies = roomiesAdapter else {
                return stillAmbiguous(state, note: "Roomies adapter unavailable")
            }
            let proof = await roomies.waitForFreshReadback(
                vendor: vendor, previousMeasuredAt: state.readback?.previousMeasuredAt, timeout: wait
            )
            if isSessionCancelled(state.sessionID) { return await cancel(sessionID: state.sessionID) }
            if proof.verified {
                var reconciled = proof
                reconciled.metadata["reconciled_from"] = "ambiguous_result"
                return await resolveAuthenticated(
                    state, capability: capability, req: req, started: started, surfaces: [],
                    proof: reconciled, challengeKind: .existingSession,
                    extraCleaned: ["roomies_signin_window:\(vendor.rawValue)"]
                )
            }
            return stillAmbiguous(state, note: "Roomies \(vendor.rawValue) has not written a fresh ok readback")

        case .deviceAuthorization:
            if case .authenticatedHTTPJSON(let url, let service, let field) = capability.readbackSpec,
               let client = deviceClient,
               let secret = await vault.loadServiceCredential(service: service) {
                let proof = await client.verifyAuthenticatedReadback(url: url, bearerToken: secret, expectedField: field)
                if proof.verified {
                    var reconciled = proof
                    reconciled.metadata["reconciled_from"] = "ambiguous_result"
                    return await resolveAuthenticated(
                        state, capability: capability, req: req, started: started, surfaces: [],
                        proof: reconciled, challengeKind: .oauthDeviceAuthorization, knownSecrets: [secret]
                    )
                }
            }
            return stillAmbiguous(state, note: "device authorization readback has not proven a working credential")

        case .genericWeb(let contract):
            guard let adapter = resolveWebAdapter(for: capability), let driver = surfaceDriver else {
                return stillAmbiguous(state, note: "generic web adapter or surface driver unavailable")
            }
            var openedHere: TrackedSurface?
            let surface: TrackedSurface
            if let retained = state.trackedSurfaces.first {
                surface = retained
            } else if contract.isolationMode == .trackedBrowserTab,
                      let entry = adapter.resolveEntryURL(for: contract.canonicalOrigin),
                      let tab = try? await openTaskOwnedTab(driver, url: entry, incognito: false, sessionID: state.sessionID) {
                surface = tab
                openedHere = tab
                activeTrackedSurfaces[state.sessionID] = [tab]
            } else {
                return stillAmbiguous(state, note: "the isolated sign-in surface is closed and a new surface cannot observe that session")
            }
            let salt = await vault.salt
            let ledger = await vault.grantLedger()
            var signedOutEvidence = false
            var attempts = 0
            let maxAttempts = isLiveSurfaceDriver ? Int.max : 3
            while Date() < deadline && attempts < maxAttempts {
                attempts += 1
                if isSessionCancelled(state.sessionID) { return await cancel(sessionID: state.sessionID) }
                var obs = await enrichDetectedAccount(await driver.observeTrackedSurface(surface))
                guard let origin = obs.urlOrigin, !origin.isEmpty, contract.isOriginAllowed(origin) else {
                    signedOutEvidence = false
                    await sleepIfLive(nanoseconds: 1_500_000_000)
                    continue
                }
                let observed = adapter.extractNonInputAccountReadback(from: obs, salt: salt)
                obs.detectedAccountCommitment = observed.commitment
                obs.detectedAccountMask = observed.mask
                obs.detectedAccountRaw = nil
                let mismatch = expected.map { exp in
                    guard let detected = observed.commitment, !detected.isEmpty, !exp.isEmpty else { return false }
                    return detected != exp
                } ?? false
                if observed.ambiguous || mismatch {
                    return await resolveAmbiguous(state, capability: capability, req: req, started: started,
                                                  surfaces: [surface], outcome: .accountMismatch)
                }
                let authRB = adapter.verifyAuthenticatedReadback(observation: obs, expectedAccountCommitment: expected, salt: salt)
                if authRB.refusalReason == .accountMismatch {
                    return await resolveAmbiguous(state, capability: capability, req: req, started: started,
                                                  surfaces: [surface], outcome: .accountMismatch)
                }
                if authRB.verified, contract.isAuthenticatedOrigin(authRB.origin),
                   !contract.accountContract.requireAuthenticatedAccountReadback || authRB.accountVerified {
                    var meta = authRB.metadata
                    meta["adapter_id"] = adapter.adapterID
                    meta["reconciled_from"] = "ambiguous_result"
                    meta["reconciled_stage"] = (state.stage ?? .identifierSubmitted).rawValue
                    let proof = ReadbackProof(
                        verified: true,
                        surface: "web_adapter_readback",
                        statusSummary: PorterRedactor.redact(authRB.summary),
                        measuredAt: PorterDateFormat.iso8601(Date()),
                        metadata: meta
                    )
                    return await resolveAuthenticated(
                        state, capability: capability, req: req, started: started, surfaces: [surface],
                        proof: proof, challengeKind: state.challengeKind
                    )
                }
                let base = ChallengeClassifier.classify(
                    observation: obs, capability: capability, grantLedger: ledger,
                    expectedAccountCommitment: expected, intent: state.intent
                )
                let decision = adapter.refineChallengeDecision(observation: obs, baseDecision: base, intent: state.intent)
                signedOutEvidence = Self.isSignInChallenge(decision)
                await sleepIfLive(nanoseconds: 1_500_000_000)
            }
            if signedOutEvidence {
                return await resolveAmbiguous(state, capability: capability, req: req, started: started,
                                              surfaces: [surface], outcome: .notAuthenticated)
            }
            if let opened = openedHere {
                await cleanupSurfaces([opened])
                activeTrackedSurfaces.removeValue(forKey: state.sessionID)
            }
            return stillAmbiguous(state, note: "the canonical origin has not yet shown the bound account as signed in")

        case .webSurface:
            guard let driver = surfaceDriver else {
                return stillAmbiguous(state, note: "surface driver unavailable")
            }
            // A fresh tab is authoritative only when the original flow used the shared browser profile.
            let sharedProfile = !capability.preferCleanBrowserWindow
                && (capability.preferSystemBrowserAutofill || state.appBundleID == "com.google.Chrome")
            var openedHere: TrackedSurface?
            let surface: TrackedSurface
            if let retained = state.trackedSurfaces.first {
                surface = retained
            } else if sharedProfile, let canonical = capability.canonicalOrigin,
                      let tab = try? await openTaskOwnedTab(driver, url: canonical, incognito: false, sessionID: state.sessionID) {
                surface = tab
                openedHere = tab
                activeTrackedSurfaces[state.sessionID] = [tab]
            } else {
                return stillAmbiguous(state, note: "the isolated sign-in surface is closed and a new surface cannot observe that session")
            }
            let ledger = await vault.grantLedger()
            var signedOutEvidence = false
            var attempts = 0
            let maxAttempts = isLiveSurfaceDriver ? Int.max : 3
            while Date() < deadline && attempts < maxAttempts {
                attempts += 1
                if isSessionCancelled(state.sessionID) { return await cancel(sessionID: state.sessionID) }
                let obs = await enrichDetectedAccount(await driver.observeTrackedSurface(surface))
                guard let origin = obs.urlOrigin, !origin.isEmpty, capability.isOriginAllowed(origin) else {
                    signedOutEvidence = false
                    await sleepIfLive(nanoseconds: 1_500_000_000)
                    continue
                }
                let decision = ChallengeClassifier.classify(
                    observation: obs, capability: capability, grantLedger: ledger,
                    expectedAccountCommitment: expected, intent: state.intent
                )
                if decision.authState == .failed, decision.refusalReason == .accountMismatch {
                    return await resolveAmbiguous(state, capability: capability, req: req, started: started,
                                                  surfaces: [surface], outcome: .accountMismatch)
                }
                if decision.authState == .authenticated, capability.isAuthenticatedOrigin(origin) {
                    let accountProven = expected == nil || obs.detectedAccountCommitment == expected
                    if accountProven {
                        var meta: [String: String] = [
                            "authenticated_origin": ProviderCapability.normalizeOrigin(origin),
                            "account_verified": expected == nil ? "not_bound" : "true",
                            "reconciled_from": "ambiguous_result",
                            "reconciled_stage": (state.stage ?? .identifierSubmitted).rawValue,
                        ]
                        if let expected { meta["account_commitment"] = expected }
                        if let mask = obs.detectedAccountMask { meta["account_mask"] = mask }
                        let proof = ReadbackProof(
                            verified: true,
                            surface: "browser_native_readback",
                            statusSummary: "Authenticated \(capability.displayName) surface with bound account after reconciliation",
                            measuredAt: PorterDateFormat.iso8601(Date()),
                            metadata: meta
                        )
                        return await resolveAuthenticated(
                            state, capability: capability, req: req, started: started, surfaces: [surface],
                            proof: proof, challengeKind: state.challengeKind
                        )
                    }
                    // Authenticated origin without account proof: keep observing; never claim success.
                }
                signedOutEvidence = Self.isSignInChallenge(decision)
                await sleepIfLive(nanoseconds: 1_500_000_000)
            }
            if signedOutEvidence {
                return await resolveAmbiguous(state, capability: capability, req: req, started: started,
                                              surfaces: [surface], outcome: .notAuthenticated)
            }
            if let opened = openedHere {
                await cleanupSurfaces([opened])
                activeTrackedSurfaces.removeValue(forKey: state.sessionID)
            }
            return stillAmbiguous(state, note: "the authenticated origin has not shown the bound account")

        case .nativeAccessibility:
            return stillAmbiguous(state, note: "native accessibility surfaces have no authoritative readback after the original surface ended")
        }
    }

    private func resolveAuthenticated(
        _ state: PendingChallengeState,
        capability: ProviderCapability,
        req: AuthenticateRequest,
        started: Date,
        surfaces: [TrackedSurface],
        proof: ReadbackProof,
        challengeKind: ChallengeKind,
        extraCleaned: [String] = [],
        knownSecrets: [String] = []
    ) async -> ScopedAuthResult {
        var toClose = state.trackedSurfaces
        for s in surfaces where !toClose.contains(where: { $0.identifier == s.identifier }) { toClose.append(s) }
        activeTrackedSurfaces.removeValue(forKey: state.sessionID)
        await cleanupSurfaces(toClose)
        deletePendingState(sessionID: state.sessionID)
        noteStage(state.sessionID, .completed)
        return await finalizeAuthenticated(
            sessionID: state.sessionID,
            receiptID: state.receiptID,
            req: req,
            capability: capability,
            challengeKind: challengeKind == .none ? .existingSession : challengeKind,
            grantClassification: state.grantClassification,
            challenges: state.challengesObserved,
            singleSubmissionArmed: true,
            readback: proof,
            cleanedUp: toClose.map(\.identifier) + extraCleaned,
            startedAt: started,
            knownSecrets: knownSecrets
        )
    }

    private func resolveAmbiguous(
        _ state: PendingChallengeState,
        capability: ProviderCapability,
        req: AuthenticateRequest,
        started: Date,
        surfaces: [TrackedSurface],
        outcome: AmbiguousResolution
    ) async -> ScopedAuthResult {
        var toClose = state.trackedSurfaces
        for s in surfaces where !toClose.contains(where: { $0.identifier == s.identifier }) { toClose.append(s) }
        activeTrackedSurfaces.removeValue(forKey: state.sessionID)
        await cleanupSurfaces(toClose)
        deletePendingState(sessionID: state.sessionID)
        let stage = state.stage ?? .identifierSubmitted
        let disposition: BlockerDisposition
        let reason: RefusalReason
        switch outcome {
        case .accountMismatch:
            reason = .accountMismatch
            disposition = BlockerDisposition(
                blockerClass: .policyRefusal, stage: stage, retrySafety: .verifyBeforeNewCall,
                nextAction: .inspectThenDecide, externalEffectPossible: true,
                detail: "Readback found a different or ambiguous signed-in account at the canonical origin after a possible submission. Porter never switches accounts; the owner reviews the browser profile before any new call.",
                underlyingReason: .accountMismatch, attempt: state.attempt, maxAttempts: Self.maxTransientAttempts
            )
        case .notAuthenticated:
            reason = .readbackFailed
            disposition = BlockerDisposition(
                blockerClass: .resolvedNotAuthenticated, stage: stage, retrySafety: .newCallAllowed,
                nextAction: .newAuthenticateCall, externalEffectPossible: true,
                detail: "Authoritative readback shows the bound account is not signed in at the canonical origin, so the earlier step did not complete authentication. This call is closed; a new call performs a fresh, separately receipted attempt.",
                underlyingReason: .readbackFailed, attempt: state.attempt, maxAttempts: Self.maxTransientAttempts
            )
        }
        return await finalizeFailure(
            sessionID: state.sessionID,
            receiptID: state.receiptID,
            req: req,
            capability: capability,
            grantClassification: state.grantClassification,
            challenges: state.challengesObserved,
            reason: reason,
            singleSubmissionArmed: true,
            readback: state.readback,
            cleanedUp: toClose.map(\.identifier),
            startedAt: started,
            dispositionOverride: disposition
        )
    }

    private func stillAmbiguous(_ state: PendingChallengeState, note: String) -> ScopedAuthResult {
        var updated = state
        updated.updatedAt = PorterDateFormat.iso8601(Date())
        var blocker = pendingBlocker(state)
        blocker.detail += " Last readback: \(note)."
        blocker.retryAfterSeconds = 10
        updated.blocker = blocker
        savePendingState(updated)
        if !state.trackedSurfaces.isEmpty {
            activeTrackedSurfaces[state.sessionID] = state.trackedSurfaces
        }
        return ScopedAuthResult(
            sessionID: state.sessionID,
            status: .verifying,
            challengeKind: state.challengeKind,
            grantClassification: state.grantClassification,
            appBundleID: state.appBundleID,
            destination: state.destination,
            accountMatch: "unverified_pending_readback",
            readback: state.readback,
            receiptID: state.receiptID,
            refusalReason: .ambiguousResult,
            blocker: blocker,
            callID: state.callID ?? state.sessionID,
            attempt: state.attempt ?? 1
        )
    }

    // MARK: - Single-flight continuation lease (cross-process)

    private func leaseURL(sessionID: String) -> URL {
        vault.baseDirectory
            .appendingPathComponent("leases", isDirectory: true)
            .appendingPathComponent("\(sessionID).lease")
    }

    func acquireContinuationLease(sessionID: String, ttl: TimeInterval) -> String? {
        guard sessionID.range(of: Self.safeIDPattern, options: .regularExpression) != nil else { return nil }
        let url = leaseURL(sessionID: sessionID)
        try? FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]
        )
        let owner = "lease_\(PorterVault.randomHex(bytes: 8))"
        let expires = Date().addingTimeInterval(ttl).timeIntervalSince1970
        let acquired = withDestinationFileGuard(url) {
            if let existing = try? String(contentsOf: url, encoding: .utf8) {
                let parts = existing.split(separator: "|")
                if parts.count == 2, let exp = Double(parts[1]), exp > Date().timeIntervalSince1970 {
                    return false
                }
                // Expired or corrupt lease: its holder stopped. Effectful steps stay guarded by the
                // persisted stage, OTP single-claim/consumed-code ledger and identifier arming.
                try? FileManager.default.removeItem(at: url)
            }
            return FileManager.default.createFile(
                atPath: url.path, contents: Data("\(owner)|\(expires)".utf8), attributes: [.posixPermissions: 0o600]
            )
        }
        return acquired ? owner : nil
    }

    func releaseContinuationLease(sessionID: String, owner: String) {
        let url = leaseURL(sessionID: sessionID)
        _ = withDestinationFileGuard(url) {
            guard let existing = try? String(contentsOf: url, encoding: .utf8), existing.hasPrefix(owner + "|") else {
                return false
            }
            try? FileManager.default.removeItem(at: url)
            return true
        }
    }

    // MARK: - Exclusive attempt records

    private func attemptURL(callID: String, attempt: Int) -> URL {
        vault.baseDirectory
            .appendingPathComponent("calls", isDirectory: true)
            .appendingPathComponent(callID, isDirectory: true)
            .appendingPathComponent("attempt-\(attempt).json")
    }

    func loadAttempt(callID: String, attempt: Int) -> AttemptRecord? {
        guard callID.range(of: Self.safeIDPattern, options: .regularExpression) != nil,
              let data = try? Data(contentsOf: attemptURL(callID: callID, attempt: attempt)),
              let record = try? JSONDecoder().decode(AttemptRecord.self, from: data),
              record.callID == callID, record.attempt == attempt else { return nil }
        return record
    }

    func latestAttemptRecord(callID: String) -> AttemptRecord? {
        guard Self.maxTransientAttempts >= 2 else { return nil }
        for n in stride(from: Self.maxTransientAttempts, through: 2, by: -1) {
            if let record = loadAttempt(callID: callID, attempt: n) { return record }
        }
        return nil
    }

    /// Publishes attempt N with a same-directory hard link, which fails if N already exists.
    func reserveAttempt(_ record: AttemptRecord) -> Bool {
        guard record.callID.range(of: Self.safeIDPattern, options: .regularExpression) != nil else { return false }
        let url = attemptURL(callID: record.callID, attempt: record.attempt)
        let dir = url.deletingLastPathComponent()
        let stage = dir.appendingPathComponent(".reserve-\(UUID().uuidString)")
        let fm = FileManager.default
        defer { try? fm.removeItem(at: stage) }
        do {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            let data = try JSONEncoder().encode(record)
            try PorterRedactor.assertRedacted(data)
            guard fm.createFile(atPath: stage.path, contents: data, attributes: [.posixPermissions: 0o600]) else { return false }
            try fm.linkItem(at: stage, to: url)
            return true
        } catch {
            return false
        }
    }
}
