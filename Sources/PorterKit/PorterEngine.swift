import Foundation
import LimitBarKit
#if os(macOS)
import AppKit
import Darwin
#endif

public struct AuthenticateRequest: Codable, Sendable, Equatable {
    public var callerAgent: String
    public var destination: String
    public var appBundleID: String?
    public var accountAlias: String?
    public var intent: AuthIntent
    public var idempotencyKey: String?
    public var waitForHumanSeconds: Int
    public var otpTimeoutSeconds: Int

    public init(
        callerAgent: String = "agent",
        destination: String,
        appBundleID: String? = nil,
        accountAlias: String? = nil,
        intent: AuthIntent = .authenticate,
        idempotencyKey: String? = nil,
        waitForHumanSeconds: Int = 0,
        otpTimeoutSeconds: Int = 90
    ) {
        self.callerAgent = callerAgent
        self.destination = destination
        self.appBundleID = appBundleID
        self.accountAlias = accountAlias
        self.intent = intent
        self.idempotencyKey = idempotencyKey
        self.waitForHumanSeconds = waitForHumanSeconds
        self.otpTimeoutSeconds = otpTimeoutSeconds
    }
}

public struct PendingChallengeState: Codable, Sendable, Equatable {
    public var sessionID: String
    public var receiptID: String
    public var callerAgent: String
    public var capabilityID: String
    public var destination: String
    public var appBundleID: String?
    public var accountAlias: String?
    public var accountCommitment: String?
    public var preTriggerEmailMessageIDs: [String]
    public var preTriggerMessagesRowID: Int64?
    public var identifierSubmissionArmed: Bool
    public var identifierReadbackVerified: Bool
    public var intent: AuthIntent
    public var status: AuthSessionStatus
    public var challengeKind: ChallengeKind
    public var grantClassification: GrantClassification
    public var requestedScopes: [String]
    public var providerOrigin: String?
    public var preparedHumanStep: String?
    public var trackedSurfaces: [TrackedSurface]
    public var challengesObserved: [ChallengeKind]
    public var devicePollURL: String?
    public var deviceVerifyURL: String?
    public var deviceKeychainService: String?
    public var devicePollInterval: Int
    public var startedAt: String
    public var updatedAt: String
    public var expiresAt: String?
    public var resumeToken: String?
    public var resumeExpiresAt: String?
    public var readback: ReadbackProof?
    public var refusalReason: RefusalReason?
    /// Durable continuation context (all optional for legacy pending files).
    public var stage: AuthStage?
    public var externalEffectPossible: Bool
    public var callID: String?
    public var attempt: Int?
    public var blocker: BlockerDisposition?

    public init(
        sessionID: String,
        receiptID: String,
        callerAgent: String,
        capabilityID: String,
        destination: String,
        appBundleID: String? = nil,
        accountAlias: String? = nil,
        accountCommitment: String? = nil,
        preTriggerEmailMessageIDs: [String] = [],
        preTriggerMessagesRowID: Int64? = nil,
        identifierSubmissionArmed: Bool = false,
        identifierReadbackVerified: Bool = false,
        intent: AuthIntent,
        status: AuthSessionStatus,
        challengeKind: ChallengeKind,
        grantClassification: GrantClassification,
        requestedScopes: [String] = [],
        providerOrigin: String? = nil,
        preparedHumanStep: String? = nil,
        trackedSurfaces: [TrackedSurface] = [],
        challengesObserved: [ChallengeKind] = [],
        devicePollURL: String? = nil,
        deviceVerifyURL: String? = nil,
        deviceKeychainService: String? = nil,
        devicePollInterval: Int = 3,
        startedAt: String,
        updatedAt: String,
        expiresAt: String? = nil,
        resumeToken: String? = nil,
        resumeExpiresAt: String? = nil,
        readback: ReadbackProof? = nil,
        refusalReason: RefusalReason? = nil,
        stage: AuthStage? = nil,
        externalEffectPossible: Bool = false,
        callID: String? = nil,
        attempt: Int? = nil,
        blocker: BlockerDisposition? = nil
    ) {
        self.stage = stage
        self.externalEffectPossible = externalEffectPossible
        self.callID = callID
        self.attempt = attempt
        self.blocker = blocker
        self.sessionID = sessionID
        self.receiptID = receiptID
        self.callerAgent = callerAgent
        self.capabilityID = capabilityID
        self.destination = destination
        self.appBundleID = appBundleID
        self.accountAlias = accountAlias
        self.accountCommitment = accountCommitment
        self.preTriggerEmailMessageIDs = preTriggerEmailMessageIDs
        self.preTriggerMessagesRowID = preTriggerMessagesRowID
        self.identifierSubmissionArmed = identifierSubmissionArmed
        self.identifierReadbackVerified = identifierReadbackVerified
        self.intent = intent
        self.status = status
        self.challengeKind = challengeKind
        self.grantClassification = grantClassification
        self.requestedScopes = requestedScopes
        self.providerOrigin = providerOrigin
        self.preparedHumanStep = preparedHumanStep
        self.trackedSurfaces = trackedSurfaces
        self.challengesObserved = challengesObserved
        self.devicePollURL = devicePollURL
        self.deviceVerifyURL = deviceVerifyURL
        self.deviceKeychainService = deviceKeychainService
        self.devicePollInterval = devicePollInterval
        self.startedAt = startedAt
        self.updatedAt = updatedAt
        self.expiresAt = expiresAt
        self.resumeToken = resumeToken
        self.resumeExpiresAt = resumeExpiresAt
        self.readback = readback
        self.refusalReason = refusalReason
    }

    /// Backward-compatible decoding so legacy pending-session files missing newer optional fields
    /// (such as `preTriggerEmailMessageIDs`, `preTriggerMessagesRowID`, or `expiresAt`) still load cleanly.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        sessionID = try c.decode(String.self, forKey: .sessionID)
        receiptID = try c.decode(String.self, forKey: .receiptID)
        callerAgent = try c.decodeIfPresent(String.self, forKey: .callerAgent) ?? "agent"
        capabilityID = try c.decode(String.self, forKey: .capabilityID)
        destination = try c.decode(String.self, forKey: .destination)
        appBundleID = try c.decodeIfPresent(String.self, forKey: .appBundleID)
        accountAlias = try c.decodeIfPresent(String.self, forKey: .accountAlias)
        accountCommitment = try c.decodeIfPresent(String.self, forKey: .accountCommitment)
        preTriggerEmailMessageIDs = try c.decodeIfPresent([String].self, forKey: .preTriggerEmailMessageIDs) ?? []
        preTriggerMessagesRowID = try c.decodeIfPresent(Int64.self, forKey: .preTriggerMessagesRowID)
        identifierSubmissionArmed = try c.decodeIfPresent(Bool.self, forKey: .identifierSubmissionArmed) ?? false
        identifierReadbackVerified = try c.decodeIfPresent(Bool.self, forKey: .identifierReadbackVerified) ?? false
        intent = try c.decodeIfPresent(AuthIntent.self, forKey: .intent) ?? .authenticate
        status = try c.decode(AuthSessionStatus.self, forKey: .status)
        challengeKind = try c.decodeIfPresent(ChallengeKind.self, forKey: .challengeKind) ?? .none
        grantClassification = try c.decodeIfPresent(GrantClassification.self, forKey: .grantClassification) ?? .routineVerification
        requestedScopes = try c.decodeIfPresent([String].self, forKey: .requestedScopes) ?? []
        providerOrigin = try c.decodeIfPresent(String.self, forKey: .providerOrigin)
        preparedHumanStep = try c.decodeIfPresent(String.self, forKey: .preparedHumanStep)
        trackedSurfaces = try c.decodeIfPresent([TrackedSurface].self, forKey: .trackedSurfaces) ?? []
        challengesObserved = try c.decodeIfPresent([ChallengeKind].self, forKey: .challengesObserved) ?? []
        devicePollURL = try c.decodeIfPresent(String.self, forKey: .devicePollURL)
        deviceVerifyURL = try c.decodeIfPresent(String.self, forKey: .deviceVerifyURL)
        deviceKeychainService = try c.decodeIfPresent(String.self, forKey: .deviceKeychainService)
        devicePollInterval = try c.decodeIfPresent(Int.self, forKey: .devicePollInterval) ?? 3
        startedAt = try c.decode(String.self, forKey: .startedAt)
        updatedAt = try c.decode(String.self, forKey: .updatedAt)
        expiresAt = try c.decodeIfPresent(String.self, forKey: .expiresAt)
        resumeToken = try c.decodeIfPresent(String.self, forKey: .resumeToken)
        resumeExpiresAt = try c.decodeIfPresent(String.self, forKey: .resumeExpiresAt)
        readback = try c.decodeIfPresent(ReadbackProof.self, forKey: .readback)
        refusalReason = try c.decodeIfPresent(RefusalReason.self, forKey: .refusalReason)
        stage = try c.decodeIfPresent(AuthStage.self, forKey: .stage)
        externalEffectPossible = try c.decodeIfPresent(Bool.self, forKey: .externalEffectPossible)
            ?? identifierSubmissionArmed
        callID = try c.decodeIfPresent(String.self, forKey: .callID)
        attempt = try c.decodeIfPresent(Int.self, forKey: .attempt)
        blocker = try c.decodeIfPresent(BlockerDisposition.self, forKey: .blocker)
    }
}

public struct ResumeVerificationResult: Codable, Sendable, Equatable {
    public var valid: Bool
    public var sessionID: String?
    public var destination: String?
    public var callerAgent: String?
    public var readback: ReadbackProof?
    public var receiptID: String?
    public var reason: String?

    public init(
        valid: Bool,
        sessionID: String? = nil,
        destination: String? = nil,
        callerAgent: String? = nil,
        readback: ReadbackProof? = nil,
        receiptID: String? = nil,
        reason: String? = nil
    ) {
        self.valid = valid
        self.sessionID = sessionID
        self.destination = destination
        self.callerAgent = callerAgent
        self.readback = readback
        self.receiptID = receiptID
        self.reason = reason
    }
}

/// Unified challenge-driven authentication broker engine.
/// Coordinates surface observation, classification, OS-preferred sign-in, OTP binding,
/// device authorization, human-step preparation & automatic resume, Keychain storage, and readback.
public actor PorterEngine {
    public let vault: PorterVault
    public let otpBroker: OTPBroker
    let surfaceDriver: SurfaceDriverProtocol?
    let emailSource: OTPSourceProtocol?
    let messagesSource: OTPSourceProtocol?
    let deviceClient: DeviceAuthClientProtocol?
    let roomiesAdapter: RoomiesAdapterProtocol?
    let webAdapters: [any WebAuthAdapter]

    public static let defaultPendingTTL: TimeInterval = 900

    struct IdempotencyRecord: Codable, Sendable, Equatable {
        var scopeHash: String
        var sessionID: String
        var receiptID: String
        var callerAgent: String
        var capabilityID: String
        var destination: String
        var appBundleID: String?
        var accountAlias: String?
        var accountCommitment: String?
        var intent: AuthIntent
        var recordedAt: String
        var reservationVersion: Int? = nil
        /// Logical call identity for attempt chaining (defaults to `sessionID`).
        var callID: String? = nil
    }

    var activeDestinationLocks: [String: String] = [:] // dest|acct -> sessionID
    var activeTrackedSurfaces: [String: [TrackedSurface]] = [:]
    var cleanedSurfaceIDs: Set<String> = []
    var cancelledSessions: Set<String> = []
    var backgroundPollers: [String: Task<Void, Never>] = [:]
    /// Furthest stage / possible external effect per live session (see PorterContinuation.swift).
    var sessionTraces: [String: SessionTrace] = [:]
    /// Logical call identity (call ID, attempt, binding) per live session.
    var callContexts: [String: CallContext] = [:]

    public init(
        vault: PorterVault,
        otpBroker: OTPBroker,
        surfaceDriver: SurfaceDriverProtocol? = nil,
        emailSource: OTPSourceProtocol? = nil,
        messagesSource: OTPSourceProtocol? = nil,
        deviceClient: DeviceAuthClientProtocol? = nil,
        roomiesAdapter: RoomiesAdapterProtocol? = nil,
        webAdapters: [any WebAuthAdapter] = WebAuthAdapterRegistry.builtIn
    ) {
        self.vault = vault
        self.otpBroker = otpBroker
        self.surfaceDriver = surfaceDriver
        self.emailSource = emailSource
        self.messagesSource = messagesSource
        self.deviceClient = deviceClient
        self.roomiesAdapter = roomiesAdapter
        self.webAdapters = webAdapters
    }

    func resolveCapability(destination: String, appBundleID: String? = nil) -> ProviderCapability {
        ProviderCapabilityRegistry.resolve(
            destination: destination,
            appBundleID: appBundleID,
            customWebAdapters: webAdapters
        )
    }

    func resolveWebAdapter(for capability: ProviderCapability) -> (any WebAuthAdapter)? {
        WebAuthAdapterRegistry.adapter(for: capability, customAdapters: webAdapters)
    }

    var isLiveSurfaceDriver: Bool {
        #if os(macOS)
        return surfaceDriver is CuaAccessibilityAdapter
        #else
        return false
        #endif
    }

    func sleepIfLive(nanoseconds: UInt64) async {
        if isLiveSurfaceDriver {
            try? await Task.sleep(nanoseconds: nanoseconds)
        } else {
            await Task.yield()
        }
    }

    #if os(macOS)
    public static func makeLive(baseDirectory: URL = PorterVault.defaultBaseDirectory()) async -> PorterEngine {
        let keychain = MacOSKeychainStore()
        let vault = PorterVault(baseDirectory: baseDirectory, keychain: keychain)
        let salt = await vault.salt
        let ledger = FileConsumedCodeLedgerStore(fileURL: baseDirectory.appendingPathComponent("consumed-codes.json"))
        let broker = OTPBroker(salt: salt, ledgerStore: ledger)
        return PorterEngine(
            vault: vault,
            otpBroker: broker,
            surfaceDriver: CuaAccessibilityAdapter(),
            emailSource: EmailOTPLiveSource(),
            messagesSource: MessagesOTPLiveSource(),
            deviceClient: LiveDeviceAuthClient(),
            roomiesAdapter: RoomiesLiveAdapter()
        )
    }
    #endif

    // MARK: - 1. Inspect Active Surface & Classify State

    public func inspect(
        destination: String,
        appBundleID: String? = nil,
        accountAlias: String? = nil,
        explicitObservation: SurfaceObservation? = nil
    ) async -> ActiveSurfaceContext {
        let capability = resolveCapability(destination: destination, appBundleID: appBundleID)
        let expectedCommitment = accountAlias != nil ? await vault.resolveAccountCommitment(alias: accountAlias!) : nil

        // Native Roomies fast-path status readback
        if case .roomiesReconnect(let vendor) = capability.preferredMechanism,
           explicitObservation == nil,
           let roomies = roomiesAdapter {
            let reading = await roomies.readStatus(vendor: vendor)
            let status: AuthSessionStatus = reading.state == "ok" ? .authenticated : .challengeActive
            let kind: ChallengeKind = reading.state == "ok" ? .existingSession : .existingSession
            return ActiveSurfaceContext(
                appBundleID: "io.github.dancik.limitbar",
                appName: "Roomies",
                windowTitle: "Roomies (\(vendor.rawValue))",
                destinationOrigin: capability.allowedOrigins.first ?? destination,
                detectedAccountCommitment: expectedCommitment,
                authState: status,
                challengeKind: kind,
                grantClassification: .existingSessionRecovery
            )
        }

        let obs: SurfaceObservation
        if let explicit = explicitObservation {
            obs = await enrichDetectedAccount(explicit)
        } else if let driver = surfaceDriver {
            obs = await enrichDetectedAccount(await driver.inspectActiveSurface(appBundleID: appBundleID, destination: destination))
        } else {
            obs = SurfaceObservation(
                appBundleID: appBundleID ?? "unknown",
                appName: capability.displayName,
                urlOrigin: capability.allowedOrigins.first
            )
        }

        let ledger = await vault.grantLedger()
        var decision = ChallengeClassifier.classify(
            observation: obs,
            capability: capability,
            grantLedger: ledger,
            expectedAccountCommitment: expectedCommitment
        )
        if let adapter = resolveWebAdapter(for: capability) {
            decision = adapter.refineChallengeDecision(observation: obs, baseDecision: decision, intent: .authenticate)
            if decision.authState == .authenticated {
                let salt = await vault.salt
                let authRB = adapter.verifyAuthenticatedReadback(
                    observation: obs,
                    expectedAccountCommitment: expectedCommitment,
                    salt: salt
                )
                if let refusal = authRB.refusalReason {
                    decision = ClassificationDecision(
                        authState: .failed,
                        challengeKind: decision.challengeKind,
                        grantClassification: decision.grantClassification,
                        refusalReason: refusal
                    )
                } else if !authRB.verified {
                    decision = ClassificationDecision(
                        authState: .verifying,
                        challengeKind: .existingSession,
                        grantClassification: .existingSessionRecovery
                    )
                }
            }
        }
        return ActiveSurfaceContext(
            appBundleID: obs.appBundleID,
            appName: obs.appName,
            pid: obs.pid,
            windowID: obs.windowID,
            windowTitle: PorterRedactor.redact(obs.windowTitle),
            destinationOrigin: obs.urlOrigin ?? capability.allowedOrigins.first ?? destination,
            detectedAccountCommitment: obs.detectedAccountCommitment,
            detectedAccountMask: obs.detectedAccountMask,
            authState: decision.authState,
            challengeKind: decision.challengeKind,
            grantClassification: decision.grantClassification,
            refusalReason: decision.refusalReason,
            requestedScopes: obs.requestedScopes
        )
    }

    // MARK: - 2. Challenge-Driven Authenticate

    public func authenticate(_ req: AuthenticateRequest) async -> ScopedAuthResult {
        let now = Date()
        let capability = resolveCapability(destination: req.destination, appBundleID: req.appBundleID)
        let sessionID = "prt_ses_\(PorterVault.randomHex(bytes: 8))"
        let receiptID = "prt_rcpt_\(PorterVault.randomHex(bytes: 8))"
        if capability.allowedOrigins.isEmpty {
            return await finalizeFailure(
                sessionID: sessionID,
                receiptID: receiptID,
                req: req,
                capability: capability,
                grantClassification: .routineVerification,
                challenges: [],
                reason: .untrustedOrigin,
                startedAt: now
            )
        }
        let alias = req.accountAlias?.trimmingCharacters(in: .whitespacesAndNewlines)
        let expectedCommitment = alias != nil ? await vault.resolveAccountCommitment(alias: alias!) : nil
        let idemScopeHash: String?
        if let idem = req.idempotencyKey?.trimmingCharacters(in: .whitespacesAndNewlines), !idem.isEmpty {
            let scopeHash = await idempotencyScopeHash(req: req, capability: capability, key: idem)
            idemScopeHash = scopeHash
            if let recovered = await recoverIdempotentRequest(
                req: req,
                capability: capability,
                scopeHash: scopeHash,
                expectedCommitment: expectedCommitment
            ) {
                return recovered
            }
        } else {
            idemScopeHash = nil
        }

        let lockKey = "\(capability.id)|\(expectedCommitment ?? "default")"

        // Reclaim in-process lock if its owner was cancelled or expired.
        if let existingOwner = activeDestinationLocks[lockKey] {
            if isSessionCancelled(existingOwner) {
                activeDestinationLocks.removeValue(forKey: lockKey)
            } else if let pending = loadPendingState(sessionID: existingOwner), isPendingStateExpired(pending) {
                _ = await expirePendingState(pending)
            }
        }

        // Refuse competing concurrent authentication on the same (destination, account) across tasks & processes.
        let acquiredDestinationLock: Bool
        if activeDestinationLocks[lockKey] != nil {
            acquiredDestinationLock = false
        } else {
            acquiredDestinationLock = await acquireCrossProcessLock(lockKey: lockKey, sessionID: sessionID)
        }
        if !acquiredDestinationLock {
            if let scopeHash = idemScopeHash,
               let recovered = await recoverIdempotentRequest(
                   req: req, capability: capability, scopeHash: scopeHash,
                   expectedCommitment: expectedCommitment
               ) {
                return recovered
            }
            return await finalizeFailure(
                sessionID: sessionID,
                receiptID: receiptID,
                req: req,
                capability: capability,
                grantClassification: .routineVerification,
                challenges: [],
                reason: .competingRequest,
                startedAt: now
            )
        }
        activeDestinationLocks[lockKey] = sessionID
        if let scopeHash = idemScopeHash {
            let canonicalDest = capability.canonicalOrigin ?? capability.allowedOrigins.first ?? req.destination
            let reservation = IdempotencyRecord(
                scopeHash: scopeHash,
                sessionID: sessionID,
                receiptID: receiptID,
                callerAgent: req.callerAgent,
                capabilityID: capability.id,
                destination: canonicalDest,
                appBundleID: req.appBundleID,
                accountAlias: req.accountAlias,
                accountCommitment: expectedCommitment,
                intent: req.intent,
                recordedAt: PorterDateFormat.iso8601(now),
                reservationVersion: 1
            )
            // Publish before ANY provider or driver call. Another process may have reserved
            // this scope after our first lookup; exclusive publication never overwrites it.
            guard reserveIdempotencyRecord(reservation) else {
                releaseLocks(forSession: sessionID)
                if let recovered = await recoverIdempotentRequest(
                    req: req, capability: capability, scopeHash: scopeHash,
                    expectedCommitment: expectedCommitment
                ) {
                    return recovered
                }
                // An unreadable/corrupt record, or a failed disk write, is not permission
                // to perform an untracked external authentication.
                return await finalizeFailure(
                    sessionID: sessionID,
                    receiptID: receiptID,
                    req: req,
                    capability: capability,
                    grantClassification: .routineVerification,
                    challenges: [],
                    reason: .missingCapabilityOrSource,
                    startedAt: now
                )
            }
        }

        callContexts[sessionID] = CallContext(
            callID: sessionID,
            attempt: 1,
            idempotencyScopeHash: idemScopeHash,
            accountCommitment: expectedCommitment,
            requestDestination: Self.sanitizedRequestDestination(
                req.destination,
                canonical: capability.canonicalOrigin ?? capability.allowedOrigins.first ?? req.destination
            )
        )
        sessionTraces[sessionID] = SessionTrace(stage: .reserved)
        let result = await executeMechanism(
            sessionID: sessionID,
            receiptID: receiptID,
            req: req,
            capability: capability,
            expectedCommitment: expectedCommitment,
            startedAt: now
        )
        // Paused (human) and ambiguous (verifying) calls keep the destination/account reserved
        // so no competing sign-in can duplicate an external effect while the outcome is open.
        if result.status != .humanRequired, result.status != .verifying,
           activeDestinationLocks[lockKey] == sessionID {
            activeDestinationLocks.removeValue(forKey: lockKey)
        }
        // Keep the original reservation immutable. The bound pending state or original
        // receipt, not a replacement reservation or transient cache, records the outcome.
        return result
    }

    /// Runs exactly one attempt of the capability's existing native mechanism (Roomies route,
    /// device authorization, tracked browser, isolated WebKit, generic web adapter or native AX).
    func executeMechanism(
        sessionID: String,
        receiptID: String,
        req: AuthenticateRequest,
        capability: ProviderCapability,
        expectedCommitment: String?,
        startedAt now: Date
    ) async -> ScopedAuthResult {
        let result: ScopedAuthResult
        switch capability.preferredMechanism {
        case .roomiesReconnect(let vendor):
            result = await runRoomiesRecovery(
                sessionID: sessionID,
                receiptID: receiptID,
                req: req,
                capability: capability,
                vendor: vendor,
                startedAt: now
            )

        case .deviceAuthorization(let spec):
            result = await runDeviceAuthorization(
                sessionID: sessionID,
                receiptID: receiptID,
                req: req,
                capability: capability,
                spec: spec,
                expectedCommitment: expectedCommitment,
                startedAt: now
            )

        case .webSurface(let loginURL):
            let effectiveURL: String = {
                let normReq = ProviderCapability.normalizeOrigin(req.destination)
                let normPrimary = capability.allowedOrigins.first.map(ProviderCapability.normalizeOrigin) ?? ""
                if !normReq.isEmpty, normReq == normPrimary,
                   var comp = URLComponents(string: req.destination.trimmingCharacters(in: .whitespacesAndNewlines)),
                   !comp.path.isEmpty, comp.path != "/" {
                    comp.query = nil
                    comp.fragment = nil
                    if let clean = comp.url?.absoluteString {
                        return clean
                    }
                }
                return loginURL
            }()
            #if os(macOS)
            if (capability.preferSystemBrowserAutofill || capability.preferCleanBrowserWindow || req.appBundleID == "com.google.Chrome") && surfaceDriver is CuaAccessibilityAdapter {
                result = await runTrackedBrowserChallengeLoop(
                    sessionID: sessionID,
                    receiptID: receiptID,
                    req: req,
                    capability: capability,
                    loginURL: effectiveURL,
                    incognito: capability.preferCleanBrowserWindow,
                    expectedCommitment: expectedCommitment,
                    startedAt: now
                )
            } else if (req.appBundleID == nil || req.appBundleID == "local.porter.webkit") && surfaceDriver is CuaAccessibilityAdapter {
                result = await runIsolatedWebSurfaceFlow(
                    sessionID: sessionID,
                    receiptID: receiptID,
                    req: req,
                    capability: capability,
                    loginURL: effectiveURL,
                    expectedCommitment: expectedCommitment,
                    startedAt: now
                )
            } else {
                result = await runGenericChallengeLoop(
                    sessionID: sessionID,
                    receiptID: receiptID,
                    req: req,
                    capability: capability,
                    expectedCommitment: expectedCommitment,
                    startedAt: now
                )
            }
            #else
            result = await runGenericChallengeLoop(
                sessionID: sessionID,
                receiptID: receiptID,
                req: req,
                capability: capability,
                expectedCommitment: expectedCommitment,
                startedAt: now
            )
            #endif

        case .genericWeb(let contract):
            result = await runGenericWebCapabilityFlow(
                sessionID: sessionID,
                receiptID: receiptID,
                req: req,
                capability: capability,
                contract: contract,
                expectedCommitment: expectedCommitment,
                startedAt: now
            )

        case .nativeAccessibility:
            result = await runGenericChallengeLoop(
                sessionID: sessionID,
                receiptID: receiptID,
                req: req,
                capability: capability,
                expectedCommitment: expectedCommitment,
                startedAt: now
            )
        }
        return result
    }

    // MARK: - 2A. Roomies Session Recovery

    func runRoomiesRecovery(
        sessionID: String,
        receiptID: String,
        req: AuthenticateRequest,
        capability: ProviderCapability,
        vendor: PorterWebVendor,
        startedAt: Date
    ) async -> ScopedAuthResult {
        guard let roomies = roomiesAdapter else {
            return await finalizeFailure(
                sessionID: sessionID,
                receiptID: receiptID,
                req: req,
                capability: capability,
                grantClassification: .existingSessionRecovery,
                challenges: [.existingSession],
                reason: .missingCapabilityOrSource,
                startedAt: startedAt
            )
        }

        let before = await roomies.readStatus(vendor: vendor)
        if before.state == "ok", req.intent == .recoverSession {
            let readback = ReadbackProof(
                verified: true,
                surface: "roomies_state_web",
                statusSummary: "Existing Roomies \(vendor.rawValue) session already healthy",
                measuredAt: before.measuredAt,
                previousMeasuredAt: before.measuredAt,
                metadata: ["vendor": vendor.rawValue, "state": "ok", "reused_existing": "true"]
            )
            return await finalizeAuthenticated(
                sessionID: sessionID,
                receiptID: receiptID,
                req: req,
                capability: capability,
                challengeKind: .existingSession,
                grantClassification: .existingSessionRecovery,
                challenges: [.existingSession],
                readback: readback,
                cleanedUp: [],
                startedAt: startedAt
            )
        }

        do {
            noteTransient(sessionID, "roomies_route_unavailable")
            try await roomies.triggerReconnect(vendor: vendor)
            // The route was delivered: Roomies may now show its own sign-in window.
            noteStage(sessionID, .reconnectTriggered)
        } catch let reason as RefusalReason {
            return await finalizeFailure(
                sessionID: sessionID,
                receiptID: receiptID,
                req: req,
                capability: capability,
                grantClassification: .existingSessionRecovery,
                challenges: [.existingSession],
                reason: reason,
                startedAt: startedAt
            )
        } catch {
            return await finalizeFailure(
                sessionID: sessionID,
                receiptID: receiptID,
                req: req,
                capability: capability,
                grantClassification: .existingSessionRecovery,
                challenges: [.existingSession],
                reason: .missingCapabilityOrSource,
                startedAt: startedAt
            )
        }

        let readback = await roomies.waitForFreshReadback(
            vendor: vendor,
            previousMeasuredAt: before.measuredAt,
            timeout: TimeInterval(max(req.otpTimeoutSeconds, 45))
        )
        if readback.verified {
            return await finalizeAuthenticated(
                sessionID: sessionID,
                receiptID: receiptID,
                req: req,
                capability: capability,
                challengeKind: .existingSession,
                grantClassification: .existingSessionRecovery,
                challenges: [.existingSession],
                readback: readback,
                cleanedUp: ["roomies_signin_window:\(vendor.rawValue)"],
                startedAt: startedAt
            )
        }
        return await finalizeFailure(
            sessionID: sessionID,
            receiptID: receiptID,
            req: req,
            capability: capability,
            grantClassification: .existingSessionRecovery,
            challenges: [.existingSession],
            reason: .readbackFailed,
            readback: readback,
            startedAt: startedAt
        )
    }

    // MARK: - 2B. Generic RFC 8628 / Device Authorization Flow (e.g. Public Paper + GitHub)

    func runDeviceAuthorization(
        sessionID: String,
        receiptID: String,
        req: AuthenticateRequest,
        capability: ProviderCapability,
        spec: DeviceAuthSpec,
        expectedCommitment: String?,
        startedAt: Date
    ) async -> ScopedAuthResult {
        guard let client = deviceClient, let driver = surfaceDriver else {
            return await finalizeFailure(
                sessionID: sessionID,
                receiptID: receiptID,
                req: req,
                capability: capability,
                grantClassification: .newAccessGrant,
                challenges: [.oauthDeviceAuthorization],
                reason: .missingCapabilityOrSource,
                startedAt: startedAt
            )
        }

        // Fast-path: check if an existing Keychain credential already passes live readback!
        if req.intent == .recoverSession,
           let existingToken = await vault.loadServiceCredential(service: spec.keychainService) {
            let probe = await client.verifyAuthenticatedReadback(
                url: spec.verifyURL,
                bearerToken: existingToken,
                expectedField: "tokens"
            )
            if probe.verified {
                return await finalizeAuthenticated(
                    sessionID: sessionID,
                    receiptID: receiptID,
                    req: req,
                    capability: capability,
                    challengeKind: .existingSession,
                    grantClassification: .existingSessionRecovery,
                    challenges: [.existingSession],
                    readback: probe,
                    cleanedUp: [],
                    startedAt: startedAt
                )
            }
        }

        var tracked: [TrackedSurface] = []
        var challengesObserved: [ChallengeKind] = [.oauthDeviceAuthorization]
        var knownSecrets: [String] = []

        do {
            noteTransient(sessionID, "device_authorization_provider_unavailable")
            let initResp = try await client.initiate(url: spec.initiateURL)
            noteStage(sessionID, .deviceCodeIssued)
            knownSecrets.append(initResp.deviceCode)
            knownSecrets.append(initResp.userCode)

            let verifyOrigin = ProviderCapability.normalizeOrigin(initResp.verificationURI)
            guard spec.allowedVerificationOrigins.map({ ProviderCapability.normalizeOrigin($0) }).contains(verifyOrigin) else {
                throw RefusalReason.untrustedOrigin
            }

            // Store ephemeral device_code ONLY in Keychain so cross-process owner-approve/resume works with zero plaintext on disk.
            try await vault.storeServiceCredential(
                initResp.deviceCode,
                service: "local.porter.ephemeral.device",
                account: sessionID
            )

            let tab = try await openTaskOwnedTab(driver, url: initResp.verificationURI, incognito: false, sessionID: sessionID)
            tracked.append(tab)
            activeTrackedSurfaces[sessionID] = tracked

            // Wait briefly for verification page to settle, then observe & classify.
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            if isSessionCancelled(sessionID) { throw RefusalReason.cancelled }

            var obs = await enrichDetectedAccount(await driver.observeTrackedSurface(tab))
            let ledger = await vault.grantLedger()
            var decision = ChallengeClassifier.classify(
                observation: obs,
                capability: capability,
                grantLedger: ledger,
                expectedAccountCommitment: expectedCommitment,
                intent: req.intent
            )

            // Bounded multi-step device activation loop (handles pre-confirmation "Continue as <user>" and user_code entry).
            var userCodeEntered = false
            for _ in 0..<4 {
                if isSessionCancelled(sessionID) { throw RefusalReason.cancelled }
                if decision.authState == .failed, let reason = decision.refusalReason {
                    throw reason
                }
                if decision.authState == .humanRequired {
                    return await pauseForHumanApproval(
                        sessionID: sessionID,
                        receiptID: receiptID,
                        req: req,
                        capability: capability,
                        spec: spec,
                        obs: obs,
                        decision: decision,
                        tracked: tracked,
                        challenges: challengesObserved,
                        accountCommitment: expectedCommitment,
                        interval: initResp.interval,
                        startedAt: startedAt,
                        knownSecrets: knownSecrets
                    )
                }
                guard decision.challengeKind == .oauthDeviceAuthorization else { break }
                let hasWebFlag = obs.elements.contains(where: \.inWebContent)
                let pageFields = obs.elements.filter { el in
                    let isInput = el.role == "AXTextField" || el.role == "AXSecureTextField" || el.role == "AXTextArea"
                    let l = el.label.lowercased()
                    return isInput && el.enabled
                        && (!hasWebFlag || el.inWebContent)
                        && !l.contains("address and search") && !l.contains("search or type")
                }
                if pageFields.isEmpty {
                    // Account confirmation step (e.g. GitHub "Continue as <account>") before showing code inputs.
                    try await driver.clickButton(observation: obs, labelKeywords: ["continue", "next", "confirm"])
                    try? await Task.sleep(nanoseconds: 2_500_000_000)
                } else if !userCodeEntered {
                    _ = try await driver.fillField(observation: obs, roleHint: "code", value: initResp.userCode)
                    userCodeEntered = true
                    try? await Task.sleep(nanoseconds: 500_000_000)
                    obs = await enrichDetectedAccount(await driver.observeTrackedSurface(tab))
                    noteStage(sessionID, .codeSubmitted); try await driver.clickButton(observation: obs, labelKeywords: ["continue", "submit", "next"])
                    try? await Task.sleep(nanoseconds: 3_000_000_000)
                } else {
                    try? await Task.sleep(nanoseconds: 1_500_000_000)
                }
                if isSessionCancelled(sessionID) { throw RefusalReason.cancelled }
                obs = await enrichDetectedAccount(await driver.observeTrackedSurface(tab))
                decision = ChallengeClassifier.classify(
                    observation: obs,
                    capability: capability,
                    grantLedger: ledger,
                    expectedAccountCommitment: expectedCommitment,
                    intent: req.intent
                )
                if !challengesObserved.contains(decision.challengeKind) {
                    challengesObserved.append(decision.challengeKind)
                }
            }

            // Check whether consent screen is a new_access_grant / scope_enlargement vs existing approved grant.
            if decision.authState == .humanRequired || decision.grantClassification == .newAccessGrant || decision.grantClassification == .scopeEnlargement {
                return await pauseForHumanApproval(
                    sessionID: sessionID,
                    receiptID: receiptID,
                    req: req,
                    capability: capability,
                    spec: spec,
                    obs: obs,
                    decision: decision,
                    tracked: tracked,
                    challenges: challengesObserved,
                    accountCommitment: expectedCommitment,
                    interval: initResp.interval,
                    startedAt: startedAt,
                    knownSecrets: knownSecrets
                )
            }

            // Existing approved grant: click Authorize and poll device token endpoint.
            if decision.challengeKind == .oauthConsentGrant && decision.grantClassification == .existingSessionRecovery {
                noteStage(sessionID, .grantAuthorized); try await driver.clickButton(observation: obs, labelKeywords: ["authorize", "allow", "approve"])
            }

            return await pollDeviceTokenAndFinalize(
                sessionID: sessionID,
                receiptID: receiptID,
                req: req,
                capability: capability,
                spec: spec,
                deviceCode: initResp.deviceCode,
                interval: initResp.interval,
                grantClassification: decision.grantClassification,
                challenges: challengesObserved,
                tracked: tracked,
                startedAt: startedAt,
                maxWaitSeconds: max(req.waitForHumanSeconds, 60),
                knownSecrets: knownSecrets
            )
        } catch let reason as RefusalReason {
            activeTrackedSurfaces.removeValue(forKey: sessionID)
            await cleanupSurfaces(tracked)
            vault.keychain.deleteSecret(service: "local.porter.ephemeral.device", account: sessionID)
            return await finalizeFailure(
                sessionID: sessionID,
                receiptID: receiptID,
                req: req,
                capability: capability,
                grantClassification: .newAccessGrant,
                challenges: challengesObserved,
                reason: reason,
                cleanedUp: tracked.map(\.identifier),
                startedAt: startedAt,
                knownSecrets: knownSecrets
            )
        } catch {
            activeTrackedSurfaces.removeValue(forKey: sessionID)
            await cleanupSurfaces(tracked)
            vault.keychain.deleteSecret(service: "local.porter.ephemeral.device", account: sessionID)
            return await finalizeFailure(
                sessionID: sessionID,
                receiptID: receiptID,
                req: req,
                capability: capability,
                grantClassification: .newAccessGrant,
                challenges: challengesObserved,
                reason: .readbackFailed,
                cleanedUp: tracked.map(\.identifier),
                startedAt: startedAt,
                knownSecrets: knownSecrets
            )
        }
    }

    func pauseForHumanApproval(
        sessionID: String,
        receiptID: String,
        req: AuthenticateRequest,
        capability: ProviderCapability,
        spec: DeviceAuthSpec?,
        obs: SurfaceObservation,
        decision: ClassificationDecision,
        tracked: [TrackedSurface],
        challenges: [ChallengeKind],
        accountCommitment: String?,
        interval: Int,
        startedAt: Date,
        knownSecrets: [String],
        preTriggerEmailMessageIDs: [String] = [],
        preTriggerMessagesRowID: Int64? = nil,
        identifierSubmissionArmed: Bool = false,
        identifierReadbackVerified: Bool = false
    ) async -> ScopedAuthResult {
        if isSessionCancelled(sessionID) {
            activeTrackedSurfaces.removeValue(forKey: sessionID)
            await cleanupSurfaces(tracked)
            vault.keychain.deleteSecret(service: "local.porter.ephemeral.device", account: sessionID)
            deletePendingState(sessionID: sessionID)
            return await finalizeFailure(
                sessionID: sessionID,
                receiptID: receiptID,
                req: req,
                capability: capability,
                grantClassification: decision.grantClassification,
                challenges: challenges,
                reason: .cancelled,
                singleSubmissionArmed: identifierSubmissionArmed,
                cleanedUp: tracked.map(\.identifier),
                startedAt: startedAt,
                knownSecrets: knownSecrets
            )
        }
        let now = Date()
        let pendingTTL = max(Self.defaultPendingTTL, TimeInterval(req.waitForHumanSeconds + 300))
        let step = PorterRedactor.redact(
            decision.preparedHumanStep
                ?? "Approve the prepared authorization step for \(capability.displayName) in \(obs.appName); Porter will resume automatically."
        )
        let trace = currentTrace(sessionID, singleSubmissionArmed: identifierSubmissionArmed)
        let ctx = callContext(for: sessionID)
        let blocker = Self.classifyHumanPause(
            challengeKind: decision.challengeKind,
            refusal: decision.refusalReason,
            stage: trace.stage,
            effectPossible: trace.effect
        )
        let state = PendingChallengeState(
            sessionID: sessionID,
            receiptID: receiptID,
            callerAgent: req.callerAgent,
            capabilityID: capability.id,
            destination: capability.canonicalOrigin ?? capability.allowedOrigins.first ?? req.destination,
            appBundleID: req.appBundleID ?? obs.appBundleID,
            accountAlias: req.accountAlias,
            accountCommitment: accountCommitment ?? obs.detectedAccountCommitment,
            preTriggerEmailMessageIDs: preTriggerEmailMessageIDs,
            preTriggerMessagesRowID: preTriggerMessagesRowID,
            identifierSubmissionArmed: identifierSubmissionArmed,
            identifierReadbackVerified: identifierReadbackVerified,
            intent: req.intent,
            status: .humanRequired,
            challengeKind: decision.challengeKind,
            grantClassification: decision.grantClassification,
            requestedScopes: obs.requestedScopes,
            providerOrigin: obs.urlOrigin,
            preparedHumanStep: step,
            trackedSurfaces: tracked,
            challengesObserved: challenges,
            devicePollURL: spec?.tokenPollURL,
            deviceVerifyURL: spec?.verifyURL,
            deviceKeychainService: spec?.keychainService,
            devicePollInterval: max(interval, 2),
            startedAt: PorterDateFormat.iso8601(startedAt),
            updatedAt: PorterDateFormat.iso8601(now),
            expiresAt: PorterDateFormat.iso8601(now.addingTimeInterval(pendingTTL)),
            refusalReason: decision.refusalReason,
            stage: trace.stage,
            externalEffectPossible: trace.effect,
            callID: ctx.callID,
            attempt: ctx.attempt,
            blocker: blocker
        )
        savePendingState(state)

        let receipt = PorterReceipt(
            receiptID: receiptID,
            sessionID: sessionID,
            callerAgent: req.callerAgent,
            appBundleID: state.appBundleID,
            destination: state.destination,
            intent: req.intent,
            grantClassification: decision.grantClassification,
            challengesObserved: challenges,
            status: .humanRequired,
            refusalReason: decision.refusalReason,
            preparedHumanStep: step,
            cleanedUpSurfaces: [],
            startedAt: PorterDateFormat.iso8601(startedAt),
            finishedAt: PorterDateFormat.iso8601(now),
            blocker: blocker,
            callID: ctx.callID,
            attempt: ctx.attempt
        )
        try? await vault.saveReceipt(receipt, knownSecrets: knownSecrets)
        let continuation = await mintContinuation(
            sessionID: sessionID,
            receiptID: receiptID,
            req: req,
            capability: capability,
            expiresAt: now.addingTimeInterval(pendingTTL)
        )

        // Start automatic background resume watcher for device auth if waitForHumanSeconds > 0.
        if let spec, req.waitForHumanSeconds > 0 {
            startBackgroundDeviceWatcher(sessionID: sessionID, spec: spec, capability: capability, maxWait: req.waitForHumanSeconds)
        }

        return ScopedAuthResult(
            sessionID: sessionID,
            status: .humanRequired,
            challengeKind: decision.challengeKind,
            grantClassification: decision.grantClassification,
            appBundleID: state.appBundleID,
            destination: state.destination,
            accountMatch: expectedAccountMatchLabel(expected: accountCommitment, detected: obs.detectedAccountCommitment),
            preparedHumanStep: step,
            receiptID: receiptID,
            refusalReason: decision.refusalReason,
            blocker: blocker,
            continuationToken: continuation?.token,
            continuationExpiresAt: continuation?.expiresAt,
            callID: ctx.callID,
            attempt: ctx.attempt
        )
    }

    func startBackgroundDeviceWatcher(
        sessionID: String,
        spec: DeviceAuthSpec,
        capability: ProviderCapability,
        maxWait: Int
    ) {
        backgroundPollers[sessionID]?.cancel()
        backgroundPollers[sessionID] = Task { [weak self] in
            guard let self else { return }
            _ = await self.resumePendingDeviceAuth(sessionID: sessionID, maxWaitSeconds: maxWait)
        }
    }

    /// Resumes polling a prepared human-approval device flow and finalizes automatically once approved.
    public func resumePendingDeviceAuth(sessionID: String, maxWaitSeconds: Int = 60) async -> ScopedAuthResult? {
        if isSessionCancelled(sessionID) {
            return await cancel(sessionID: sessionID)
        }
        guard let state = loadPendingState(sessionID: sessionID) else {
            return nil
        }
        if isPendingStateExpired(state) {
            return await expirePendingState(state)
        }
        guard let pollURL = state.devicePollURL,
              let verifyURL = state.deviceVerifyURL,
              let keychainService = state.deviceKeychainService,
              let deviceCode = await vault.loadServiceCredential(service: "local.porter.ephemeral.device", account: sessionID) else {
            return nil
        }
        let capability = resolveCapability(destination: state.capabilityID, appBundleID: state.appBundleID)
        let spec = DeviceAuthSpec(
            initiateURL: "",
            tokenPollURL: pollURL,
            verifyURL: verifyURL,
            allowedVerificationOrigins: [state.providerOrigin ?? "https://github.com"],
            keychainService: keychainService
        )
        let req = AuthenticateRequest(
            callerAgent: state.callerAgent,
            destination: state.destination,
            appBundleID: state.appBundleID,
            intent: state.intent
        )
        let started = PorterDateFormat.parseISO8601(state.startedAt) ?? Date()
        return await pollDeviceTokenAndFinalize(
            sessionID: sessionID,
            receiptID: state.receiptID,
            req: req,
            capability: capability,
            spec: spec,
            deviceCode: deviceCode,
            interval: state.devicePollInterval,
            grantClassification: state.grantClassification,
            challenges: state.challengesObserved,
            tracked: state.trackedSurfaces,
            startedAt: started,
            maxWaitSeconds: maxWaitSeconds,
            knownSecrets: [deviceCode]
        )
    }

    func pollDeviceTokenAndFinalize(
        sessionID: String,
        receiptID: String,
        req: AuthenticateRequest,
        capability: ProviderCapability,
        spec: DeviceAuthSpec,
        deviceCode: String,
        interval: Int,
        grantClassification: GrantClassification,
        challenges: [ChallengeKind],
        tracked: [TrackedSurface],
        startedAt: Date,
        maxWaitSeconds: Int,
        knownSecrets: [String]
    ) async -> ScopedAuthResult {
        guard let client = deviceClient else {
            return await finalizeFailure(
                sessionID: sessionID,
                receiptID: receiptID,
                req: req,
                capability: capability,
                grantClassification: grantClassification,
                challenges: challenges,
                reason: .missingCapabilityOrSource,
                startedAt: startedAt
            )
        }
        var secrets = knownSecrets
        var sleepSec = max(interval, 1)
        let deadline = Date().addingTimeInterval(TimeInterval(max(maxWaitSeconds, 5)))
        while Date() < deadline {
            if isSessionCancelled(sessionID) {
                activeTrackedSurfaces.removeValue(forKey: sessionID)
                await cleanupSurfaces(tracked)
                vault.keychain.deleteSecret(service: "local.porter.ephemeral.device", account: sessionID)
                deletePendingState(sessionID: sessionID)
                return await finalizeFailure(
                    sessionID: sessionID,
                    receiptID: receiptID,
                    req: req,
                    capability: capability,
                    grantClassification: grantClassification,
                    challenges: challenges,
                    reason: .cancelled,
                    cleanedUp: tracked.map(\.identifier),
                    startedAt: startedAt,
                    knownSecrets: secrets
                )
            }
            if let poll = try? await client.pollToken(url: spec.tokenPollURL, deviceCode: deviceCode) {
                switch poll {
                case .pending:
                    break
                case .slowDown:
                    sleepSec += 3
                case .approved(let token):
                    secrets.append(token)
                    try? await vault.storeServiceCredential(token, service: spec.keychainService)
                    vault.keychain.deleteSecret(service: "local.porter.ephemeral.device", account: sessionID)
                    let readback = await client.verifyAuthenticatedReadback(
                        url: spec.verifyURL,
                        bearerToken: token,
                        expectedField: "tokens"
                    )
                    activeTrackedSurfaces.removeValue(forKey: sessionID)
                    await cleanupSurfaces(tracked)
                    deletePendingState(sessionID: sessionID)
                    if readback.verified {
                        return await finalizeAuthenticated(
                            sessionID: sessionID,
                            receiptID: receiptID,
                            req: req,
                            capability: capability,
                            challengeKind: .oauthDeviceAuthorization,
                            grantClassification: grantClassification,
                            challenges: challenges,
                            readback: readback,
                            cleanedUp: tracked.map(\.identifier),
                            startedAt: startedAt,
                            knownSecrets: secrets
                        )
                    }
                    return await finalizeFailure(
                        sessionID: sessionID,
                        receiptID: receiptID,
                        req: req,
                        capability: capability,
                        grantClassification: grantClassification,
                        challenges: challenges,
                        reason: .readbackFailed,
                        readback: readback,
                        cleanedUp: tracked.map(\.identifier),
                        startedAt: startedAt,
                        knownSecrets: secrets
                    )
                case .expiredOrDenied:
                    activeTrackedSurfaces.removeValue(forKey: sessionID)
                    await cleanupSurfaces(tracked)
                    vault.keychain.deleteSecret(service: "local.porter.ephemeral.device", account: sessionID)
                    deletePendingState(sessionID: sessionID)
                    return await finalizeFailure(
                        sessionID: sessionID,
                        receiptID: receiptID,
                        req: req,
                        capability: capability,
                        grantClassification: grantClassification,
                        challenges: challenges,
                        reason: .readbackFailed,
                        cleanedUp: tracked.map(\.identifier),
                        startedAt: startedAt,
                        knownSecrets: secrets
                    )
                }
            }
            try? await Task.sleep(nanoseconds: UInt64(sleepSec) * 1_000_000_000)
        }
        return ScopedAuthResult(
            sessionID: sessionID,
            status: .humanRequired,
            challengeKind: .oauthConsentGrant,
            grantClassification: grantClassification,
            appBundleID: req.appBundleID,
            destination: capability.allowedOrigins.first ?? req.destination,
            accountMatch: "pending_approval",
            preparedHumanStep: "Awaiting owner approval in prepared browser window.",
            receiptID: receiptID,
            refusalReason: .newAccessGrantRequiresHuman
        )
    }

    // MARK: - 2C. Generic Challenge-Driven OTP / Surface Loop

    #if os(macOS)
    func runIsolatedWebSurfaceFlow(
        sessionID: String,
        receiptID: String,
        req: AuthenticateRequest,
        capability: ProviderCapability,
        loginURL: String,
        expectedCommitment: String?,
        startedAt: Date
    ) async -> ScopedAuthResult {
        guard let url = URL(string: loginURL) else {
            return await finalizeFailure(
                sessionID: sessionID, receiptID: receiptID, req: req, capability: capability,
                grantClassification: .routineVerification, challenges: [],
                reason: .untrustedOrigin, startedAt: startedAt
            )
        }
        let window = await MainActor.run { () -> PorterWebAuthWindow in
            let app = NSApplication.shared
            app.setActivationPolicy(.accessory)
            app.finishLaunching()
            return PorterWebAuthWindow(title: "Porter — \(capability.displayName)", allowedOrigins: capability.allowedOrigins, ephemeral: true)
        }
        let surfaceName = "webkit_window:\(capability.id):\(sessionID)"
        var challengesObserved: [ChallengeKind] = []
        var knownSecrets: [String] = []
        var preTriggerEmailBaseline: (rowID: Int64?, messageIDs: Set<String>)?
        var preTriggerMsgBaseline: (rowID: Int64?, messageIDs: Set<String>)?
        var emailSubmitted = false
        var otpChannelUsed: OTPChannel?
        var armedCommitment: (msg: String, code: String)?

        let cleanupWindow: () async -> Void = {
            await MainActor.run { window.closeAndCleanup() }
        }

        await window.showAndLoad(url)
        await window.pumpEvents(seconds: 1.5)

        for _ in 0..<8 {
            if isSessionCancelled(sessionID) {
                await cleanupWindow()
                return await finalizeFailure(
                    sessionID: sessionID, receiptID: receiptID, req: req, capability: capability,
                    grantClassification: .routineVerification, challenges: challengesObserved,
                    reason: .cancelled, cleanedUp: [surfaceName], startedAt: startedAt, knownSecrets: knownSecrets
                )
            }

            let obs = await window.observeSurface()
            let ledger = await vault.grantLedger()
            let decision = ChallengeClassifier.classify(
                observation: obs,
                capability: capability,
                grantLedger: ledger,
                expectedAccountCommitment: expectedCommitment,
                intent: req.intent
            )
            if !challengesObserved.contains(decision.challengeKind) {
                challengesObserved.append(decision.challengeKind)
            }

            // First-party JSON readback for known web surfaces (e.g. Vercel /api/v2/user).
            if decision.authState == .authenticated || (capability.id == "vercel" && (obs.urlPath?.hasPrefix("/login") == false || armedCommitment != nil)) {
                if capability.id == "vercel" {
                    let apiCheck = await window.firstPartyJSONStatus(path: "/api/v2/user")
                    if apiCheck.authenticated {
                        let readback = ReadbackProof(
                            verified: true,
                            surface: "webkit_first_party_readback",
                            statusSummary: "Verified first-party /api/v2/user HTTP \(apiCheck.status) in isolated WebKit session",
                            measuredAt: PorterDateFormat.iso8601(Date()),
                            metadata: ["http_status": "\(apiCheck.status)", "user_present": "true"]
                        )
                        await cleanupWindow()
                        return await finalizeAuthenticated(
                            sessionID: sessionID, receiptID: receiptID, req: req, capability: capability,
                            challengeKind: otpChannelUsed == .email ? .emailOTP : (otpChannelUsed == .messages ? .smsIMessageOTP : .existingSession),
                            grantClassification: decision.grantClassification, challenges: challengesObserved,
                            otpChannel: otpChannelUsed, messageCommitment: armedCommitment?.msg, codeCommitment: armedCommitment?.code,
                            singleSubmissionArmed: armedCommitment != nil, readback: readback,
                            cleanedUp: [surfaceName], startedAt: startedAt, knownSecrets: knownSecrets
                        )
                    }
                } else if decision.authState == .authenticated {
                    let readback = ReadbackProof(
                        verified: true,
                        surface: "webkit_surface_readback",
                        statusSummary: "Authenticated state verified on \(capability.displayName)",
                        measuredAt: PorterDateFormat.iso8601(Date()),
                        metadata: ["path": obs.urlPath ?? "/"]
                    )
                    await cleanupWindow()
                    return await finalizeAuthenticated(
                        sessionID: sessionID, receiptID: receiptID, req: req, capability: capability,
                        challengeKind: otpChannelUsed == .messages ? .smsIMessageOTP : (otpChannelUsed == .email ? .emailOTP : .existingSession),
                        grantClassification: decision.grantClassification, challenges: challengesObserved,
                        otpChannel: otpChannelUsed, messageCommitment: armedCommitment?.msg, codeCommitment: armedCommitment?.code,
                        singleSubmissionArmed: armedCommitment != nil, readback: readback,
                        cleanedUp: [surfaceName], startedAt: startedAt, knownSecrets: knownSecrets
                    )
                }
            }

            if decision.authState == .failed, let reason = decision.refusalReason {
                await cleanupWindow()
                return await finalizeFailure(
                    sessionID: sessionID, receiptID: receiptID, req: req, capability: capability,
                    grantClassification: decision.grantClassification, challenges: challengesObserved,
                    reason: reason, otpChannel: otpChannelUsed, cleanedUp: [surfaceName],
                    startedAt: startedAt, knownSecrets: knownSecrets
                )
            }

            if decision.authState == .humanRequired {
                await cleanupWindow()
                return await pauseForHumanApproval(
                    sessionID: sessionID, receiptID: receiptID, req: req, capability: capability,
                    spec: nil, obs: obs, decision: decision, tracked: [],
                    challenges: challengesObserved, accountCommitment: expectedCommitment,
                    interval: 5, startedAt: startedAt, knownSecrets: knownSecrets
                )
            }

            // Some providers show "Continue with Email" before revealing the email input field.
            if decision.challengeKind == .otherInteractive && !emailSubmitted {
                if await window.clickButton(matching: ["continue with email", "sign in with email", "use email"]) {
                    await window.pumpEvents(seconds: 1.5)
                    continue
                }
            }

            // Email-first or username-first step -> fill enrolled account alias and trigger verification code.
            if decision.challengeKind == .passwordKeychain && !emailSubmitted {
                let hasPassword = obs.elements.contains { $0.role == "AXSecureTextField" || $0.inputType?.lowercased() == "password" }
                if hasPassword {
                    // Password prompt without OS autofill secret: do not invent or bypass passwords.
                    await cleanupWindow()
                    return await pauseForHumanApproval(
                        sessionID: sessionID, receiptID: receiptID, req: req, capability: capability,
                        spec: nil, obs: obs,
                        decision: ClassificationDecision(
                            authState: .humanRequired,
                            challengeKind: .passwordKeychain,
                            grantClassification: decision.grantClassification,
                            preparedHumanStep: "Password/Keychain autofill required for \(capability.displayName); Porter does not store or guess plaintext passwords."
                        ),
                        tracked: [], challenges: challengesObserved, accountCommitment: expectedCommitment,
                        interval: 5, startedAt: startedAt, knownSecrets: knownSecrets
                    )
                }
                if let alias = req.accountAlias, let rawAccount = await vault.resolveAccountSecret(alias: alias) {
                    knownSecrets.append(rawAccount)
                    // Capture OTP baselines BEFORE triggering email/SMS send!
                    if let es = emailSource { preTriggerEmailBaseline = await es.captureBaseline() }
                    if let ms = messagesSource { preTriggerMsgBaseline = await ms.captureBaseline() }
                    let kind = rawAccount.contains("@") ? "email" : "phone"
                    let filled = await window.fillInput(kind: kind, value: rawAccount)
                    if filled {
                        await window.pumpEvents(seconds: 0.4)
                        noteStage(sessionID, .identifierSubmitted)
                        _ = await window.clickButton(matching: ["continue with email", "continue", "next", "send code", "log in", "sign in"])
                        emailSubmitted = true
                        await window.pumpEvents(seconds: 4.5)
                        continue
                    }
                }
            }

            // OTP verification step (Email or Messages/SMS).
            if (decision.challengeKind == .emailOTP || decision.challengeKind == .smsIMessageOTP) && armedCommitment == nil {
                let channel: OTPChannel = decision.challengeKind == .emailOTP ? .email : .messages
                otpChannelUsed = channel
                guard let source = (channel == .email ? emailSource : messagesSource) else {
                    await cleanupWindow()
                    return await finalizeFailure(
                        sessionID: sessionID, receiptID: receiptID, req: req, capability: capability,
                        grantClassification: decision.grantClassification, challenges: challengesObserved,
                        reason: .missingCapabilityOrSource, otpChannel: channel, cleanedUp: [surfaceName],
                        startedAt: startedAt, knownSecrets: knownSecrets
                    )
                }
                let salt = await vault.salt
                let rawAcct = req.accountAlias != nil ? await vault.resolveAccountSecret(alias: req.accountAlias!) : nil
                if let rawAcct { knownSecrets.append(rawAcct) }
                let recipCommit = resolveChannelRecipientCommitment(
                    channel: channel,
                    salt: salt,
                    rawAcct: rawAcct,
                    expectedCommitment: expectedCommitment
                )
                let baseline: (rowID: Int64?, messageIDs: Set<String>)
                if let pre = (channel == .email ? preTriggerEmailBaseline : preTriggerMsgBaseline) {
                    baseline = pre
                } else {
                    baseline = await source.captureBaseline()
                }
                let ticket = ChallengeTicket(
                    sessionID: sessionID,
                    destination: capability.id,
                    accountCommitment: recipCommit,
                    expectedRecipientCommitment: recipCommit,
                    channel: channel,
                    senderDomains: capability.otpSenderDomains,
                    brandKeywords: capability.otpBrandKeywords,
                    baselineRowID: baseline.rowID,
                    baselineMessageIDs: baseline.messageIDs,
                    issuedAt: startedAt
                )
                do {
                    _ = try await otpBroker.beginChallenge(ticket)
                    let deadline = Date().addingTimeInterval(TimeInterval(max(req.otpTimeoutSeconds, 45)))
                    var bound: BoundOTP?
                    var lastRefusal: RefusalReason = .staleCode

                    while Date() < deadline && bound == nil {
                        try await otpBroker.checkNotCancelled(sessionID)
                        let candidates = await source.pollCandidates(
                            afterRowID: baseline.rowID,
                            notBefore: startedAt,
                            senderDomains: capability.otpSenderDomains,
                            brandKeywords: capability.otpBrandKeywords,
                            salt: salt,
                            expectedAccountFallback: rawAcct
                        )
                        for cand in candidates {
                            knownSecrets.append(cand.code)
                            do {
                                bound = try await otpBroker.evaluateCandidate(cand, for: sessionID, now: Date())
                                break
                            } catch let r as RefusalReason {
                                lastRefusal = r
                                if r == .cancelled || r == .competingRequest { throw r }
                            }
                        }
                        if bound == nil {
                            await window.pumpEvents(seconds: 2.5)
                        }
                    }

                    guard let verifiedOTP = bound else { throw lastRefusal }
                    knownSecrets.append(verifiedOTP.code)
                    if isSessionCancelled(sessionID) { throw RefusalReason.cancelled }
                    try await otpBroker.checkNotCancelled(sessionID)

                    // Arm single-submission BEFORE typing so auto-submit forms cannot race cancellation or replay checks.
                    noteStage(sessionID, .codeSubmitted); let armed = try await otpBroker.armSubmission(
                        boundOTP: verifiedOTP,
                        fieldFingerprint: "webkit:\(capability.id):otp",
                        now: Date()
                    )
                    armedCommitment = (armed.messageCommitment, armed.codeCommitment)
                    let filled = await window.fillInput(kind: "otp", value: verifiedOTP.code)
                    guard filled else { throw RefusalReason.readbackFailed }

                    // Wait briefly for auto-submit OTP inputs; click Continue/Verify only if still on OTP screen.
                    await window.pumpEvents(seconds: 2.5)
                    let postFill = await window.observeSurface()
                    let postDecision = ChallengeClassifier.classify(observation: postFill, capability: capability, grantLedger: ledger, expectedAccountCommitment: expectedCommitment)
                    if postDecision.challengeKind == .emailOTP || postDecision.challengeKind == .smsIMessageOTP {
                        _ = await window.clickButton(matching: ["verify", "continue", "submit", "sign in", "log in"])
                        await window.pumpEvents(seconds: 4.0)
                    } else {
                        await window.pumpEvents(seconds: 2.5)
                    }
                    await otpBroker.finish(sessionID)
                    continue
                } catch let reason as RefusalReason {
                    await otpBroker.finish(sessionID)
                    await cleanupWindow()
                    return await finalizeFailure(
                        sessionID: sessionID, receiptID: receiptID, req: req, capability: capability,
                        grantClassification: decision.grantClassification, challenges: challengesObserved,
                        reason: reason, otpChannel: channel, cleanedUp: [surfaceName],
                        startedAt: startedAt, knownSecrets: knownSecrets
                    )
                } catch {
                    await otpBroker.finish(sessionID)
                    await cleanupWindow()
                    return await finalizeFailure(
                        sessionID: sessionID, receiptID: receiptID, req: req, capability: capability,
                        grantClassification: decision.grantClassification, challenges: challengesObserved,
                        reason: .readbackFailed, otpChannel: channel, cleanedUp: [surfaceName],
                        startedAt: startedAt, knownSecrets: knownSecrets
                    )
                }
            }

            await window.pumpEvents(seconds: 2.0)
        }

        let finalObs = await window.observeSurface()
        await cleanupWindow()
        let failReadback = ReadbackProof(
            verified: false,
            surface: "webkit_surface_observation",
            statusSummary: "Did not reach verified authenticated state",
            measuredAt: PorterDateFormat.iso8601(Date()),
            metadata: [
                "url_path": PorterRedactor.redact(finalObs.urlPath ?? ""),
                "window_title": PorterRedactor.redact(finalObs.windowTitle),
                "email_submitted": emailSubmitted ? "true" : "false",
                "element_count": "\(finalObs.elements.count)",
                "page_excerpt": PorterRedactor.redact(String(finalObs.pageText.replacingOccurrences(of: "\n", with: " ").prefix(220))),
            ]
        )
        return await finalizeFailure(
            sessionID: sessionID, receiptID: receiptID, req: req, capability: capability,
            grantClassification: .routineVerification, challenges: challengesObserved,
            reason: .readbackFailed, otpChannel: otpChannelUsed,
            messageCommitment: armedCommitment?.msg, codeCommitment: armedCommitment?.code,
            singleSubmissionArmed: armedCommitment != nil, readback: failReadback, cleanedUp: [surfaceName],
            startedAt: startedAt, knownSecrets: knownSecrets
        )
    }
    #endif

    /// Multi-step challenge-driven browser tab loop preferring OS/browser Password Autofill
    /// while isolating work to one tracked disposable tab and automatically handling Email/SMS OTPs.
    func runTrackedBrowserChallengeLoop(
        sessionID: String,
        receiptID: String,
        req: AuthenticateRequest,
        capability: ProviderCapability,
        loginURL: String,
        incognito: Bool = false,
        expectedCommitment: String?,
        startedAt: Date
    ) async -> ScopedAuthResult {
        guard let driver = surfaceDriver else {
            return await finalizeFailure(
                sessionID: sessionID, receiptID: receiptID, req: req, capability: capability,
                grantClassification: .routineVerification, challenges: [],
                reason: .missingCapabilityOrSource, startedAt: startedAt
            )
        }
        let tab: TrackedSurface
        do {
            tab = try await openTaskOwnedTab(driver, url: loginURL, incognito: incognito, sessionID: sessionID)
        } catch let reason as RefusalReason {
            return await finalizeFailure(
                sessionID: sessionID, receiptID: receiptID, req: req, capability: capability,
                grantClassification: .routineVerification, challenges: [],
                reason: reason, startedAt: startedAt
            )
        } catch {
            return await finalizeFailure(
                sessionID: sessionID, receiptID: receiptID, req: req, capability: capability,
                grantClassification: .routineVerification, challenges: [],
                reason: .missingCapabilityOrSource, startedAt: startedAt
            )
        }

        activeTrackedSurfaces[sessionID] = [tab]
        if isSessionCancelled(sessionID) {
            activeTrackedSurfaces.removeValue(forKey: sessionID)
            await cleanupSurfaces([tab])
            return await finalizeFailure(
                sessionID: sessionID, receiptID: receiptID, req: req, capability: capability,
                grantClassification: .routineVerification, challenges: [],
                reason: .cancelled, cleanedUp: [tab.identifier], startedAt: startedAt
            )
        }
        try? await Task.sleep(nanoseconds: 3_500_000_000)
        return await driveTrackedBrowserSession(
            sessionID: sessionID,
            receiptID: receiptID,
            req: req,
            capability: capability,
            tab: tab,
            expectedCommitment: expectedCommitment,
            startedAt: startedAt,
            preCapturedEmailBaseline: nil,
            preCapturedMsgBaseline: nil,
            challengesObserved: [],
            downloadReauthAlreadyProbed: false
        )
    }

    public static func extractSameAccountSecurityCode(from text: String) -> (raw: String, compact: String)? {
        // Matches Google g.co/sc 10-digit grouped ("12345 67890") or 8-10 digit contiguous security codes.
        let patterns = [
            #"(?<!\d)(\d{5}\s+\d{5})(?!\d)"#,
            #"(?<!\d)(\d{4}\s+\d{4})(?!\d)"#,
            #"(?i)(?:security\s*code|code\s*1|code\s*2)[^0-9]{0,24}(\d{8,10})\b"#,
            #"(?<!\d)(\d{10})(?!\d)"#,
        ]
        for pattern in patterns {
            if let regex = try? NSRegularExpression(pattern: pattern),
               let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
               match.numberOfRanges >= 2,
               let range = Range(match.range(at: 1), in: text) {
                let raw = String(text[range]).trimmingCharacters(in: .whitespacesAndNewlines)
                let compact = raw.filter(\.isNumber)
                if compact.count >= 8 && compact.count <= 10 {
                    return (raw, compact)
                }
            }
        }
        return nil
    }

    public static func extractTakeoutReadinessMetadata(from obs: SurfaceObservation) -> [String: String] {
        var meta: [String: String] = [:]
        if let path = obs.urlPath,
           let range = path.range(of: #"/manage/archive/([0-9a-fA-F-]{8,64})"#, options: .regularExpression) {
            let suffix = String(path[range]).replacingOccurrences(of: "/manage/archive/", with: "")
            if !suffix.isEmpty { meta["archive_id"] = suffix }
        }
        let downloadLinks = obs.elements.filter { el in
            let l = el.label.lowercased()
            return (el.role == "AXLink" || el.role == "AXButton") && l.contains("download part ")
        }
        if !downloadLinks.isEmpty {
            meta["parts_ready"] = "\(downloadLinks.count)"
        }
        let text = obs.pageText
        if let r = text.range(of: #"Overall status:\s*(Completed|Pending|Expired|Failed|Ready)"#, options: .regularExpression) {
            meta["overall_status"] = PorterRedactor.redact(String(text[r]).replacingOccurrences(of: "Overall status:", with: "").trimmingCharacters(in: .whitespacesAndNewlines))
        }
        if let r = text.range(of: #"Creation date:\s*\"?([A-Za-z]+ \d{1,2}, \d{4})\"?"#, options: .regularExpression) {
            let v = String(text[r]).replacingOccurrences(of: "Creation date:", with: "").replacingOccurrences(of: "\"", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
            meta["creation_date"] = PorterRedactor.redact(v)
        }
        if let r = text.range(of: #"Expiration date:\s*\"?([A-Za-z]+ \d{1,2}, \d{4})\"?"#, options: .regularExpression) {
            let v = String(text[r]).replacingOccurrences(of: "Expiration date:", with: "").replacingOccurrences(of: "\"", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
            meta["expiration_date"] = PorterRedactor.redact(v)
        }
        if let r = text.range(of: #"Total size of your export:\s*([0-9.]+\s*[KMGT]?B)"#, options: .regularExpression) {
            let v = String(text[r]).replacingOccurrences(of: "Total size of your export:", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
            meta["total_size"] = PorterRedactor.redact(v)
        }
        return meta
    }

    func driveTrackedBrowserSession(
        sessionID: String,
        receiptID: String,
        req: AuthenticateRequest,
        capability: ProviderCapability,
        tab: TrackedSurface,
        expectedCommitment: String?,
        startedAt: Date,
        preCapturedEmailBaseline: (rowID: Int64?, messageIDs: Set<String>)?,
        preCapturedMsgBaseline: (rowID: Int64?, messageIDs: Set<String>)?,
        challengesObserved initialChallenges: [ChallengeKind],
        downloadReauthAlreadyProbed: Bool = false
    ) async -> ScopedAuthResult {
        guard let driver = surfaceDriver else {
            return await finalizeFailure(
                sessionID: sessionID, receiptID: receiptID, req: req, capability: capability,
                grantClassification: .routineVerification, challenges: initialChallenges,
                reason: .missingCapabilityOrSource, startedAt: startedAt
            )
        }

        var challengesObserved = initialChallenges
        var knownSecrets: [String] = []
        var preTriggerEmailBaseline = preCapturedEmailBaseline
        var preTriggerMsgBaseline = preCapturedMsgBaseline
        var emailSubmitted = false
        var passwordAutoSubmitted = false
        var triedAnotherWay = false
        var gcoScAttempted = false
        var passkeyAttempted = false
        var passkeySheetContinued = false
        var downloadReauthProbed = downloadReauthAlreadyProbed
        var takeoutMeta: [String: String] = [:]
        var otpChannelUsed: OTPChannel?
        var armedCommitment: (msg: String, code: String)?

        activeTrackedSurfaces[sessionID] = [tab]
        for _ in 0..<10 {
            if isSessionCancelled(sessionID) {
                activeTrackedSurfaces.removeValue(forKey: sessionID)
                await cleanupSurfaces([tab])
                deletePendingState(sessionID: sessionID)
                return await finalizeFailure(
                    sessionID: sessionID, receiptID: receiptID, req: req, capability: capability,
                    grantClassification: .routineVerification, challenges: challengesObserved,
                    reason: .cancelled, cleanedUp: [tab.identifier], startedAt: startedAt, knownSecrets: knownSecrets
                )
            }

            let obs = await enrichDetectedAccount(await driver.observeTrackedSurface(tab))
            let ledger = await vault.grantLedger()
            let decision = ChallengeClassifier.classify(
                observation: obs,
                capability: capability,
                grantLedger: ledger,
                expectedAccountCommitment: expectedCommitment,
                intent: req.intent
            )
            if !challengesObserved.contains(decision.challengeKind) {
                challengesObserved.append(decision.challengeKind)
            }

            if capability.id == "google.takeout", obs.urlOrigin == "https://takeout.google.com" {
                let extracted = Self.extractTakeoutReadinessMetadata(from: obs)
                for (k, v) in extracted { takeoutMeta[k] = v }
                // For explicit `authenticate` intent on a ready Takeout archive, probe Download part 1 once
                // so Google's download-time reauthentication challenge is exercised rather than skipped.
                if decision.authState == .authenticated,
                   req.intent == .authenticate,
                   !downloadReauthProbed,
                   obs.elements.contains(where: { $0.label.lowercased().contains("download part 1 of") }) {
                    downloadReauthProbed = true
                    try? await driver.clickButton(observation: obs, labelKeywords: ["download part 1 of"])
                    try? await Task.sleep(nanoseconds: 3_500_000_000)
                    continue
                }
            }

            let vercelPostOTPAuthed: Bool = {
                guard capability.id == "vercel", armedCommitment != nil,
                      let p = obs.urlPath, !p.isEmpty, !p.hasPrefix("/login") else { return false }
                let low = (obs.windowTitle + " " + obs.pageText).lowercased()
                return !low.contains("log in to vercel") && !low.contains("verification code") && !low.contains("security code")
            }()

            let takeoutDownloadRedirectAuthed: Bool = {
                guard capability.id == "google.takeout",
                      obs.urlOrigin == "https://takeout.google.com",
                      let p = obs.urlPath?.lowercased(),
                      p.contains("/takeout/download") else { return false }
                return true
            }()

            if decision.authState == .authenticated || vercelPostOTPAuthed || takeoutDownloadRedirectAuthed {
                let safeTitle = PorterRedactor.redact(obs.windowTitle)
                let routeState = (obs.urlPath?.hasPrefix("/login") == false) ? "authenticated_route" : "root"
                var meta: [String: String] = ["route_state": routeState]
                for (k, v) in takeoutMeta { meta[k] = v }
                let readback = ReadbackProof(
                    verified: true,
                    surface: "browser_native_readback",
                    statusSummary: "Verified authenticated state on \(capability.displayName) (\(safeTitle))",
                    measuredAt: PorterDateFormat.iso8601(Date()),
                    metadata: meta
                )
                activeTrackedSurfaces.removeValue(forKey: sessionID)
                await cleanupSurfaces([tab])
                deletePendingState(sessionID: sessionID)
                return await finalizeAuthenticated(
                    sessionID: sessionID, receiptID: receiptID, req: req, capability: capability,
                    challengeKind: otpChannelUsed == .messages ? .smsIMessageOTP : (otpChannelUsed == .email ? .emailOTP : .existingSession),
                    grantClassification: decision.grantClassification, challenges: challengesObserved,
                    otpChannel: otpChannelUsed, messageCommitment: armedCommitment?.msg, codeCommitment: armedCommitment?.code,
                    singleSubmissionArmed: armedCommitment != nil, readback: readback,
                    cleanedUp: [tab.identifier], startedAt: startedAt, knownSecrets: knownSecrets
                )
            }

            if decision.authState == .failed, let reason = decision.refusalReason {
                activeTrackedSurfaces.removeValue(forKey: sessionID)
                await cleanupSurfaces([tab])
                deletePendingState(sessionID: sessionID)
                return await finalizeFailure(
                    sessionID: sessionID, receiptID: receiptID, req: req, capability: capability,
                    grantClassification: decision.grantClassification, challenges: challengesObserved,
                    reason: reason, otpChannel: otpChannelUsed, cleanedUp: [tab.identifier],
                    startedAt: startedAt, knownSecrets: knownSecrets
                )
            }

            if decision.authState == .humanRequired {
                if let es = emailSource, preTriggerEmailBaseline == nil { preTriggerEmailBaseline = await es.captureBaseline() }
                if let ms = messagesSource, preTriggerMsgBaseline == nil { preTriggerMsgBaseline = await ms.captureBaseline() }
                // Keep the prepared tab open for human completion and automatic resume!
                return await pauseForHumanApproval(
                    sessionID: sessionID, receiptID: receiptID, req: req, capability: capability,
                    spec: nil, obs: obs, decision: decision, tracked: [tab],
                    challenges: challengesObserved, accountCommitment: expectedCommitment,
                    interval: 3, startedAt: startedAt, knownSecrets: knownSecrets,
                    preTriggerEmailMessageIDs: Array(preTriggerEmailBaseline?.messageIDs ?? []),
                    preTriggerMessagesRowID: preTriggerMsgBaseline?.rowID
                )
            }

            let lowPage = (obs.windowTitle + " " + obs.pageText).lowercased()
            let lowPath = (obs.urlPath ?? "").lowercased()

            // Account Chooser: select ONLY the enrolled account, refuse mismatch if absent.
            if lowPath.contains("accountchooser") || lowPage.contains("choose an account") {
                if let alias = req.accountAlias, let rawAccount = await vault.resolveAccountSecret(alias: alias) {
                    knownSecrets.append(rawAccount)
                    let targetLower = rawAccount.lowercased()
                    if obs.elements.contains(where: { $0.label.lowercased().contains(targetLower) }) {
                        try? await driver.clickButton(observation: obs, labelKeywords: [rawAccount])
                        try? await Task.sleep(nanoseconds: 2_500_000_000)
                        continue
                    } else if obs.detectedAccountCommitment != nil {
                        activeTrackedSurfaces.removeValue(forKey: sessionID)
                        await cleanupSurfaces([tab])
                        deletePendingState(sessionID: sessionID)
                        return await finalizeFailure(
                            sessionID: sessionID, receiptID: receiptID, req: req, capability: capability,
                            grantClassification: decision.grantClassification, challenges: challengesObserved,
                            reason: .accountMismatch, cleanedUp: [tab.identifier],
                            startedAt: startedAt, knownSecrets: knownSecrets
                        )
                    }
                }
            }

            // Legitimate same-account g.co/sc security code challenge (ONLY when actually supplied by Google on screen).
            if obs.urlOrigin == "https://accounts.google.com",
               lowPage.contains("g.co/sc"),
               !gcoScAttempted {
                gcoScAttempted = true
                do {
                    let scTab = try await driver.openBrowserTab(url: "https://g.co/sc", incognito: false)
                    try? await Task.sleep(nanoseconds: 2_500_000_000)
                    let scObs = await enrichDetectedAccount(await driver.observeTrackedSurface(scTab))
                    await driver.closeTrackedSurface(scTab)

                    guard let scOrigin = scObs.urlOrigin, capability.isOriginAllowed(scOrigin) else {
                        throw RefusalReason.untrustedOrigin
                    }
                    if let expected = expectedCommitment,
                       let scDetected = scObs.detectedAccountCommitment,
                       expected != scDetected {
                        throw RefusalReason.accountMismatch
                    }
                    guard let extracted = Self.extractSameAccountSecurityCode(from: scObs.pageText) else {
                        throw RefusalReason.readbackFailed
                    }
                    knownSecrets.append(extracted.raw)
                    knownSecrets.append(extracted.compact)
                    let salt = await vault.salt
                    let codeCommit = PorterRedactor.commitment(namespace: "otp", salt: salt, secret: "\(capability.id):\(extracted.compact)")
                    let msgCommit = PorterRedactor.commitment(namespace: "msg", salt: salt, secret: "gco_sc:\(sessionID)")
                    armedCommitment = (msgCommit, codeCommit)
                    _ = try await driver.fillField(observation: obs, roleHint: "code", value: extracted.compact)
                    try? await Task.sleep(nanoseconds: 500_000_000)
                    let freshObs = await enrichDetectedAccount(await driver.observeTrackedSurface(tab))
                    noteStage(sessionID, .codeSubmitted); try? await driver.clickButton(observation: freshObs, labelKeywords: ["next", "verify", "continue", "submit"])
                    try? await Task.sleep(nanoseconds: 3_500_000_000)
                    continue
                } catch let reason as RefusalReason {
                    activeTrackedSurfaces.removeValue(forKey: sessionID)
                    await cleanupSurfaces([tab])
                    deletePendingState(sessionID: sessionID)
                    return await finalizeFailure(
                        sessionID: sessionID, receiptID: receiptID, req: req, capability: capability,
                        grantClassification: decision.grantClassification, challenges: challengesObserved,
                        reason: reason, cleanedUp: [tab.identifier],
                        startedAt: startedAt, knownSecrets: knownSecrets
                    )
                } catch {
                    // Fall through to human handoff if g.co/sc could not be completed automatically.
                }
            }

            // Multi-method selector (e.g. Google "Choose how you want to sign in:"):
            // Prefer routine enrolled Email OTP, SMS OTP, or explicit g.co/sc when offered;
            // NEVER click into Account Recovery; pause cleanly for Password Autofill or Passkey Touch ID.
            if lowPage.contains("choose how you want to sign in") || lowPath.contains("/challenge/selection") {
                let actionEls = obs.elements.filter { ($0.role == "AXLink" || $0.role == "AXButton") && $0.enabled }
                let rawAcct = req.accountAlias != nil ? await vault.resolveAccountSecret(alias: req.accountAlias!) : nil
                if let rawAcct { knownSecrets.append(rawAcct) }

                // 1. Enrolled email OTP matching the exact enrolled email (never unrelated recovery addresses).
                if let rawAcct, rawAcct.contains("@") {
                    let parts = rawAcct.lowercased().split(separator: "@")
                    let domain = parts.count == 2 ? String(parts[1]) : ""
                    if let emailOpt = actionEls.first(where: { el in
                        let l = el.label.lowercased()
                        return l.contains("verification code") && !domain.isEmpty && l.contains(domain)
                    }) {
                        if let es = emailSource { preTriggerEmailBaseline = await es.captureBaseline() }
                        try? await driver.clickButton(observation: obs, labelKeywords: [emailOpt.label])
                        try? await Task.sleep(nanoseconds: 3_000_000_000)
                        continue
                    }
                }

                // 2. SMS / text verification code option.
                if let smsOpt = actionEls.first(where: { el in
                    let l = el.label.lowercased()
                    return (l.contains("text") || l.contains("sms") || (l.contains("verification code at") && !l.contains("@")))
                }) {
                    if let ms = messagesSource { preTriggerMsgBaseline = await ms.captureBaseline() }
                    try? await driver.clickButton(observation: obs, labelKeywords: [smsOpt.label])
                    try? await Task.sleep(nanoseconds: 3_000_000_000)
                    continue
                }

                // 3. Explicit g.co/sc security code option.
                if let scOpt = actionEls.first(where: { el in
                    let l = el.label.lowercased()
                    return l.contains("security code") || l.contains("g.co/sc")
                }) {
                    try? await driver.clickButton(observation: obs, labelKeywords: [scOpt.label])
                    try? await Task.sleep(nanoseconds: 2_500_000_000)
                    continue
                }

                // 4. Supported OS Passkey option: try once on Macs where AuthenticationServices offers
                // a non-biometric Continue sheet; if CoreAuthUI/Touch ID appears, Porter pauses cleanly at human_required.
                let hasPasskeyOption = actionEls.contains(where: { $0.label.lowercased().contains("passkey") })
                if hasPasskeyOption && !passkeyAttempted {
                    passkeyAttempted = true
                    try? await driver.clickButton(observation: obs, labelKeywords: ["use your passkey", "use passkey", "passkey"])
                    try? await Task.sleep(nanoseconds: 2_500_000_000)
                    continue
                }

                // 5. Only human-only options remain (e.g. Enter your password + biometric Passkey).
                // Return to "Enter your password" if offered (so iCloud Passwords AutoFill + Passkey are ready),
                // then pause cleanly at human_required without entering Account Recovery!
                if let es = emailSource, preTriggerEmailBaseline == nil { preTriggerEmailBaseline = await es.captureBaseline() }
                if let ms = messagesSource, preTriggerMsgBaseline == nil { preTriggerMsgBaseline = await ms.captureBaseline() }
                let hasPwdOption = actionEls.contains(where: { $0.label.lowercased().contains("enter your password") })
                if hasPwdOption {
                    try? await driver.clickButton(observation: obs, labelKeywords: ["enter your password"])
                    try? await Task.sleep(nanoseconds: 2_000_000_000)
                }
                let methodsDesc = [
                    hasPwdOption ? "iCloud Passwords / Password Autofill" : nil,
                    hasPasskeyOption ? "Passkey / Touch ID" : nil,
                ].compactMap { $0 }.joined(separator: " or ")
                let humanDecision = ClassificationDecision(
                    authState: .humanRequired,
                    challengeKind: hasPwdOption ? .passwordKeychain : .passkeyUserPresence,
                    grantClassification: decision.grantClassification,
                    refusalReason: hasPwdOption ? nil : .passkeyRequiresHuman,
                    preparedHumanStep: "Google offered only owner-presence methods (\(methodsDesc.isEmpty ? "Password / Passkey" : methodsDesc)) — no SMS OTP, enrolled-email OTP, or g.co/sc code was supplied. Complete verification in the prepared \(capability.displayName) Chrome tab; Porter will resume automatically."
                )
                return await pauseForHumanApproval(
                    sessionID: sessionID, receiptID: receiptID, req: req, capability: capability,
                    spec: nil, obs: obs, decision: humanDecision, tracked: [tab],
                    challenges: challengesObserved, accountCommitment: expectedCommitment,
                    interval: 3, startedAt: startedAt, knownSecrets: knownSecrets,
                    preTriggerEmailMessageIDs: Array(preTriggerEmailBaseline?.messageIDs ?? []),
                    preTriggerMessagesRowID: preTriggerMsgBaseline?.rowID
                )
            }

            // Supported non-biometric OS Passkey picker ("Apple Passwords" -> macOS "Continue" without CoreAuthUI/Touch ID).
            if decision.challengeKind == .passkeyUserPresence && decision.authState == .challengeActive {
                let hasApplePasswordsBtn = obs.elements.contains {
                    $0.role == "AXButton" && $0.enabled && $0.label.lowercased().contains("apple passwords")
                }
                if hasApplePasswordsBtn && !passkeyAttempted {
                    passkeyAttempted = true
                    try? await driver.clickButton(observation: obs, labelKeywords: ["apple passwords"])
                    try? await Task.sleep(nanoseconds: 2_500_000_000)
                    continue
                }
                if !passkeySheetContinued {
                    passkeySheetContinued = true
                    // Capture OTP baselines BEFORE clicking Continue so immediate SMS/Email 2SV (e.g. Ring) is never marked stale.
                    if let es = emailSource, preTriggerEmailBaseline == nil { preTriggerEmailBaseline = await es.captureBaseline() }
                    if let ms = messagesSource, preTriggerMsgBaseline == nil { preTriggerMsgBaseline = await ms.captureBaseline() }
                    noteStage(sessionID, .passkeyContinued); try? await driver.clickButton(observation: obs, labelKeywords: ["continue"])
                    try? await Task.sleep(nanoseconds: 3_500_000_000)
                    continue
                }
                let humanDecision = ClassificationDecision(
                    authState: .humanRequired,
                    challengeKind: .passkeyUserPresence,
                    grantClassification: decision.grantClassification,
                    refusalReason: .passkeyRequiresHuman,
                    preparedHumanStep: "Complete the Passkey prompt in \(obs.appName) (\(PorterRedactor.redact(obs.windowTitle))); Porter will resume automatically."
                )
                return await pauseForHumanApproval(
                    sessionID: sessionID, receiptID: receiptID, req: req, capability: capability,
                    spec: nil, obs: obs, decision: humanDecision, tracked: [tab],
                    challenges: challengesObserved, accountCommitment: expectedCommitment,
                    interval: 3, startedAt: startedAt, knownSecrets: knownSecrets,
                    preTriggerEmailMessageIDs: Array(preTriggerEmailBaseline?.messageIDs ?? []),
                    preTriggerMessagesRowID: preTriggerMsgBaseline?.rowID
                )
            }

            if decision.challengeKind == .otherInteractive && !emailSubmitted {
                if (try? await driver.clickButton(observation: obs, labelKeywords: ["sign in", "continue with email", "log in"])) != nil {
                    try? await Task.sleep(nanoseconds: 2_000_000_000)
                    continue
                }
            }

            if decision.challengeKind == .passwordKeychain {
                let passwordField = obs.elements.first {
                    $0.role == "AXSecureTextField"
                        || $0.inputType?.lowercased() == "password"
                        || ($0.role == "AXTextField" && $0.label.lowercased().contains("password"))
                }
                if let pw = passwordField {
                    // Prefer OS/browser Password Autofill: only submit if already populated by OS/browser autofill.
                    if let val = pw.value, !val.isEmpty, !passwordAutoSubmitted {
                        if let es = emailSource { preTriggerEmailBaseline = await es.captureBaseline() }
                        if let ms = messagesSource { preTriggerMsgBaseline = await ms.captureBaseline() }
                        do {
                            noteStage(sessionID, .credentialSubmitted); try await driver.clickButton(observation: obs, labelKeywords: ["sign in", "continue", "log in", "next"])
                            passwordAutoSubmitted = true
                            try? await Task.sleep(nanoseconds: 3_500_000_000)
                            continue
                        } catch {
                            // fall through to method exploration / human handoff below
                        }
                    }
                    // On Google/multi-method providers, explore "Try another way" once before pausing at human_required
                    // so routine SMS/Email OTP or g.co/sc methods are discovered if offered.
                    if !triedAnotherWay,
                       obs.urlOrigin == "https://accounts.google.com",
                       obs.elements.contains(where: { ($0.role == "AXButton" || $0.role == "AXLink") && $0.enabled && $0.label.lowercased().contains("try another way") }) {
                        triedAnotherWay = true
                        try? await driver.clickButton(observation: obs, labelKeywords: ["try another way"])
                        try? await Task.sleep(nanoseconds: 2_500_000_000)
                        continue
                    }
                    // Empty password field -> capture baselines BEFORE pausing so resume catches any fresh 2SV OTP!
                    if let es = emailSource, preTriggerEmailBaseline == nil { preTriggerEmailBaseline = await es.captureBaseline() }
                    if let ms = messagesSource, preTriggerMsgBaseline == nil { preTriggerMsgBaseline = await ms.captureBaseline() }
                    let humanDecision = ClassificationDecision(
                        authState: .humanRequired,
                        challengeKind: .passwordKeychain,
                        grantClassification: decision.grantClassification,
                        preparedHumanStep: "Unlock OS/Chrome Password Autofill (or use Passkey / Touch ID) in the prepared \(capability.displayName) tab; Porter will automatically handle any follow-up verification code and verify readback."
                    )
                    return await pauseForHumanApproval(
                        sessionID: sessionID, receiptID: receiptID, req: req, capability: capability,
                        spec: nil, obs: obs, decision: humanDecision, tracked: [tab],
                        challenges: challengesObserved, accountCommitment: expectedCommitment,
                        interval: 3, startedAt: startedAt, knownSecrets: knownSecrets,
                        preTriggerEmailMessageIDs: Array(preTriggerEmailBaseline?.messageIDs ?? []),
                        preTriggerMessagesRowID: preTriggerMsgBaseline?.rowID
                    )
                }

                // Email-first step (e.g. Ring step 1 before password / SMS OTP, or Vercel email OTP).
                if !emailSubmitted, let alias = req.accountAlias, let rawAccount = await vault.resolveAccountSecret(alias: alias) {
                    knownSecrets.append(rawAccount)
                    if let es = emailSource { preTriggerEmailBaseline = await es.captureBaseline() }
                    if let ms = messagesSource { preTriggerMsgBaseline = await ms.captureBaseline() }
                    let roleHint = rawAccount.contains("@") ? "email" : "phone"
                    do {
                        _ = try await driver.fillField(observation: obs, roleHint: roleHint, value: rawAccount)
                        try? await Task.sleep(nanoseconds: 500_000_000)
                        let freshObs = await driver.observeTrackedSurface(tab)
                        noteStage(sessionID, .identifierSubmitted); try await driver.clickButton(observation: freshObs, labelKeywords: ["continue with email", "continue", "next", "sign in", "log in"])
                        emailSubmitted = true
                        try? await Task.sleep(nanoseconds: 4_500_000_000)
                        continue
                    } catch {
                        // retry on next loop iteration
                    }
                }
            }

            if (decision.challengeKind == .emailOTP || decision.challengeKind == .smsIMessageOTP) && armedCommitment == nil {
                let channel: OTPChannel = decision.challengeKind == .emailOTP ? .email : .messages
                otpChannelUsed = channel
                guard let source = (channel == .email ? emailSource : messagesSource) else {
                    activeTrackedSurfaces.removeValue(forKey: sessionID)
                    await cleanupSurfaces([tab])
                    deletePendingState(sessionID: sessionID)
                    return await finalizeFailure(
                        sessionID: sessionID, receiptID: receiptID, req: req, capability: capability,
                        grantClassification: decision.grantClassification, challenges: challengesObserved,
                        reason: .missingCapabilityOrSource, otpChannel: channel, cleanedUp: [tab.identifier],
                        startedAt: startedAt, knownSecrets: knownSecrets
                    )
                }
                let salt = await vault.salt
                let rawAcct = req.accountAlias != nil ? await vault.resolveAccountSecret(alias: req.accountAlias!) : nil
                if let rawAcct { knownSecrets.append(rawAcct) }
                let recipCommit = resolveChannelRecipientCommitment(
                    channel: channel,
                    salt: salt,
                    rawAcct: rawAcct,
                    expectedCommitment: expectedCommitment
                )
                let baseline: (rowID: Int64?, messageIDs: Set<String>)
                if let pre = (channel == .email ? preTriggerEmailBaseline : preTriggerMsgBaseline) {
                    baseline = pre
                } else {
                    baseline = await source.captureBaseline()
                }
                let ticket = ChallengeTicket(
                    sessionID: sessionID,
                    destination: capability.id,
                    accountCommitment: recipCommit,
                    expectedRecipientCommitment: recipCommit,
                    channel: channel,
                    senderDomains: capability.otpSenderDomains,
                    brandKeywords: capability.otpBrandKeywords,
                    baselineRowID: baseline.rowID,
                    baselineMessageIDs: baseline.messageIDs,
                    issuedAt: startedAt
                )
                do {
                    _ = try await otpBroker.beginChallenge(ticket)
                    let deadline = Date().addingTimeInterval(TimeInterval(max(req.otpTimeoutSeconds, 45)))
                    var bound: BoundOTP?
                    var lastRefusal: RefusalReason = .staleCode

                    while Date() < deadline && bound == nil {
                        try await otpBroker.checkNotCancelled(sessionID)
                        let candidates = await source.pollCandidates(
                            afterRowID: baseline.rowID,
                            notBefore: startedAt,
                            senderDomains: capability.otpSenderDomains,
                            brandKeywords: capability.otpBrandKeywords,
                            salt: salt,
                            expectedAccountFallback: rawAcct
                        )
                        for cand in candidates {
                            knownSecrets.append(cand.code)
                            do {
                                bound = try await otpBroker.evaluateCandidate(cand, for: sessionID, now: Date())
                                break
                            } catch let r as RefusalReason {
                                lastRefusal = r
                                if r == .cancelled || r == .competingRequest { throw r }
                            }
                        }
                        if bound == nil {
                            try? await Task.sleep(nanoseconds: 2_000_000_000)
                        }
                    }

                    guard let verifiedOTP = bound else { throw lastRefusal }
                    knownSecrets.append(verifiedOTP.code)
                    if isSessionCancelled(sessionID) { throw RefusalReason.cancelled }
                    try await otpBroker.checkNotCancelled(sessionID)

                    // Arm single-submission BEFORE typing so auto-submit OTP fields cannot race cancellation or replay checks.
                    noteStage(sessionID, .codeSubmitted); let armed = try await otpBroker.armSubmission(
                        boundOTP: verifiedOTP,
                        fieldFingerprint: "browser:\(capability.id):\(tab.identifier):otp",
                        now: Date()
                    )
                    armedCommitment = (armed.messageCommitment, armed.codeCommitment)
                    _ = try await driver.fillField(observation: obs, roleHint: "code", value: verifiedOTP.code)
                    // Wait briefly for auto-submit OTP inputs (e.g. Vercel); click Verify/Continue only if still on OTP screen.
                    try? await Task.sleep(nanoseconds: 2_500_000_000)
                    let postObs = await enrichDetectedAccount(await driver.observeTrackedSurface(tab))
                    let postDecision = ChallengeClassifier.classify(
                        observation: postObs, capability: capability, grantLedger: ledger,
                        expectedAccountCommitment: expectedCommitment, intent: req.intent
                    )
                    if postDecision.challengeKind == .emailOTP || postDecision.challengeKind == .smsIMessageOTP {
                        try? await driver.clickButton(observation: postObs, labelKeywords: ["verify", "sign in", "continue", "submit", "log in"])
                        try? await Task.sleep(nanoseconds: 4_000_000_000)
                    } else {
                        try? await Task.sleep(nanoseconds: 2_000_000_000)
                    }
                    await otpBroker.finish(sessionID)
                    continue
                } catch let reason as RefusalReason {
                    await otpBroker.finish(sessionID)
                    activeTrackedSurfaces.removeValue(forKey: sessionID)
                    await cleanupSurfaces([tab])
                    deletePendingState(sessionID: sessionID)
                    return await finalizeFailure(
                        sessionID: sessionID, receiptID: receiptID, req: req, capability: capability,
                        grantClassification: decision.grantClassification, challenges: challengesObserved,
                        reason: reason, otpChannel: channel, cleanedUp: [tab.identifier],
                        startedAt: startedAt, knownSecrets: knownSecrets
                    )
                } catch {
                    await otpBroker.finish(sessionID)
                    activeTrackedSurfaces.removeValue(forKey: sessionID)
                    await cleanupSurfaces([tab])
                    deletePendingState(sessionID: sessionID)
                    return await finalizeFailure(
                        sessionID: sessionID, receiptID: receiptID, req: req, capability: capability,
                        grantClassification: decision.grantClassification, challenges: challengesObserved,
                        reason: .readbackFailed, otpChannel: channel, cleanedUp: [tab.identifier],
                        startedAt: startedAt, knownSecrets: knownSecrets
                    )
                }
            }

            try? await Task.sleep(nanoseconds: 2_000_000_000)
        }

        let finalObs = await driver.observeTrackedSurface(tab)
        let retainForReadback = armedCommitment != nil || (sessionTraces[sessionID]?.effect ?? false)
        if !retainForReadback {
            activeTrackedSurfaces.removeValue(forKey: sessionID)
            await cleanupSurfaces([tab])
        }
        deletePendingState(sessionID: sessionID)
        let failReadback = ReadbackProof(
            verified: false,
            surface: "browser_surface_observation",
            statusSummary: "Did not reach verified authenticated state",
            measuredAt: PorterDateFormat.iso8601(Date()),
            metadata: [
                "url_path": PorterRedactor.redact(finalObs.urlPath ?? ""),
                "window_title": PorterRedactor.redact(finalObs.windowTitle),
                "email_submitted": emailSubmitted ? "true" : "false",
                "element_count": "\(finalObs.elements.count)",
                "page_excerpt": PorterRedactor.redact(String(finalObs.pageText.replacingOccurrences(of: "\n", with: " ").prefix(220))),
            ]
        )
        return await finalizeFailure(
            sessionID: sessionID, receiptID: receiptID, req: req, capability: capability,
            grantClassification: .routineVerification, challenges: challengesObserved,
            reason: .readbackFailed, otpChannel: otpChannelUsed,
            messageCommitment: armedCommitment?.msg, codeCommitment: armedCommitment?.code,
            singleSubmissionArmed: armedCommitment != nil, readback: failReadback,
            cleanedUp: retainForReadback ? [] : [tab.identifier], startedAt: startedAt, knownSecrets: knownSecrets,
            retainedSurfaces: retainForReadback ? [tab] : []
        )
    }

    // MARK: - 2D. Generic Web Capability Flow (Explicit Origin/Account Contract + Adapters)

    struct BoundWebAccount: Sendable {
        var alias: String
        var kind: String
        var rawIdentifier: String
        var commitment: String
        var mask: String
        var roleHint: String
    }

    func resolveBoundWebAccount(
        alias: String?,
        contract: WebAuthContract
    ) async -> Result<BoundWebAccount?, RefusalReason> {
        let trimmedAlias = alias?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if trimmedAlias.isEmpty {
            if contract.accountContract.bindingMode == .explicitAliasRequired {
                return .failure(.accountBindingRequired)
            }
            return .success(nil)
        }
        guard let rawSecret = await vault.resolveAccountSecret(alias: trimmedAlias) else {
            return .failure(.accountBindingRequired)
        }
        let cleanedRaw = rawSecret.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanedRaw.isEmpty else {
            return .failure(.accountBindingRequired)
        }
        let meta = await vault.resolveEnrolledAccountMetadata(alias: trimmedAlias)
        let kind = (meta?.kind ?? PorterVault.inferIdentifierKind(cleanedRaw)).lowercased()
        guard contract.accountContract.accepts(kind: kind) else {
            return .failure(.accountBindingRequired)
        }
        let salt = await vault.salt
        let canonical = WebIdentifierReadbackVerifier.canonicalizeIdentifier(cleanedRaw, kind: kind)
        let commitment = PorterRedactor.commitment(namespace: "acct", salt: salt, secret: canonical)
        let mask = meta?.mask ?? PorterRedactor.maskAccount(cleanedRaw)
        let roleHint: String
        switch kind {
        case "email": roleHint = "email"
        case "phone": roleHint = "phone"
        default: roleHint = "handle"
        }
        return .success(BoundWebAccount(
            alias: trimmedAlias,
            kind: kind,
            rawIdentifier: cleanedRaw,
            commitment: commitment,
            mask: mask,
            roleHint: roleHint
        ))
    }

    func runGenericWebCapabilityFlow(
        sessionID: String,
        receiptID: String,
        req: AuthenticateRequest,
        capability: ProviderCapability,
        contract: WebAuthContract,
        expectedCommitment: String?,
        startedAt: Date
    ) async -> ScopedAuthResult {
        guard contract.isValid(),
              let adapter = resolveWebAdapter(for: capability),
              let entryURL = adapter.resolveEntryURL(for: req.destination),
              contract.isOriginAllowed(ProviderCapability.normalizeOrigin(entryURL)) else {
            return await finalizeFailure(
                sessionID: sessionID,
                receiptID: receiptID,
                req: req,
                capability: capability,
                grantClassification: .routineVerification,
                challenges: [],
                reason: .untrustedOrigin,
                startedAt: startedAt
            )
        }

        let boundAccount: BoundWebAccount?
        switch await resolveBoundWebAccount(alias: req.accountAlias, contract: contract) {
        case .success(let resolved):
            boundAccount = resolved
        case .failure(let reason):
            return await finalizeFailure(
                sessionID: sessionID,
                receiptID: receiptID,
                req: req,
                capability: capability,
                grantClassification: .routineVerification,
                challenges: [],
                reason: reason,
                startedAt: startedAt
            )
        }

        // A retarget between the reservation and account preparation must not change
        // which account the caller requested. No browser side effect has happened yet.
        if req.accountAlias != nil, boundAccount?.commitment != expectedCommitment {
            return await finalizeFailure(
                sessionID: sessionID,
                receiptID: receiptID,
                req: req,
                capability: capability,
                grantClassification: .routineVerification,
                challenges: [],
                reason: .accountMismatch,
                startedAt: startedAt
            )
        }
        var knownSecrets: [String] = []
        if let raw = boundAccount?.rawIdentifier {
            knownSecrets.append(raw)
        }

        if isSessionCancelled(sessionID) {
            return await finalizeFailure(
                sessionID: sessionID,
                receiptID: receiptID,
                req: req,
                capability: capability,
                grantClassification: .routineVerification,
                challenges: [],
                reason: .cancelled,
                startedAt: startedAt,
                knownSecrets: knownSecrets
            )
        }

        guard let driver = surfaceDriver else {
            return await finalizeFailure(
                sessionID: sessionID,
                receiptID: receiptID,
                req: req,
                capability: capability,
                grantClassification: .routineVerification,
                challenges: [],
                reason: .missingCapabilityOrSource,
                startedAt: startedAt,
                knownSecrets: knownSecrets
            )
        }

        let useIncognito = contract.isolationMode != .trackedBrowserTab
        let tab: TrackedSurface
        do {
            tab = try await openTaskOwnedTab(driver, url: entryURL, incognito: useIncognito, sessionID: sessionID)
        } catch let reason as RefusalReason {
            return await finalizeFailure(
                sessionID: sessionID,
                receiptID: receiptID,
                req: req,
                capability: capability,
                grantClassification: .routineVerification,
                challenges: [],
                reason: reason,
                startedAt: startedAt,
                knownSecrets: knownSecrets
            )
        } catch {
            return await finalizeFailure(
                sessionID: sessionID,
                receiptID: receiptID,
                req: req,
                capability: capability,
                grantClassification: .routineVerification,
                challenges: [],
                reason: .missingCapabilityOrSource,
                startedAt: startedAt,
                knownSecrets: knownSecrets
            )
        }

        activeTrackedSurfaces[sessionID] = [tab]
        if isSessionCancelled(sessionID) {
            activeTrackedSurfaces.removeValue(forKey: sessionID)
            await cleanupSurfaces([tab])
            return await finalizeFailure(
                sessionID: sessionID,
                receiptID: receiptID,
                req: req,
                capability: capability,
                grantClassification: .routineVerification,
                challenges: [],
                reason: .cancelled,
                cleanedUp: [tab.identifier],
                startedAt: startedAt,
                knownSecrets: knownSecrets
            )
        }

        await sleepIfLive(nanoseconds: 3_500_000_000)
        return await driveGenericWebSession(
            sessionID: sessionID,
            receiptID: receiptID,
            req: req,
            capability: capability,
            contract: contract,
            adapter: adapter,
            tab: tab,
            boundAccount: boundAccount,
            startedAt: startedAt,
            preCapturedEmailBaseline: nil,
            preCapturedMsgBaseline: nil,
            challengesObserved: [],
            initialIdentifierSubmissionArmed: false,
            initialIdentifierReadbackVerified: false,
            initialObservation: nil
        )
    }

    func cleanupAndFinishGenericSurface(sessionID: String, tab: TrackedSurface) async {
        activeTrackedSurfaces.removeValue(forKey: sessionID)
        await cleanupSurfaces([tab])
        deletePendingState(sessionID: sessionID)
    }

    func driveGenericWebSession(
        sessionID: String,
        receiptID: String,
        req: AuthenticateRequest,
        capability: ProviderCapability,
        contract: WebAuthContract,
        adapter: any WebAuthAdapter,
        tab: TrackedSurface,
        boundAccount: BoundWebAccount?,
        startedAt: Date,
        preCapturedEmailBaseline: (rowID: Int64?, messageIDs: Set<String>)?,
        preCapturedMsgBaseline: (rowID: Int64?, messageIDs: Set<String>)?,
        challengesObserved initialChallenges: [ChallengeKind],
        initialIdentifierSubmissionArmed: Bool,
        initialIdentifierReadbackVerified: Bool,
        initialObservation: SurfaceObservation?
    ) async -> ScopedAuthResult {
        guard let driver = surfaceDriver else {
            return await finalizeFailure(
                sessionID: sessionID,
                receiptID: receiptID,
                req: req,
                capability: capability,
                grantClassification: .routineVerification,
                challenges: initialChallenges,
                reason: .missingCapabilityOrSource,
                startedAt: startedAt
            )
        }

        activeTrackedSurfaces[sessionID] = [tab]
        var challengesObserved = initialChallenges
        var knownSecrets: [String] = []
        if let raw = boundAccount?.rawIdentifier {
            knownSecrets.append(raw)
        }
        var preTriggerEmailBaseline = preCapturedEmailBaseline
        var preTriggerMsgBaseline = preCapturedMsgBaseline
        var identifierSubmissionArmed = initialIdentifierSubmissionArmed
        var identifierReadbackVerified = initialIdentifierReadbackVerified
        var identifierPostSubmitGraceUsed = false
        var lastIdentifierReadback: IdentifierSubmissionReadback?
        var passwordAutoSubmitted = false
        var otpChannelUsed: OTPChannel?
        var armedOTPCommitment: (msg: String, code: String)?
        var lastAuthReadbackFailureSummary: String?
        var pendingInitialObs = initialObservation
        let salt = await vault.salt

        for _ in 0..<10 {
            if isSessionCancelled(sessionID) {
                await cleanupAndFinishGenericSurface(sessionID: sessionID, tab: tab)
                return await finalizeFailure(
                    sessionID: sessionID,
                    receiptID: receiptID,
                    req: req,
                    capability: capability,
                    grantClassification: .routineVerification,
                    challenges: challengesObserved,
                    reason: .cancelled,
                    otpChannel: otpChannelUsed,
                    messageCommitment: armedOTPCommitment?.msg,
                    codeCommitment: armedOTPCommitment?.code,
                    singleSubmissionArmed: identifierSubmissionArmed || armedOTPCommitment != nil,
                    cleanedUp: [tab.identifier],
                    startedAt: startedAt,
                    knownSecrets: knownSecrets
                )
            }

            var obs: SurfaceObservation
            if let preObs = pendingInitialObs {
                obs = preObs
                pendingInitialObs = nil
            } else {
                obs = await enrichDetectedAccount(await driver.observeTrackedSurface(tab))
            }

            // 1. Exact canonical allowlisted origin gate (fail closed on missing or non-allowlisted origin).
            guard let rawOrigin = obs.urlOrigin, !rawOrigin.isEmpty, contract.isOriginAllowed(rawOrigin) else {
                await cleanupAndFinishGenericSurface(sessionID: sessionID, tab: tab)
                return await finalizeFailure(
                    sessionID: sessionID,
                    receiptID: receiptID,
                    req: req,
                    capability: capability,
                    grantClassification: .routineVerification,
                    challenges: challengesObserved,
                    reason: .untrustedOrigin,
                    otpChannel: otpChannelUsed,
                    messageCommitment: armedOTPCommitment?.msg,
                    codeCommitment: armedOTPCommitment?.code,
                    singleSubmissionArmed: identifierSubmissionArmed || armedOTPCommitment != nil,
                    cleanedUp: [tab.identifier],
                    startedAt: startedAt,
                    knownSecrets: knownSecrets
                )
            }

            // 2. Hard account binding gate (never switch accounts silently).
            let observedAccount = adapter.extractNonInputAccountReadback(from: obs, salt: salt)
            // Generic surfaces must not inherit broad page-email inference from the legacy adapters.
            // Use the same authoritative proof for both classification and final readback.
            obs.detectedAccountCommitment = observedAccount.commitment
            obs.detectedAccountMask = observedAccount.mask
            obs.detectedAccountRaw = nil
            let accountMismatch = (boundAccount?.commitment).map { expected in
                guard let detected = observedAccount.commitment else { return false }
                return !expected.isEmpty && !detected.isEmpty && detected != expected
            } ?? false
            if observedAccount.ambiguous || accountMismatch {
                await cleanupAndFinishGenericSurface(sessionID: sessionID, tab: tab)
                return await finalizeFailure(
                    sessionID: sessionID,
                    receiptID: receiptID,
                    req: req,
                    capability: capability,
                    grantClassification: .routineVerification,
                    challenges: challengesObserved,
                    reason: .accountMismatch,
                    otpChannel: otpChannelUsed,
                    messageCommitment: armedOTPCommitment?.msg,
                    codeCommitment: armedOTPCommitment?.code,
                    singleSubmissionArmed: identifierSubmissionArmed || armedOTPCommitment != nil,
                    cleanedUp: [tab.identifier],
                    startedAt: startedAt,
                    knownSecrets: knownSecrets
                )
            }

            let ledger = await vault.grantLedger()
            let baseDecision = ChallengeClassifier.classify(
                observation: obs,
                capability: capability,
                grantLedger: ledger,
                expectedAccountCommitment: boundAccount?.commitment,
                intent: req.intent
            )
            let decision = adapter.refineChallengeDecision(
                observation: obs,
                baseDecision: baseDecision,
                intent: req.intent
            )
            if !challengesObserved.contains(decision.challengeKind) {
                challengesObserved.append(decision.challengeKind)
            }

            // 3. Hard refusal decisions fail closed immediately with cleanup.
            if decision.authState == .failed, let reason = decision.refusalReason {
                await cleanupAndFinishGenericSurface(sessionID: sessionID, tab: tab)
                return await finalizeFailure(
                    sessionID: sessionID,
                    receiptID: receiptID,
                    req: req,
                    capability: capability,
                    grantClassification: decision.grantClassification,
                    challenges: challengesObserved,
                    reason: reason,
                    otpChannel: otpChannelUsed,
                    messageCommitment: armedOTPCommitment?.msg,
                    codeCommitment: armedOTPCommitment?.code,
                    singleSubmissionArmed: identifierSubmissionArmed || armedOTPCommitment != nil,
                    cleanedUp: [tab.identifier],
                    startedAt: startedAt,
                    knownSecrets: knownSecrets
                )
            }

            // 4. Deterministic non-secret readback of authenticated origin + bound account BEFORE success.
            let isNonChallengeState = decision.authState == .authenticated
                || (decision.authState == .verifying && contract.isAuthenticatedOrigin(rawOrigin))
            if isNonChallengeState {
                let authRB = adapter.verifyAuthenticatedReadback(
                    observation: obs,
                    expectedAccountCommitment: boundAccount?.commitment,
                    salt: salt
                )
                if let refusal = authRB.refusalReason {
                    await cleanupAndFinishGenericSurface(sessionID: sessionID, tab: tab)
                    return await finalizeFailure(
                        sessionID: sessionID,
                        receiptID: receiptID,
                        req: req,
                        capability: capability,
                        grantClassification: decision.grantClassification,
                        challenges: challengesObserved,
                        reason: refusal,
                        otpChannel: otpChannelUsed,
                        messageCommitment: armedOTPCommitment?.msg,
                        codeCommitment: armedOTPCommitment?.code,
                        singleSubmissionArmed: identifierSubmissionArmed || armedOTPCommitment != nil,
                        cleanedUp: [tab.identifier],
                        startedAt: startedAt,
                        knownSecrets: knownSecrets
                    )
                }
                if authRB.verified,
                   contract.isAuthenticatedOrigin(authRB.origin),
                   (!contract.accountContract.requireAuthenticatedAccountReadback || authRB.accountVerified) {
                    var meta = authRB.metadata
                    if let idRB = lastIdentifierReadback {
                        for (k, v) in idRB.toRedactedMetadata() { meta[k] = v }
                    } else if identifierReadbackVerified {
                        meta["identifier_readback_verified"] = "true"
                    }
                    let readback = ReadbackProof(
                        verified: true,
                        surface: "web_adapter_readback",
                        statusSummary: PorterRedactor.redact(authRB.summary),
                        measuredAt: PorterDateFormat.iso8601(Date()),
                        metadata: meta
                    )
                    await cleanupAndFinishGenericSurface(sessionID: sessionID, tab: tab)
                    return await finalizeAuthenticated(
                        sessionID: sessionID,
                        receiptID: receiptID,
                        req: req,
                        capability: capability,
                        challengeKind: otpChannelUsed == .messages ? .smsIMessageOTP : (otpChannelUsed == .email ? .emailOTP : .existingSession),
                        grantClassification: decision.grantClassification,
                        challenges: challengesObserved,
                        otpChannel: otpChannelUsed,
                        messageCommitment: armedOTPCommitment?.msg,
                        codeCommitment: armedOTPCommitment?.code,
                        singleSubmissionArmed: identifierSubmissionArmed || armedOTPCommitment != nil,
                        readback: readback,
                        cleanedUp: [tab.identifier],
                        startedAt: startedAt,
                        knownSecrets: knownSecrets
                    )
                } else if decision.authState == .authenticated {
                    lastAuthReadbackFailureSummary = authRB.summary
                    if !isLiveSurfaceDriver {
                        // In deterministic non-live flows, do not spin indefinitely when authenticated origin lacks required account readback.
                        break
                    }
                }
            }

            // 5. Owner-presence challenges stop cleanly for the owner (preserving tracked tab for scoped resume).
            let mustPauseForOwner = decision.authState == .humanRequired
                || decision.challengeKind == .mfaOwnerPresence
                || (contract.requireOwnerForAllPasskeys && decision.challengeKind == .passkeyUserPresence)
            if mustPauseForOwner {
                if let es = emailSource, preTriggerEmailBaseline == nil { preTriggerEmailBaseline = await es.captureBaseline() }
                if let ms = messagesSource, preTriggerMsgBaseline == nil { preTriggerMsgBaseline = await ms.captureBaseline() }
                let pauseDecision: ClassificationDecision
                if decision.authState == .humanRequired {
                    pauseDecision = decision
                } else {
                    pauseDecision = ClassificationDecision(
                        authState: .humanRequired,
                        challengeKind: decision.challengeKind,
                        grantClassification: decision.grantClassification,
                        refusalReason: decision.challengeKind == .passkeyUserPresence ? .passkeyRequiresHuman : .ownerPresenceRequired,
                        preparedHumanStep: "Owner presence is required to complete verification for \(capability.displayName) in \(obs.appName) (\(PorterRedactor.redact(obs.windowTitle))); Porter will resume automatically."
                    )
                }
                return await pauseForHumanApproval(
                    sessionID: sessionID,
                    receiptID: receiptID,
                    req: req,
                    capability: capability,
                    spec: nil,
                    obs: obs,
                    decision: pauseDecision,
                    tracked: [tab],
                    challenges: challengesObserved,
                    accountCommitment: boundAccount?.commitment,
                    interval: 3,
                    startedAt: startedAt,
                    knownSecrets: knownSecrets,
                    preTriggerEmailMessageIDs: Array(preTriggerEmailBaseline?.messageIDs ?? []),
                    preTriggerMessagesRowID: preTriggerMsgBaseline?.rowID,
                    identifierSubmissionArmed: identifierSubmissionArmed,
                    identifierReadbackVerified: identifierReadbackVerified
                )
            }

            let lowPage = (obs.windowTitle + " " + obs.pageText).lowercased()
            let lowPath = (obs.urlPath ?? "").lowercased()

            // 6. Account chooser: select ONLY the bound enrolled account, never guess.
            if lowPath.contains("accountchooser") || lowPage.contains("choose an account") {
                guard let bound = boundAccount else {
                    await cleanupAndFinishGenericSurface(sessionID: sessionID, tab: tab)
                    return await finalizeFailure(
                        sessionID: sessionID,
                        receiptID: receiptID,
                        req: req,
                        capability: capability,
                        grantClassification: decision.grantClassification,
                        challenges: challengesObserved,
                        reason: .accountBindingRequired,
                        cleanedUp: [tab.identifier],
                        startedAt: startedAt,
                        knownSecrets: knownSecrets
                    )
                }
                let targetLower = bound.rawIdentifier.lowercased()
                if obs.elements.contains(where: { $0.label.lowercased().contains(targetLower) }) {
                    try? await driver.clickButton(observation: obs, labelKeywords: [bound.rawIdentifier])
                    await sleepIfLive(nanoseconds: 2_500_000_000)
                    continue
                } else {
                    await cleanupAndFinishGenericSurface(sessionID: sessionID, tab: tab)
                    return await finalizeFailure(
                        sessionID: sessionID,
                        receiptID: receiptID,
                        req: req,
                        capability: capability,
                        grantClassification: decision.grantClassification,
                        challenges: challengesObserved,
                        reason: .accountMismatch,
                        cleanedUp: [tab.identifier],
                        startedAt: startedAt,
                        knownSecrets: knownSecrets
                    )
                }
            }

            // 7. Interactive landing trigger (non-social email entry only; never click third-party OAuth triggers).
            if decision.challengeKind == .otherInteractive && !identifierSubmissionArmed {
                let socialKeywords = ["google", "github", "apple", "metamask", "discord", "microsoft", "facebook"]
                let nonSocialTrigger = obs.elements.first { el in
                    guard (el.role == "AXButton" || el.role == "AXLink") && el.enabled else { return false }
                    let lbl = el.label.lowercased()
                    guard !socialKeywords.contains(where: { lbl.contains($0) }) else { return false }
                    return adapter.emailEntryTriggerKeywords.contains(where: { lbl.contains($0.lowercased()) })
                }
                if let trigger = nonSocialTrigger {
                    try? await driver.clickButton(observation: obs, labelKeywords: [trigger.label])
                    await sleepIfLive(nanoseconds: 2_000_000_000)
                    continue
                }
            }

            // 8. Password / Identifier step with mandatory deterministic pre-submit readback & duplicate suppression.
            if decision.challengeKind == .passwordKeychain {
                let passwordField = obs.elements.first {
                    $0.role == "AXSecureTextField"
                        || $0.inputType?.lowercased() == "password"
                        || ($0.role == "AXTextField" && $0.label.lowercased().contains("password"))
                }
                if let pw = passwordField {
                    // Never inject arbitrary passwords. Only submit when OS/browser autofill ALREADY populated the field
                    // and the contract explicitly allows `.osPasswordAutofill`.
                    if let val = pw.value, !val.isEmpty,
                       contract.supportedMethods.contains(.osPasswordAutofill),
                       !passwordAutoSubmitted {
                        if let bound = boundAccount, contract.accountContract.requireIdentifierReadbackBeforeSubmit {
                            let hasVisibleIdentifierInput = obs.elements.contains { el in
                                (el.role == "AXTextField" || el.role == "AXTextArea")
                                    && el.role != "AXSecureTextField"
                                    && el.inputType?.lowercased() != "password"
                                    && !el.label.lowercased().contains("password")
                                    && !el.label.lowercased().contains("address and search")
                                    && !el.label.lowercased().contains("search or type")
                            }
                            if hasVisibleIdentifierInput {
                                let obsVal = await driver.readIdentifierFieldValue(
                                    observation: obs, roleHint: bound.roleHint, fieldFingerprint: nil
                                )
                                let idRB = WebIdentifierReadbackVerifier.verify(
                                    observedRawValue: obsVal,
                                    expectedRawIdentifier: bound.rawIdentifier,
                                    identifierKind: bound.kind,
                                    expectedAccountCommitment: bound.commitment,
                                    origin: ProviderCapability.normalizeOrigin(rawOrigin),
                                    fieldFingerprint: "pre_password_autofill",
                                    salt: salt
                                )
                                guard idRB.verified else {
                                    let failProof = ReadbackProof(
                                        verified: false,
                                        surface: "identifier_pre_submit_readback",
                                        statusSummary: "Bound identifier readback mismatch alongside password autofill; submission aborted",
                                        measuredAt: idRB.verifiedAt,
                                        metadata: idRB.toRedactedMetadata()
                                    )
                                    await cleanupAndFinishGenericSurface(sessionID: sessionID, tab: tab)
                                    return await finalizeFailure(
                                        sessionID: sessionID,
                                        receiptID: receiptID,
                                        req: req,
                                        capability: capability,
                                        grantClassification: decision.grantClassification,
                                        challenges: challengesObserved,
                                        reason: .identifierReadbackMismatch,
                                        readback: failProof,
                                        cleanedUp: [tab.identifier],
                                        startedAt: startedAt,
                                        knownSecrets: knownSecrets
                                    )
                                }
                                lastIdentifierReadback = idRB
                                identifierReadbackVerified = true
                            } else {
                                // Two-step password screen with no visible identifier input: require non-input
                                // bound-account commitment proof (note: enrichDetectedAccount scrubs detectedAccountRaw)
                                // or prior step-1 verified readback with no conflicting visible account.
                                let nonInput = adapter.extractNonInputAccountReadback(
                                    from: obs,
                                    salt: salt,
                                    expectedCommitment: bound.commitment
                                )
                                if let detectedCommit = nonInput.commitment, detectedCommit != bound.commitment {
                                    await cleanupAndFinishGenericSurface(sessionID: sessionID, tab: tab)
                                    return await finalizeFailure(
                                        sessionID: sessionID,
                                        receiptID: receiptID,
                                        req: req,
                                        capability: capability,
                                        grantClassification: decision.grantClassification,
                                        challenges: challengesObserved,
                                        reason: .accountMismatch,
                                        cleanedUp: [tab.identifier],
                                        startedAt: startedAt,
                                        knownSecrets: knownSecrets
                                    )
                                }
                                let nonInputMatched = nonInput.commitment == bound.commitment
                                guard nonInputMatched || identifierReadbackVerified else {
                                    let failProof = ReadbackProof(
                                        verified: false,
                                        surface: "identifier_pre_submit_readback",
                                        statusSummary: "Bound identifier readback missing alongside password autofill; submission aborted",
                                        measuredAt: PorterDateFormat.iso8601(Date()),
                                        metadata: [
                                            "identifier_readback_verified": "false",
                                            "identifier_origin": ProviderCapability.normalizeOrigin(rawOrigin),
                                            "identifier_expected_commitment": bound.commitment,
                                            "identifier_account_mask": bound.mask,
                                        ]
                                    )
                                    await cleanupAndFinishGenericSurface(sessionID: sessionID, tab: tab)
                                    return await finalizeFailure(
                                        sessionID: sessionID,
                                        receiptID: receiptID,
                                        req: req,
                                        capability: capability,
                                        grantClassification: decision.grantClassification,
                                        challenges: challengesObserved,
                                        reason: .identifierReadbackMismatch,
                                        readback: failProof,
                                        cleanedUp: [tab.identifier],
                                        startedAt: startedAt,
                                        knownSecrets: knownSecrets
                                    )
                                }
                                if nonInputMatched {
                                    identifierReadbackVerified = true
                                }
                            }
                        }
                        if let es = emailSource { preTriggerEmailBaseline = await es.captureBaseline() }
                        if let ms = messagesSource { preTriggerMsgBaseline = await ms.captureBaseline() }
                        if isSessionCancelled(sessionID) { continue }
                        do {
                            noteStage(sessionID, .credentialSubmitted); try await driver.clickButton(observation: obs, labelKeywords: adapter.identifierSubmitButtonKeywords)
                            passwordAutoSubmitted = true
                            await sleepIfLive(nanoseconds: 3_500_000_000)
                            continue
                        } catch {
                            // Fall through to owner-presence pause below.
                        }
                    }

                    // Empty password field or unsupported autofill -> pause cleanly for owner presence.
                    if let es = emailSource, preTriggerEmailBaseline == nil { preTriggerEmailBaseline = await es.captureBaseline() }
                    if let ms = messagesSource, preTriggerMsgBaseline == nil { preTriggerMsgBaseline = await ms.captureBaseline() }
                    let humanDecision = ClassificationDecision(
                        authState: .humanRequired,
                        challengeKind: .passwordKeychain,
                        grantClassification: decision.grantClassification,
                        refusalReason: .ownerPresenceRequired,
                        preparedHumanStep: "Complete password sign-in or OS Passwords autofill for \(capability.displayName) in the prepared \(obs.appName) tab; Porter does not inject plaintext passwords and will resume automatically."
                    )
                    return await pauseForHumanApproval(
                        sessionID: sessionID,
                        receiptID: receiptID,
                        req: req,
                        capability: capability,
                        spec: nil,
                        obs: obs,
                        decision: humanDecision,
                        tracked: [tab],
                        challenges: challengesObserved,
                        accountCommitment: boundAccount?.commitment,
                        interval: 3,
                        startedAt: startedAt,
                        knownSecrets: knownSecrets,
                        preTriggerEmailMessageIDs: Array(preTriggerEmailBaseline?.messageIDs ?? []),
                        preTriggerMessagesRowID: preTriggerMsgBaseline?.rowID,
                        identifierSubmissionArmed: identifierSubmissionArmed,
                        identifierReadbackVerified: identifierReadbackVerified
                    )
                }

                // Identifier-first entry (e.g. OpenRouter email input).
                if identifierSubmissionArmed {
                    // Duplicate submission suppression: never submit the identifier a second time in the same session.
                    if isLiveSurfaceDriver && !identifierPostSubmitGraceUsed {
                        identifierPostSubmitGraceUsed = true
                        await sleepIfLive(nanoseconds: 2_500_000_000)
                        continue
                    }
                    await cleanupAndFinishGenericSurface(sessionID: sessionID, tab: tab)
                    return await finalizeFailure(
                        sessionID: sessionID,
                        receiptID: receiptID,
                        req: req,
                        capability: capability,
                        grantClassification: decision.grantClassification,
                        challenges: challengesObserved,
                        reason: .duplicateSubmission,
                        singleSubmissionArmed: true,
                        cleanedUp: [tab.identifier],
                        startedAt: startedAt,
                        knownSecrets: knownSecrets
                    )
                }

                guard let bound = boundAccount else {
                    await cleanupAndFinishGenericSurface(sessionID: sessionID, tab: tab)
                    return await finalizeFailure(
                        sessionID: sessionID,
                        receiptID: receiptID,
                        req: req,
                        capability: capability,
                        grantClassification: decision.grantClassification,
                        challenges: challengesObserved,
                        reason: .accountBindingRequired,
                        cleanedUp: [tab.identifier],
                        startedAt: startedAt,
                        knownSecrets: knownSecrets
                    )
                }

                if isSessionCancelled(sessionID) { continue }
                if let es = emailSource { preTriggerEmailBaseline = await es.captureBaseline() }
                if let ms = messagesSource { preTriggerMsgBaseline = await ms.captureBaseline() }

                do {
                    let fieldFP = try await driver.fillField(observation: obs, roleHint: bound.roleHint, value: bound.rawIdentifier)
                    await sleepIfLive(nanoseconds: 500_000_000)
                    if isSessionCancelled(sessionID) { continue }

                    // Re-observe live surface and re-verify canonical origin + complete identifier BEFORE any submission!
                    let postFillObs = await enrichDetectedAccount(await driver.observeTrackedSurface(tab))
                    guard let postOrigin = postFillObs.urlOrigin, !postOrigin.isEmpty, contract.isOriginAllowed(postOrigin) else {
                        await cleanupAndFinishGenericSurface(sessionID: sessionID, tab: tab)
                        return await finalizeFailure(
                            sessionID: sessionID,
                            receiptID: receiptID,
                            req: req,
                            capability: capability,
                            grantClassification: decision.grantClassification,
                            challenges: challengesObserved,
                            reason: .untrustedOrigin,
                            cleanedUp: [tab.identifier],
                            startedAt: startedAt,
                            knownSecrets: knownSecrets
                        )
                    }

                    if contract.accountContract.requireIdentifierReadbackBeforeSubmit {
                        let observedFieldVal = await driver.readIdentifierFieldValue(
                            observation: postFillObs,
                            roleHint: bound.roleHint,
                            fieldFingerprint: fieldFP
                        )
                        let idRB = WebIdentifierReadbackVerifier.verify(
                            observedRawValue: observedFieldVal,
                            expectedRawIdentifier: bound.rawIdentifier,
                            identifierKind: bound.kind,
                            expectedAccountCommitment: bound.commitment,
                            origin: ProviderCapability.normalizeOrigin(postOrigin),
                            fieldFingerprint: fieldFP,
                            salt: salt
                        )
                        guard idRB.verified else {
                            let failProof = ReadbackProof(
                                verified: false,
                                surface: "identifier_pre_submit_readback",
                                statusSummary: "Pre-submit identifier readback failed to match complete bound identifier; submission aborted",
                                measuredAt: idRB.verifiedAt,
                                metadata: idRB.toRedactedMetadata()
                            )
                            await cleanupAndFinishGenericSurface(sessionID: sessionID, tab: tab)
                            return await finalizeFailure(
                                sessionID: sessionID,
                                receiptID: receiptID,
                                req: req,
                                capability: capability,
                                grantClassification: decision.grantClassification,
                                challenges: challengesObserved,
                                reason: .identifierReadbackMismatch,
                                readback: failProof,
                                cleanedUp: [tab.identifier],
                                startedAt: startedAt,
                                knownSecrets: knownSecrets
                            )
                        }
                        lastIdentifierReadback = idRB
                        identifierReadbackVerified = true
                    }

                    if isSessionCancelled(sessionID) { continue }
                    // Arm single identifier submission strictly BEFORE clicking Submit.
                    identifierSubmissionArmed = true
                    noteStage(sessionID, .identifierSubmitted); try await driver.clickButton(observation: postFillObs, labelKeywords: adapter.identifierSubmitButtonKeywords)
                    await sleepIfLive(nanoseconds: 4_000_000_000)
                    continue
                } catch let reason as RefusalReason {
                    await cleanupAndFinishGenericSurface(sessionID: sessionID, tab: tab)
                    return await finalizeFailure(
                        sessionID: sessionID,
                        receiptID: receiptID,
                        req: req,
                        capability: capability,
                        grantClassification: decision.grantClassification,
                        challenges: challengesObserved,
                        reason: reason,
                        singleSubmissionArmed: identifierSubmissionArmed,
                        cleanedUp: [tab.identifier],
                        startedAt: startedAt,
                        knownSecrets: knownSecrets
                    )
                } catch {
                    await cleanupAndFinishGenericSurface(sessionID: sessionID, tab: tab)
                    return await finalizeFailure(
                        sessionID: sessionID,
                        receiptID: receiptID,
                        req: req,
                        capability: capability,
                        grantClassification: decision.grantClassification,
                        challenges: challengesObserved,
                        reason: .readbackFailed,
                        singleSubmissionArmed: identifierSubmissionArmed,
                        cleanedUp: [tab.identifier],
                        startedAt: startedAt,
                        knownSecrets: knownSecrets
                    )
                }
            }

            // 9. Routine OTP challenge (strictly gated by contract.supportedMethods + OTPBroker).
            if (decision.challengeKind == .emailOTP || decision.challengeKind == .smsIMessageOTP) && armedOTPCommitment == nil {
                let channel: OTPChannel = decision.challengeKind == .emailOTP ? .email : .messages
                guard contract.supportsOTPChannel(channel) else {
                    let humanDecision = ClassificationDecision(
                        authState: .humanRequired,
                        challengeKind: decision.challengeKind,
                        grantClassification: decision.grantClassification,
                        refusalReason: .ownerPresenceRequired,
                        preparedHumanStep: "Verification channel \(channel.rawValue) is not enabled in \(capability.displayName)'s contract; complete verification in \(obs.appName) for scoped resume."
                    )
                    return await pauseForHumanApproval(
                        sessionID: sessionID,
                        receiptID: receiptID,
                        req: req,
                        capability: capability,
                        spec: nil,
                        obs: obs,
                        decision: humanDecision,
                        tracked: [tab],
                        challenges: challengesObserved,
                        accountCommitment: boundAccount?.commitment,
                        interval: 3,
                        startedAt: startedAt,
                        knownSecrets: knownSecrets,
                        preTriggerEmailMessageIDs: Array(preTriggerEmailBaseline?.messageIDs ?? []),
                        preTriggerMessagesRowID: preTriggerMsgBaseline?.rowID,
                        identifierSubmissionArmed: identifierSubmissionArmed,
                        identifierReadbackVerified: identifierReadbackVerified
                    )
                }

                otpChannelUsed = channel
                guard let source = (channel == .email ? emailSource : messagesSource) else {
                    await cleanupAndFinishGenericSurface(sessionID: sessionID, tab: tab)
                    return await finalizeFailure(
                        sessionID: sessionID,
                        receiptID: receiptID,
                        req: req,
                        capability: capability,
                        grantClassification: decision.grantClassification,
                        challenges: challengesObserved,
                        reason: .missingCapabilityOrSource,
                        otpChannel: channel,
                        singleSubmissionArmed: identifierSubmissionArmed,
                        cleanedUp: [tab.identifier],
                        startedAt: startedAt,
                        knownSecrets: knownSecrets
                    )
                }

                if channel == .email && boundAccount == nil {
                    await cleanupAndFinishGenericSurface(sessionID: sessionID, tab: tab)
                    return await finalizeFailure(
                        sessionID: sessionID,
                        receiptID: receiptID,
                        req: req,
                        capability: capability,
                        grantClassification: decision.grantClassification,
                        challenges: challengesObserved,
                        reason: .accountBindingRequired,
                        otpChannel: channel,
                        singleSubmissionArmed: identifierSubmissionArmed,
                        cleanedUp: [tab.identifier],
                        startedAt: startedAt,
                        knownSecrets: knownSecrets
                    )
                }

                let recipCommit = resolveChannelRecipientCommitment(
                    channel: channel,
                    salt: salt,
                    rawAcct: boundAccount?.rawIdentifier,
                    expectedCommitment: boundAccount?.commitment
                )
                let baseline: (rowID: Int64?, messageIDs: Set<String>)
                if let pre = (channel == .email ? preTriggerEmailBaseline : preTriggerMsgBaseline) {
                    baseline = pre
                } else {
                    baseline = await source.captureBaseline()
                }
                let ticket = ChallengeTicket(
                    sessionID: sessionID,
                    destination: capability.id,
                    accountCommitment: recipCommit,
                    expectedRecipientCommitment: recipCommit,
                    channel: channel,
                    senderDomains: capability.otpSenderDomains,
                    brandKeywords: capability.otpBrandKeywords,
                    baselineRowID: baseline.rowID,
                    baselineMessageIDs: baseline.messageIDs,
                    issuedAt: startedAt
                )
                do {
                    _ = try await otpBroker.beginChallenge(ticket)
                    let timeoutSec = isLiveSurfaceDriver ? max(req.otpTimeoutSeconds, 45) : max(req.otpTimeoutSeconds, 2)
                    let deadline = Date().addingTimeInterval(TimeInterval(timeoutSec))
                    var boundOTP: BoundOTP?
                    var lastRefusal: RefusalReason = .staleCode
                    var pollAttempts = 0

                    while Date() < deadline && boundOTP == nil {
                        if isSessionCancelled(sessionID) { throw RefusalReason.cancelled }
                        try await otpBroker.checkNotCancelled(sessionID)
                        let candidates = await source.pollCandidates(
                            afterRowID: baseline.rowID,
                            notBefore: startedAt,
                            senderDomains: capability.otpSenderDomains,
                            brandKeywords: capability.otpBrandKeywords,
                            salt: salt,
                            expectedAccountFallback: boundAccount?.rawIdentifier
                        )
                        for cand in candidates {
                            knownSecrets.append(cand.code)
                            do {
                                boundOTP = try await otpBroker.evaluateCandidate(cand, for: sessionID, now: Date())
                                break
                            } catch let r as RefusalReason {
                                lastRefusal = r
                                if r == .cancelled || r == .competingRequest || r == .duplicateSubmission {
                                    throw r
                                }
                            }
                        }
                        pollAttempts += 1
                        if boundOTP == nil {
                            if !isLiveSurfaceDriver && pollAttempts >= 2 {
                                break
                            }
                            await sleepIfLive(nanoseconds: 2_000_000_000)
                        }
                    }

                    guard let verifiedOTP = boundOTP else { throw lastRefusal }
                    knownSecrets.append(verifiedOTP.code)
                    if isSessionCancelled(sessionID) { throw RefusalReason.cancelled }
                    try await otpBroker.checkNotCancelled(sessionID)

                    // Arm single-submission BEFORE typing OTP to guarantee anti-replay & cancellation safety.
                    noteStage(sessionID, .codeSubmitted); let armed = try await otpBroker.armSubmission(
                        boundOTP: verifiedOTP,
                        fieldFingerprint: "web:\(capability.id):\(tab.identifier):otp",
                        now: Date()
                    )
                    armedOTPCommitment = (armed.messageCommitment, armed.codeCommitment)
                    _ = try await driver.fillField(observation: obs, roleHint: "code", value: verifiedOTP.code)
                    await sleepIfLive(nanoseconds: 2_500_000_000)
                    if isSessionCancelled(sessionID) { throw RefusalReason.cancelled }

                    let postObs = await enrichDetectedAccount(await driver.observeTrackedSurface(tab))
                    guard let postOrigin = postObs.urlOrigin, !postOrigin.isEmpty, contract.isOriginAllowed(postOrigin) else {
                        throw RefusalReason.untrustedOrigin
                    }
                    let postBase = ChallengeClassifier.classify(
                        observation: postObs,
                        capability: capability,
                        grantLedger: ledger,
                        expectedAccountCommitment: boundAccount?.commitment,
                        intent: req.intent
                    )
                    let postDecision = adapter.refineChallengeDecision(observation: postObs, baseDecision: postBase, intent: req.intent)
                    if postDecision.challengeKind == .emailOTP || postDecision.challengeKind == .smsIMessageOTP {
                        try? await driver.clickButton(observation: postObs, labelKeywords: adapter.otpSubmitButtonKeywords)
                        await sleepIfLive(nanoseconds: 4_000_000_000)
                    } else {
                        // Reuse already-observed post-OTP surface on next loop iteration without double-polling.
                        pendingInitialObs = postObs
                        await sleepIfLive(nanoseconds: 1_500_000_000)
                    }
                    await otpBroker.finish(sessionID)
                    continue
                } catch let reason as RefusalReason {
                    await otpBroker.finish(sessionID)
                    await cleanupAndFinishGenericSurface(sessionID: sessionID, tab: tab)
                    return await finalizeFailure(
                        sessionID: sessionID,
                        receiptID: receiptID,
                        req: req,
                        capability: capability,
                        grantClassification: decision.grantClassification,
                        challenges: challengesObserved,
                        reason: reason,
                        otpChannel: channel,
                        messageCommitment: armedOTPCommitment?.msg,
                        codeCommitment: armedOTPCommitment?.code,
                        singleSubmissionArmed: identifierSubmissionArmed || armedOTPCommitment != nil,
                        cleanedUp: [tab.identifier],
                        startedAt: startedAt,
                        knownSecrets: knownSecrets
                    )
                } catch {
                    await otpBroker.finish(sessionID)
                    await cleanupAndFinishGenericSurface(sessionID: sessionID, tab: tab)
                    return await finalizeFailure(
                        sessionID: sessionID,
                        receiptID: receiptID,
                        req: req,
                        capability: capability,
                        grantClassification: decision.grantClassification,
                        challenges: challengesObserved,
                        reason: .readbackFailed,
                        otpChannel: channel,
                        messageCommitment: armedOTPCommitment?.msg,
                        codeCommitment: armedOTPCommitment?.code,
                        singleSubmissionArmed: identifierSubmissionArmed || armedOTPCommitment != nil,
                        cleanedUp: [tab.identifier],
                        startedAt: startedAt,
                        knownSecrets: knownSecrets
                    )
                }
            }

            await sleepIfLive(nanoseconds: 2_000_000_000)
        }

        let finalObs = await enrichDetectedAccount(await driver.observeTrackedSurface(tab))
        // A possibly-effective submission keeps its task-owned tab for readback-only reconciliation;
        // finalizeFailure closes it whenever the outcome is not held as ambiguous.
        let retainForReadback = identifierSubmissionArmed || passwordAutoSubmitted || armedOTPCommitment != nil
            || (sessionTraces[sessionID]?.effect ?? false)
        if retainForReadback {
            deletePendingState(sessionID: sessionID)
        } else {
            await cleanupAndFinishGenericSurface(sessionID: sessionID, tab: tab)
        }
        var failMeta: [String: String] = [
            "adapter_id": adapter.adapterID,
            "url_origin": PorterRedactor.redact(finalObs.urlOrigin ?? ""),
            "url_path": PorterRedactor.redact(finalObs.urlPath ?? ""),
            "window_title": PorterRedactor.redact(finalObs.windowTitle),
            "identifier_submitted": identifierSubmissionArmed ? "true" : "false",
            "identifier_readback_verified": identifierReadbackVerified ? "true" : "false",
        ]
        if let idRB = lastIdentifierReadback {
            for (k, v) in idRB.toRedactedMetadata() { failMeta[k] = v }
        }
        let failReadback = ReadbackProof(
            verified: false,
            surface: "web_adapter_readback",
            statusSummary: PorterRedactor.redact(
                lastAuthReadbackFailureSummary ?? "Did not reach verified authenticated origin and account state"
            ),
            measuredAt: PorterDateFormat.iso8601(Date()),
            metadata: failMeta
        )
        return await finalizeFailure(
            sessionID: sessionID,
            receiptID: receiptID,
            req: req,
            capability: capability,
            grantClassification: .routineVerification,
            challenges: challengesObserved,
            reason: .readbackFailed,
            otpChannel: otpChannelUsed,
            messageCommitment: armedOTPCommitment?.msg,
            codeCommitment: armedOTPCommitment?.code,
            singleSubmissionArmed: identifierSubmissionArmed || armedOTPCommitment != nil,
            readback: failReadback,
            cleanedUp: retainForReadback ? [] : [tab.identifier],
            startedAt: startedAt,
            knownSecrets: knownSecrets,
            retainedSurfaces: retainForReadback ? [tab] : []
        )
    }

    func resolveChannelRecipientCommitment(
        channel: OTPChannel,
        salt: String,
        rawAcct: String?,
        expectedCommitment: String?
    ) -> String {
        if channel == .messages {
            #if os(macOS)
            if let rawAcct, !rawAcct.isEmpty, !rawAcct.contains("@") {
                return PorterRedactor.commitment(
                    namespace: "acct",
                    salt: salt,
                    secret: MessagesOTPLiveSource.normalizeRecipient(rawAcct)
                )
            }
            if let liveMsg = messagesSource as? MessagesOTPLiveSource,
               let primary = liveMsg.primaryRecipientCommitment(salt: salt) {
                return primary
            }
            #endif
        }
        return expectedCommitment
            ?? PorterRedactor.commitment(namespace: "acct", salt: salt, secret: (rawAcct ?? "local-messages-owner").lowercased())
    }

    func runGenericChallengeLoop(
        sessionID: String,
        receiptID: String,
        req: AuthenticateRequest,
        capability: ProviderCapability,
        expectedCommitment: String?,
        startedAt: Date
    ) async -> ScopedAuthResult {
        guard let driver = surfaceDriver else {
            return await finalizeFailure(
                sessionID: sessionID,
                receiptID: receiptID,
                req: req,
                capability: capability,
                grantClassification: .routineVerification,
                challenges: [],
                reason: .missingCapabilityOrSource,
                startedAt: startedAt
            )
        }

        var obs = await driver.inspectActiveSurface(appBundleID: req.appBundleID, destination: req.destination)
        let ledger = await vault.grantLedger()
        var decision = ChallengeClassifier.classify(
            observation: obs,
            capability: capability,
            grantLedger: ledger,
            expectedAccountCommitment: expectedCommitment,
            intent: req.intent
        )
        let observed: [ChallengeKind] = [decision.challengeKind]

        if decision.authState == .authenticated {
            let readback = ReadbackProof(
                verified: true,
                surface: "native_surface_observation",
                statusSummary: "Authenticated state verified on \(obs.appName)",
                measuredAt: PorterDateFormat.iso8601(Date())
            )
            return await finalizeAuthenticated(
                sessionID: sessionID,
                receiptID: receiptID,
                req: req,
                capability: capability,
                challengeKind: .existingSession,
                grantClassification: .existingSessionRecovery,
                challenges: observed,
                readback: readback,
                cleanedUp: [],
                startedAt: startedAt
            )
        }

        if decision.authState == .failed, let reason = decision.refusalReason {
            return await finalizeFailure(
                sessionID: sessionID,
                receiptID: receiptID,
                req: req,
                capability: capability,
                grantClassification: decision.grantClassification,
                challenges: observed,
                reason: reason,
                startedAt: startedAt
            )
        }

        if decision.authState == .humanRequired {
            return await pauseForHumanApproval(
                sessionID: sessionID,
                receiptID: receiptID,
                req: req,
                capability: capability,
                spec: nil,
                obs: obs,
                decision: decision,
                tracked: [],
                challenges: observed,
                accountCommitment: expectedCommitment,
                interval: 5,
                startedAt: startedAt,
                knownSecrets: []
            )
        }

        // Handle OTP challenge generically (email_otp or sms_imessage_otp).
        if decision.challengeKind == .emailOTP || decision.challengeKind == .smsIMessageOTP {
            let channel: OTPChannel = decision.challengeKind == .emailOTP ? .email : .messages
            guard let source = (channel == .email ? emailSource : messagesSource) else {
                return await finalizeFailure(
                    sessionID: sessionID,
                    receiptID: receiptID,
                    req: req,
                    capability: capability,
                    grantClassification: decision.grantClassification,
                    challenges: observed,
                    reason: .missingCapabilityOrSource,
                    startedAt: startedAt
                )
            }
            let salt = await vault.salt
            let rawAcct = req.accountAlias != nil ? await vault.resolveAccountSecret(alias: req.accountAlias!) : nil
            let recipCommit = resolveChannelRecipientCommitment(
                channel: channel,
                salt: salt,
                rawAcct: rawAcct,
                expectedCommitment: expectedCommitment
            )

            let baseline = await source.captureBaseline()
            let ticket = ChallengeTicket(
                sessionID: sessionID,
                destination: capability.id,
                accountCommitment: recipCommit,
                expectedRecipientCommitment: recipCommit,
                channel: channel,
                senderDomains: capability.otpSenderDomains,
                brandKeywords: capability.otpBrandKeywords,
                baselineRowID: baseline.rowID,
                baselineMessageIDs: baseline.messageIDs,
                issuedAt: startedAt
            )
            do {
                _ = try await otpBroker.beginChallenge(ticket)
                let deadline = Date().addingTimeInterval(TimeInterval(max(req.otpTimeoutSeconds, 10)))
                var bound: BoundOTP?
                var lastRefusal: RefusalReason = .staleCode

                while Date() < deadline && bound == nil {
                    try await otpBroker.checkNotCancelled(sessionID)
                    let candidates = await source.pollCandidates(
                        afterRowID: baseline.rowID,
                        notBefore: startedAt,
                        senderDomains: capability.otpSenderDomains,
                        brandKeywords: capability.otpBrandKeywords,
                        salt: salt,
                        expectedAccountFallback: rawAcct
                    )
                    for cand in candidates {
                        do {
                            bound = try await otpBroker.evaluateCandidate(cand, for: sessionID, now: Date())
                            break
                        } catch let r as RefusalReason {
                            lastRefusal = r
                            if r == .cancelled || r == .competingRequest || r == .duplicateSubmission {
                                throw r
                            }
                        }
                    }
                    if bound == nil {
                        try? await Task.sleep(nanoseconds: 1_500_000_000)
                    }
                }

                guard let verifiedOTP = bound else {
                    throw lastRefusal
                }

                if isSessionCancelled(sessionID) { throw RefusalReason.cancelled }
                try await otpBroker.checkNotCancelled(sessionID)
                noteStage(sessionID, .codeSubmitted); let armed = try await otpBroker.armSubmission(
                    boundOTP: verifiedOTP,
                    fieldFingerprint: "native:\(capability.id):otp",
                    now: Date()
                )
                _ = try await driver.fillField(observation: obs, roleHint: "code", value: verifiedOTP.code)
                try? await driver.clickButton(observation: obs, labelKeywords: ["verify", "continue", "submit", "sign in", "log in"])

                // Native readback after submission
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                obs = await driver.inspectActiveSurface(appBundleID: req.appBundleID, destination: req.destination)
                decision = ChallengeClassifier.classify(
                    observation: obs,
                    capability: capability,
                    grantLedger: ledger,
                    expectedAccountCommitment: expectedCommitment,
                    intent: req.intent
                )
                await otpBroker.finish(sessionID)
                if decision.authState == .authenticated {
                    let readback = ReadbackProof(
                        verified: true,
                        surface: "native_surface_readback",
                        statusSummary: "Verified authenticated state after \(channel.rawValue) OTP submission",
                        measuredAt: PorterDateFormat.iso8601(Date())
                    )
                    return await finalizeAuthenticated(
                        sessionID: sessionID,
                        receiptID: receiptID,
                        req: req,
                        capability: capability,
                        challengeKind: channel == .email ? .emailOTP : .smsIMessageOTP,
                        grantClassification: decision.grantClassification,
                        challenges: observed,
                        otpChannel: channel,
                        messageCommitment: armed.messageCommitment,
                        codeCommitment: armed.codeCommitment,
                        singleSubmissionArmed: true,
                        readback: readback,
                        cleanedUp: [],
                        startedAt: startedAt,
                        knownSecrets: [verifiedOTP.code]
                    )
                }
                return await finalizeFailure(
                    sessionID: sessionID,
                    receiptID: receiptID,
                    req: req,
                    capability: capability,
                    grantClassification: decision.grantClassification,
                    challenges: observed,
                    reason: .readbackFailed,
                    otpChannel: channel,
                    messageCommitment: armed.messageCommitment,
                    codeCommitment: armed.codeCommitment,
                    singleSubmissionArmed: true,
                    startedAt: startedAt,
                    knownSecrets: [verifiedOTP.code]
                )
            } catch let reason as RefusalReason {
                await otpBroker.finish(sessionID)
                return await finalizeFailure(
                    sessionID: sessionID,
                    receiptID: receiptID,
                    req: req,
                    capability: capability,
                    grantClassification: decision.grantClassification,
                    challenges: observed,
                    reason: reason,
                    otpChannel: channel,
                    startedAt: startedAt
                )
            } catch {
                await otpBroker.finish(sessionID)
                return await finalizeFailure(
                    sessionID: sessionID,
                    receiptID: receiptID,
                    req: req,
                    capability: capability,
                    grantClassification: decision.grantClassification,
                    challenges: observed,
                    reason: .readbackFailed,
                    otpChannel: channel,
                    startedAt: startedAt
                )
            }
        }

        // Password/Keychain or other interactive challenge when no automatic credential is available -> prepare human step cleanly.
        return await pauseForHumanApproval(
            sessionID: sessionID,
            receiptID: receiptID,
            req: req,
            capability: capability,
            spec: nil,
            obs: obs,
            decision: ClassificationDecision(
                authState: .humanRequired,
                challengeKind: decision.challengeKind,
                grantClassification: decision.grantClassification,
                preparedHumanStep: "Use OS Passwords/Keychain autofill or complete sign-in in \(obs.appName) (\(obs.windowTitle))."
            ),
            tracked: [],
            challenges: observed,
            accountCommitment: expectedCommitment,
            interval: 5,
            startedAt: startedAt,
            knownSecrets: []
        )
    }

    // MARK: - 3. Status, Verify Resume, Cancel, Owner Approve, Capabilities

    public func status(sessionID: String) async -> ScopedAuthResult? {
        if isSessionCancelled(sessionID) {
            if let pending = loadPendingState(sessionID: sessionID) {
                var surfacesToClose = pending.trackedSurfaces
                if let active = activeTrackedSurfaces.removeValue(forKey: sessionID) {
                    for surface in active where !surfacesToClose.contains(where: { $0.identifier == surface.identifier }) {
                        surfacesToClose.append(surface)
                    }
                }
                if !surfacesToClose.isEmpty {
                    await cleanupSurfaces(surfacesToClose)
                }
                vault.keychain.deleteSecret(service: "local.porter.ephemeral.device", account: sessionID)
                deletePendingState(sessionID: sessionID)
                releaseLocks(forSession: sessionID)
                return ScopedAuthResult(
                    sessionID: pending.sessionID,
                    status: .cancelled,
                    challengeKind: .none,
                    grantClassification: pending.grantClassification,
                    appBundleID: pending.appBundleID,
                    destination: pending.destination,
                    accountMatch: "cancelled",
                    receiptID: pending.receiptID,
                    refusalReason: .cancelled
                )
            }
            if let receipt = await vault.listReceipts().first(where: { $0.sessionID == sessionID }) {
                return ScopedAuthResult(
                    sessionID: receipt.sessionID,
                    status: .cancelled,
                    challengeKind: .none,
                    grantClassification: receipt.grantClassification,
                    appBundleID: receipt.appBundleID,
                    destination: receipt.destination,
                    accountMatch: "cancelled",
                    receiptID: receipt.receiptID,
                    refusalReason: .cancelled
                )
            }
            return ScopedAuthResult(
                sessionID: sessionID,
                status: .cancelled,
                challengeKind: .none,
                grantClassification: .routineVerification,
                destination: "unknown",
                accountMatch: "cancelled",
                receiptID: "prt_rcpt_\(PorterVault.randomHex(bytes: 8))",
                refusalReason: .cancelled
            )
        }
        if let state = loadPendingState(sessionID: sessionID) {
            if isPendingStateExpired(state) {
                return await expirePendingState(state)
            }
            return ScopedAuthResult(
                sessionID: state.sessionID,
                status: state.status,
                challengeKind: state.challengeKind,
                grantClassification: state.grantClassification,
                appBundleID: state.appBundleID,
                destination: state.destination,
                accountMatch: state.accountCommitment != nil ? "matched" : "unspecified",
                resumeToken: state.resumeToken,
                resumeExpiresAt: state.resumeExpiresAt,
                preparedHumanStep: state.preparedHumanStep,
                readback: state.readback,
                receiptID: state.receiptID,
                refusalReason: state.refusalReason,
                blocker: state.blocker ?? pendingBlocker(state),
                callID: state.callID ?? state.sessionID,
                attempt: state.attempt ?? 1
            )
        }
        if let receipt = await vault.listReceipts().first(where: { $0.sessionID == sessionID }) {
            return ScopedAuthResult(
                sessionID: receipt.sessionID,
                status: receipt.status,
                challengeKind: receipt.challengesObserved.last ?? .none,
                grantClassification: receipt.grantClassification,
                appBundleID: receipt.appBundleID,
                destination: receipt.destination,
                accountMatch: receipt.status == .cancelled ? "cancelled" : "recorded",
                preparedHumanStep: receipt.preparedHumanStep,
                readback: receipt.readback,
                receiptID: receipt.receiptID,
                refusalReason: receipt.refusalReason,
                blocker: receipt.blocker,
                callID: receipt.callID,
                attempt: receipt.attempt
            )
        }
        return nil
    }

    public func verifyResume(token: String, callerAgent: String, destination: String?) async -> ResumeVerificationResult {
        let receiptID = "prt_rcpt_\(PorterVault.randomHex(bytes: 8))"
        let started = Date()
        guard let payload = await vault.validateResumeToken(token, callerAgent: callerAgent, destination: destination) else {
            let redactedCaller = PorterRedactor.redact(callerAgent)
            let redactedDest = PorterRedactor.redact(destination ?? "unspecified")
            let failureProof = ReadbackProof(
                verified: false,
                surface: "scoped_resume_verification",
                statusSummary: "invalid_expired_or_wrong_scope",
                measuredAt: PorterDateFormat.iso8601(started)
            )
            let receipt = PorterReceipt(
                receiptID: receiptID,
                sessionID: "prt_ses_unverified",
                callerAgent: redactedCaller,
                destination: redactedDest,
                intent: .recoverSession,
                grantClassification: .existingSessionRecovery,
                challengesObserved: [.existingSession],
                status: .failed,
                refusalReason: .readbackFailed,
                readback: failureProof,
                startedAt: PorterDateFormat.iso8601(started),
                finishedAt: PorterDateFormat.iso8601(Date())
            )
            try? await vault.saveReceipt(receipt, knownSecrets: [token])
            return ResumeVerificationResult(
                valid: false,
                receiptID: receiptID,
                reason: "invalid_expired_or_wrong_scope"
            )
        }
        if isSessionCancelled(payload.sessionID) {
            let cancelledProof = ReadbackProof(
                verified: false,
                surface: "scoped_resume_verification",
                statusSummary: "session_cancelled",
                measuredAt: PorterDateFormat.iso8601(started)
            )
            let receipt = PorterReceipt(
                receiptID: receiptID,
                sessionID: payload.sessionID,
                callerAgent: payload.callerAgent,
                appBundleID: payload.appBundleID,
                destination: payload.destination,
                intent: .recoverSession,
                grantClassification: .existingSessionRecovery,
                challengesObserved: [.existingSession],
                status: .cancelled,
                refusalReason: .cancelled,
                readback: cancelledProof,
                startedAt: PorterDateFormat.iso8601(started),
                finishedAt: PorterDateFormat.iso8601(Date())
            )
            try? await vault.saveReceipt(receipt, knownSecrets: [token])
            return ResumeVerificationResult(
                valid: false,
                sessionID: payload.sessionID,
                destination: payload.destination,
                callerAgent: payload.callerAgent,
                receiptID: receiptID,
                reason: "session_cancelled"
            )
        }
        let allReceipts = await vault.listReceipts()
        let sourceReceipt = allReceipts.first(where: {
            $0.sessionID == payload.sessionID
                && $0.status == .authenticated
                && $0.readback?.metadata["source_receipt_id"] == nil
        }) ?? allReceipts.first(where: { $0.sessionID == payload.sessionID && $0.status == .authenticated })
        let capability = resolveCapability(
            destination: payload.capabilityID ?? payload.destination,
            appBundleID: payload.appBundleID
        )
        var readback: ReadbackProof?
        switch capability.readbackSpec {
        case .roomiesCache(let vendor):
            if let pv = PorterWebVendor(rawValue: vendor), let roomies = roomiesAdapter {
                let st = await roomies.readStatus(vendor: pv)
                readback = ReadbackProof(
                    verified: st.state == "ok",
                    surface: "roomies_state_web",
                    statusSummary: "Roomies \(vendor) state=\(st.state)",
                    measuredAt: st.measuredAt,
                    metadata: ["vendor": vendor, "state": st.state]
                )
            }
        case .authenticatedHTTPJSON(let url, let keychainService, let expectedField):
            if let secret = await vault.loadServiceCredential(service: keychainService), let client = deviceClient {
                readback = await client.verifyAuthenticatedReadback(url: url, bearerToken: secret, expectedField: expectedField)
            }
        case .surfaceMarkers:
            if let contract = capability.webContract {
                let sourceMeta = sourceReceipt?.readback?.metadata ?? [:]
                let sourceOK = sourceReceipt != nil
                    && sourceReceipt?.destination == contract.canonicalOrigin
                    && sourceReceipt?.readback?.verified == true
                let originOK = sourceMeta["authenticated_origin"].map { contract.isAuthenticatedOrigin($0) } ?? false
                let sourceCommit = sourceMeta["account_commitment"]
                let accountOK = !contract.accountContract.requireAuthenticatedAccountReadback
                    || (sourceMeta["account_verified"] == "true" && !(sourceCommit?.isEmpty ?? true))
                let commitmentOK: Bool = {
                    guard let tokenCommit = payload.accountCommitment, !tokenCommit.isEmpty else { return true }
                    return sourceCommit == tokenCommit
                }()
                var meta: [String: String] = ["adapter_id": contract.adapterID]
                for key in [
                    "authenticated_origin", "route_state", "route_path",
                    "account_commitment", "account_mask", "account_verified",
                    "identifier_readback_verified",
                ] {
                    if let val = sourceMeta[key] { meta[key] = val }
                }
                let verified = sourceOK && originOK && accountOK && commitmentOK
                readback = ReadbackProof(
                    verified: verified,
                    surface: "web_adapter_resume_verified",
                    statusSummary: verified
                        ? "Scoped resume token verified against authenticated canonical origin and account receipt"
                        : "Source receipt did not satisfy generic web canonical origin/account verification",
                    measuredAt: PorterDateFormat.iso8601(Date()),
                    metadata: meta
                )
            } else {
                var meta: [String: String] = [:]
                if let sourceMeta = sourceReceipt?.readback?.metadata {
                    for key in ["parts_ready", "archive_id", "total_size"] {
                        if let val = sourceMeta[key] { meta[key] = val }
                    }
                }
                readback = ReadbackProof(
                    verified: true,
                    surface: "resume_token_verified",
                    statusSummary: "Scoped resume token active and signature verified",
                    measuredAt: PorterDateFormat.iso8601(Date()),
                    metadata: meta
                )
            }
        }
        if let sourceReceiptID = sourceReceipt?.receiptID {
            var enriched = readback ?? ReadbackProof(
                verified: false,
                surface: "scoped_resume_verification",
                statusSummary: "readback_not_authenticated",
                measuredAt: PorterDateFormat.iso8601(Date())
            )
            enriched.metadata["source_receipt_id"] = sourceReceiptID
            readback = enriched
        }
        let isVerified = readback?.verified ?? false
        let receipt = PorterReceipt(
            receiptID: receiptID,
            sessionID: payload.sessionID,
            callerAgent: payload.callerAgent,
            appBundleID: payload.appBundleID,
            destination: payload.destination,
            intent: .recoverSession,
            grantClassification: .existingSessionRecovery,
            challengesObserved: [.existingSession],
            status: isVerified ? .authenticated : .failed,
            refusalReason: isVerified ? nil : .readbackFailed,
            readback: readback,
            startedAt: PorterDateFormat.iso8601(started),
            finishedAt: PorterDateFormat.iso8601(Date())
        )
        try? await vault.saveReceipt(receipt, knownSecrets: [token])
        return ResumeVerificationResult(
            valid: isVerified,
            sessionID: payload.sessionID,
            destination: payload.destination,
            callerAgent: payload.callerAgent,
            readback: readback,
            receiptID: receiptID,
            reason: isVerified ? nil : "readback_not_authenticated"
        )
    }

    public func cancel(sessionID: String) async -> ScopedAuthResult {
        cancelledSessions.insert(sessionID)
        markCrossProcessCancelled(sessionID: sessionID)
        backgroundPollers[sessionID]?.cancel()
        backgroundPollers.removeValue(forKey: sessionID)
        await otpBroker.cancel(sessionID)
        vault.keychain.deleteSecret(service: "local.porter.ephemeral.device", account: sessionID)
        releaseLocks(forSession: sessionID)

        var cleaned: [String] = []
        var destination = "unknown"
        var receiptID = "prt_rcpt_\(PorterVault.randomHex(bytes: 8))"
        var caller = "agent"
        var appID: String?
        var surfacesToClose: [TrackedSurface] = []
        var existingCancelledReceipt: PorterReceipt?
        var effectPossible = sessionTraces[sessionID]?.effect ?? false
        var stage = sessionTraces[sessionID]?.stage ?? .reserved
        var callID = callContexts[sessionID]?.callID
        var attempt = callContexts[sessionID]?.attempt
        if let pending = loadPendingState(sessionID: sessionID) {
            effectPossible = effectPossible || pending.externalEffectPossible || pending.identifierSubmissionArmed
            stage = pending.stage ?? stage
            callID = pending.callID ?? callID
            attempt = pending.attempt ?? attempt
            destination = pending.destination
            receiptID = pending.receiptID
            caller = pending.callerAgent
            appID = pending.appBundleID
            surfacesToClose.append(contentsOf: pending.trackedSurfaces)
            deletePendingState(sessionID: sessionID)
        } else if let priorReceipt = await vault.listReceipts().first(where: { $0.sessionID == sessionID }) {
            effectPossible = effectPossible || (priorReceipt.blocker?.externalEffectPossible ?? priorReceipt.singleSubmissionArmed)
            stage = priorReceipt.blocker?.stage ?? stage
            callID = priorReceipt.callID ?? callID
            attempt = priorReceipt.attempt ?? attempt
            destination = priorReceipt.destination
            caller = priorReceipt.callerAgent
            appID = priorReceipt.appBundleID
            if priorReceipt.status == .cancelled {
                existingCancelledReceipt = priorReceipt
                receiptID = priorReceipt.receiptID
            }
        }
        if let active = activeTrackedSurfaces.removeValue(forKey: sessionID) {
            for surface in active where !surfacesToClose.contains(where: { $0.identifier == surface.identifier }) {
                surfacesToClose.append(surface)
            }
        }
        if !surfacesToClose.isEmpty {
            await cleanupSurfaces(surfacesToClose)
            cleaned = surfacesToClose.map(\.identifier)
        }

        // Cancelling any attempt finalizes the whole logical call: no further transient attempts.
        if let callID, callID != sessionID {
            markCrossProcessCancelled(sessionID: callID)
        }
        // Cancelling the call root also stops its latest live attempt (same logical call).
        if let latest = latestAttemptRecord(callID: callID ?? sessionID),
           latest.sessionID != sessionID, !isSessionCancelled(latest.sessionID) {
            _ = await cancel(sessionID: latest.sessionID)
        }
        let cancelBlocker = Self.classifyFailure(
            reason: .cancelled,
            effectPossible: effectPossible,
            stage: stage,
            transientHint: nil,
            attempt: attempt ?? 1,
            maxAttempts: Self.maxTransientAttempts
        )
        sessionTraces.removeValue(forKey: sessionID)
        callContexts.removeValue(forKey: sessionID)

        if existingCancelledReceipt == nil || !cleaned.isEmpty {
            let now = PorterDateFormat.iso8601(Date())
            let receipt = PorterReceipt(
                receiptID: receiptID,
                sessionID: sessionID,
                callerAgent: caller,
                appBundleID: appID,
                destination: destination,
                intent: .authenticate,
                grantClassification: .routineVerification,
                challengesObserved: [],
                status: .cancelled,
                refusalReason: .cancelled,
                cleanedUpSurfaces: cleaned,
                startedAt: now,
                finishedAt: now,
                blocker: cancelBlocker,
                callID: callID ?? sessionID,
                attempt: attempt ?? 1
            )
            try? await vault.saveReceipt(receipt)
        }

        return ScopedAuthResult(
            sessionID: sessionID,
            status: .cancelled,
            challengeKind: .none,
            grantClassification: .routineVerification,
            appBundleID: appID,
            destination: destination,
            accountMatch: "cancelled",
            receiptID: receiptID,
            refusalReason: .cancelled,
            blocker: cancelBlocker,
            callID: callID ?? sessionID,
            attempt: attempt ?? 1
        )
    }

    /// Owner-only CLI action (NEVER exposed over MCP). Verifies live requested scopes on a prepared
    /// `human_required` grant screen are within `maxAllowedScopes`, records the grant, approves on-screen,
    /// and resumes device token polling + Keychain storage + native readback.
    public func ownerApprovePreparedStep(
        sessionID: String,
        maxAllowedScopes: [String] = ["read:user", "user:email"]
    ) async -> ScopedAuthResult {
        if isSessionCancelled(sessionID) {
            return await cancel(sessionID: sessionID)
        }
        guard let state = loadPendingState(sessionID: sessionID) else {
            return ScopedAuthResult(
                sessionID: sessionID,
                status: .failed,
                challengeKind: .none,
                grantClassification: .newAccessGrant,
                destination: "unknown",
                accountMatch: "none",
                receiptID: "prt_rcpt_\(PorterVault.randomHex(bytes: 8))",
                refusalReason: .missingCapabilityOrSource
            )
        }
        if isPendingStateExpired(state) {
            return await expirePendingState(state)
        }

        restoreContext(state)
        let capability = resolveCapability(destination: state.capabilityID, appBundleID: state.appBundleID)
        let allowedSet = Set(maxAllowedScopes.map { $0.lowercased() }.filter { !$0.isEmpty })
        var liveObs: SurfaceObservation?
        if let tab = state.trackedSurfaces.first, let driver = surfaceDriver {
            let observed = await enrichDetectedAccount(await driver.observeTrackedSurface(tab))
            liveObs = observed
            let liveOrigin = observed.urlOrigin ?? ""
            guard liveOrigin.isEmpty || capability.isOriginAllowed(liveOrigin) else {
                releaseLocks(forSession: sessionID)
                return ScopedAuthResult(
                    sessionID: sessionID,
                    status: .failed,
                    challengeKind: .oauthConsentGrant,
                    grantClassification: .newAccessGrant,
                    appBundleID: state.appBundleID,
                    destination: state.destination,
                    accountMatch: "untrusted_origin",
                    receiptID: state.receiptID,
                    refusalReason: .untrustedOrigin
                )
            }
            let liveDecision = ChallengeClassifier.classify(
                observation: observed,
                capability: capability,
                grantLedger: await vault.grantLedger(),
                expectedAccountCommitment: state.accountCommitment,
                intent: state.intent
            )
            if liveDecision.authState == .failed, let reason = liveDecision.refusalReason {
                releaseLocks(forSession: sessionID)
                return ScopedAuthResult(
                    sessionID: sessionID,
                    status: .failed,
                    challengeKind: liveDecision.challengeKind,
                    grantClassification: liveDecision.grantClassification,
                    appBundleID: state.appBundleID,
                    destination: state.destination,
                    accountMatch: "refused",
                    receiptID: state.receiptID,
                    refusalReason: reason
                )
            }
            guard liveDecision.challengeKind == .oauthConsentGrant else {
                return ScopedAuthResult(
                    sessionID: sessionID,
                    status: .humanRequired,
                    challengeKind: liveDecision.challengeKind,
                    grantClassification: .newAccessGrant,
                    appBundleID: state.appBundleID,
                    destination: state.destination,
                    accountMatch: "consent_surface_changed",
                    preparedHumanStep: "Consent screen changed before approval; manual review required.",
                    receiptID: state.receiptID,
                    refusalReason: .scopeEnlargementRefused
                )
            }
        }

        let combinedScopes = (liveObs?.requestedScopes ?? []) + state.requestedScopes
        let requestedSet = Set(combinedScopes.map { $0.lowercased() }.filter { !$0.isEmpty })
        guard !requestedSet.isEmpty,
              !requestedSet.contains("unrecognized_scope"),
              requestedSet.isSubset(of: allowedSet) else {
            return ScopedAuthResult(
                sessionID: sessionID,
                status: .humanRequired,
                challengeKind: .oauthConsentGrant,
                grantClassification: .scopeEnlargement,
                appBundleID: state.appBundleID,
                destination: state.destination,
                accountMatch: "scope_exceeds_policy",
                preparedHumanStep: "Requested scopes are empty, unrecognized, or exceed allowed read-only set; manual owner action required.",
                receiptID: state.receiptID,
                refusalReason: .scopeEnlargementRefused
            )
        }

        if let observed = liveObs, let driver = surfaceDriver {
            noteStage(sessionID, .grantAuthorized); try? await driver.clickButton(observation: observed, labelKeywords: ["authorize", "allow", "approve"])
        }

        // Persist ONLY the exact requested scopes that were actually approved — never enlarge with unrequested scopes.
        let grant = ApprovedGrantRecord(
            destination: state.capabilityID,
            providerOrigin: liveObs?.urlOrigin ?? state.providerOrigin ?? "https://github.com",
            accountCommitment: state.accountCommitment ?? "owner",
            approvedScopes: Array(requestedSet).sorted(),
            approvedBy: "owner_cli",
            approvedAt: PorterDateFormat.iso8601(Date())
        )
        try? await vault.recordApprovedGrant(grant)

        if let resumed = await resumePendingDeviceAuth(sessionID: sessionID, maxWaitSeconds: 45) {
            releaseLocks(forSession: sessionID)
            return resumed
        }
        releaseLocks(forSession: sessionID)
        return ScopedAuthResult(
            sessionID: sessionID,
            status: .failed,
            challengeKind: state.challengeKind,
            grantClassification: state.grantClassification,
            appBundleID: state.appBundleID,
            destination: state.destination,
            accountMatch: "owner_approved",
            receiptID: state.receiptID,
            refusalReason: .readbackFailed
        )
    }

    /// Automatically resumes a paused `human_required` challenge (either device authorization or
    /// a prepared tracked browser tab waiting for Touch ID / Password Autofill before OTP/readback).
    /// Core resume driver (no single-flight lease). Use `resumePendingChallenge` or `continueSession`.
    func resumePendingChallengeCore(sessionID: String, maxWaitSeconds: Int = 120) async -> ScopedAuthResult {
        if isSessionCancelled(sessionID) {
            return await cancel(sessionID: sessionID)
        }
        guard let state = loadPendingState(sessionID: sessionID) else {
            return ScopedAuthResult(
                sessionID: sessionID,
                status: .failed,
                challengeKind: .none,
                grantClassification: .routineVerification,
                destination: "unknown",
                accountMatch: "none",
                receiptID: "prt_rcpt_\(PorterVault.randomHex(bytes: 8))",
                refusalReason: .missingCapabilityOrSource
            )
        }
        if isPendingStateExpired(state) {
            return await expirePendingState(state)
        }
        restoreContext(state)
        if state.devicePollURL != nil, let resumed = await resumePendingDeviceAuth(sessionID: sessionID, maxWaitSeconds: maxWaitSeconds) {
            releaseLocks(forSession: sessionID)
            return resumed
        }
        guard let tab = state.trackedSurfaces.first, let driver = surfaceDriver else {
            releaseLocks(forSession: sessionID)
            return ScopedAuthResult(
                sessionID: sessionID,
                status: .failed,
                challengeKind: state.challengeKind,
                grantClassification: state.grantClassification,
                appBundleID: state.appBundleID,
                destination: state.destination,
                accountMatch: "none",
                receiptID: state.receiptID,
                refusalReason: .missingCapabilityOrSource
            )
        }

        let capability = resolveCapability(destination: state.capabilityID, appBundleID: state.appBundleID)
        let started = PorterDateFormat.parseISO8601(state.startedAt) ?? Date()
        let req = AuthenticateRequest(
            callerAgent: state.callerAgent,
            destination: state.destination,
            appBundleID: state.appBundleID,
            accountAlias: state.accountAlias,
            intent: state.intent,
            otpTimeoutSeconds: max(maxWaitSeconds, 90)
        )
        // Restore pre-trigger baselines captured BEFORE human handoff so codes sent immediately after Touch ID aren't marked stale.
        let emailBaseline: (rowID: Int64?, messageIDs: Set<String>)?
        if !state.preTriggerEmailMessageIDs.isEmpty {
            emailBaseline = (nil, Set(state.preTriggerEmailMessageIDs))
        } else {
            emailBaseline = await emailSource?.captureBaseline()
        }
        let msgBaseline: (rowID: Int64?, messageIDs: Set<String>)?
        if let savedRow = state.preTriggerMessagesRowID {
            msgBaseline = (savedRow, [])
        } else {
            msgBaseline = await messagesSource?.captureBaseline()
        }
        let deadline = Date().addingTimeInterval(TimeInterval(max(maxWaitSeconds, 15)))
        let ledger = await vault.grantLedger()

        // Scoped resume path for generic web capabilities (e.g. OpenRouter and custom WebAuthAdapter contracts).
        if case .genericWeb(let contract) = capability.preferredMechanism,
           let adapter = resolveWebAdapter(for: capability) {
            let boundAccount: BoundWebAccount?
            switch await resolveBoundWebAccount(alias: state.accountAlias, contract: contract) {
            case .success(let resolved):
                boundAccount = resolved
            case .failure(let reason):
                activeTrackedSurfaces.removeValue(forKey: sessionID)
                await cleanupSurfaces([tab])
                deletePendingState(sessionID: sessionID)
                return await finalizeFailure(
                    sessionID: sessionID,
                    receiptID: state.receiptID,
                    req: req,
                    capability: capability,
                    grantClassification: state.grantClassification,
                    challenges: state.challengesObserved,
                    reason: reason,
                    cleanedUp: [tab.identifier],
                    startedAt: started
                )
            }
            // Re-enrolling the alias while paused must not retarget an existing challenge.
            if let original = state.accountCommitment,
               state.accountAlias != nil,
               boundAccount?.commitment != original {
                activeTrackedSurfaces.removeValue(forKey: sessionID)
                await cleanupSurfaces([tab])
                deletePendingState(sessionID: sessionID)
                return await finalizeFailure(
                    sessionID: sessionID, receiptID: state.receiptID, req: req, capability: capability,
                    grantClassification: state.grantClassification, challenges: state.challengesObserved,
                    reason: .accountMismatch, cleanedUp: [tab.identifier], startedAt: started
                )
            }
            let expectedCommitment = state.accountCommitment ?? boundAccount?.commitment
            let salt = await vault.salt
            let maxAttempts = isLiveSurfaceDriver ? Int.max : 6
            var attempts = 0

            while Date() < deadline && attempts < maxAttempts {
                attempts += 1
                if isSessionCancelled(sessionID) {
                    return await cancel(sessionID: sessionID)
                }
                if isPendingStateExpired(state) {
                    return await expirePendingState(state)
                }
                var obs = await enrichDetectedAccount(await driver.observeTrackedSurface(tab))
                guard let rawOrigin = obs.urlOrigin, !rawOrigin.isEmpty, contract.isOriginAllowed(rawOrigin) else {
                    activeTrackedSurfaces.removeValue(forKey: sessionID)
                    await cleanupSurfaces([tab])
                    deletePendingState(sessionID: sessionID)
                    return await finalizeFailure(
                        sessionID: sessionID,
                        receiptID: state.receiptID,
                        req: req,
                        capability: capability,
                        grantClassification: state.grantClassification,
                        challenges: state.challengesObserved,
                        reason: .untrustedOrigin,
                        cleanedUp: [tab.identifier],
                        startedAt: started
                    )
                }
                let observedAccount = adapter.extractNonInputAccountReadback(from: obs, salt: salt)
                obs.detectedAccountCommitment = observedAccount.commitment
                obs.detectedAccountMask = observedAccount.mask
                obs.detectedAccountRaw = nil
                let accountMismatch = expectedCommitment.map { expected in
                    guard let detected = observedAccount.commitment else { return false }
                    return !expected.isEmpty && !detected.isEmpty && detected != expected
                } ?? false
                if observedAccount.ambiguous || accountMismatch {
                    activeTrackedSurfaces.removeValue(forKey: sessionID)
                    await cleanupSurfaces([tab])
                    deletePendingState(sessionID: sessionID)
                    return await finalizeFailure(
                        sessionID: sessionID,
                        receiptID: state.receiptID,
                        req: req,
                        capability: capability,
                        grantClassification: state.grantClassification,
                        challenges: state.challengesObserved,
                        reason: .accountMismatch,
                        cleanedUp: [tab.identifier],
                        startedAt: started
                    )
                }

                let baseDecision = ChallengeClassifier.classify(
                    observation: obs,
                    capability: capability,
                    grantLedger: ledger,
                    expectedAccountCommitment: expectedCommitment,
                    intent: state.intent
                )
                let decision = adapter.refineChallengeDecision(
                    observation: obs,
                    baseDecision: baseDecision,
                    intent: state.intent
                )
                if decision.authState == .failed, let reason = decision.refusalReason {
                    activeTrackedSurfaces.removeValue(forKey: sessionID)
                    await cleanupSurfaces([tab])
                    deletePendingState(sessionID: sessionID)
                    return await finalizeFailure(
                        sessionID: sessionID,
                        receiptID: state.receiptID,
                        req: req,
                        capability: capability,
                        grantClassification: decision.grantClassification,
                        challenges: state.challengesObserved,
                        reason: reason,
                        cleanedUp: [tab.identifier],
                        startedAt: started
                    )
                }

                let authRB = adapter.verifyAuthenticatedReadback(
                    observation: obs,
                    expectedAccountCommitment: expectedCommitment,
                    salt: salt
                )
                if let refusal = authRB.refusalReason {
                    activeTrackedSurfaces.removeValue(forKey: sessionID)
                    await cleanupSurfaces([tab])
                    deletePendingState(sessionID: sessionID)
                    return await finalizeFailure(
                        sessionID: sessionID,
                        receiptID: state.receiptID,
                        req: req,
                        capability: capability,
                        grantClassification: decision.grantClassification,
                        challenges: state.challengesObserved,
                        reason: refusal,
                        cleanedUp: [tab.identifier],
                        startedAt: started
                    )
                }

                let otpReady = (decision.challengeKind == .emailOTP && contract.supportsOTPChannel(.email))
                    || (decision.challengeKind == .smsIMessageOTP && contract.supportsOTPChannel(.messages))
                let passwordField = obs.elements.first {
                    $0.role == "AXSecureTextField"
                        || $0.inputType?.lowercased() == "password"
                        || ($0.role == "AXTextField" && $0.label.lowercased().contains("password"))
                }
                let isEmailEntryReady = decision.authState == .challengeActive
                    && decision.challengeKind == .passwordKeychain
                    && passwordField == nil
                    && !state.identifierSubmissionArmed
                let isAutofilledPasswordReady = decision.authState == .challengeActive
                    && decision.challengeKind == .passwordKeychain
                    && contract.supportedMethods.contains(.osPasswordAutofill)
                    && !(passwordField?.value?.isEmpty ?? true)
                if authRB.verified || otpReady || isEmailEntryReady || isAutofilledPasswordReady {
                    return await driveGenericWebSession(
                        sessionID: sessionID,
                        receiptID: state.receiptID,
                        req: req,
                        capability: capability,
                        contract: contract,
                        adapter: adapter,
                        tab: tab,
                        boundAccount: boundAccount,
                        startedAt: started,
                        preCapturedEmailBaseline: emailBaseline,
                        preCapturedMsgBaseline: msgBaseline,
                        challengesObserved: state.challengesObserved,
                        initialIdentifierSubmissionArmed: state.identifierSubmissionArmed,
                        initialIdentifierReadbackVerified: state.identifierReadbackVerified,
                        initialObservation: obs
                    )
                }
                await sleepIfLive(nanoseconds: 1_500_000_000)
            }

            return ScopedAuthResult(
                sessionID: sessionID,
                status: .humanRequired,
                challengeKind: state.challengeKind,
                grantClassification: state.grantClassification,
                appBundleID: state.appBundleID,
                destination: state.destination,
                accountMatch: "pending_human",
                preparedHumanStep: state.preparedHumanStep,
                receiptID: state.receiptID,
                refusalReason: state.refusalReason
            )
        }

        // Preserve immutable enrolled account binding across pause/resume for non-generic web flows (e.g. Ring/Takeout).
        if let alias = state.accountAlias, !alias.isEmpty, let original = state.accountCommitment {
            let currentCommit = await vault.resolveAccountCommitment(alias: alias)
            if currentCommit != original {
                activeTrackedSurfaces.removeValue(forKey: sessionID)
                await cleanupSurfaces([tab])
                deletePendingState(sessionID: sessionID)
                return await finalizeFailure(
                    sessionID: sessionID,
                    receiptID: state.receiptID,
                    req: req,
                    capability: capability,
                    grantClassification: state.grantClassification,
                    challenges: state.challengesObserved,
                    reason: .accountMismatch,
                    cleanedUp: [tab.identifier],
                    startedAt: started
                )
            }
        }

        while Date() < deadline {
            if isSessionCancelled(sessionID) {
                return await cancel(sessionID: sessionID)
            }
            if isPendingStateExpired(state) {
                return await expirePendingState(state)
            }
            let obs = await enrichDetectedAccount(await driver.observeTrackedSurface(tab))
            let decision = ChallengeClassifier.classify(
                observation: obs,
                capability: capability,
                grantLedger: ledger,
                expectedAccountCommitment: state.accountCommitment,
                intent: state.intent
            )
            if decision.authState == .failed, let reason = decision.refusalReason {
                await cleanupSurfaces([tab])
                deletePendingState(sessionID: sessionID)
                return await finalizeFailure(
                    sessionID: sessionID,
                    receiptID: state.receiptID,
                    req: req,
                    capability: capability,
                    grantClassification: decision.grantClassification,
                    challenges: state.challengesObserved,
                    reason: reason,
                    cleanedUp: [tab.identifier],
                    startedAt: started
                )
            }
            let takeoutResumed = capability.id == "google.takeout"
                && obs.urlOrigin == "https://takeout.google.com"
                && ((obs.urlPath?.lowercased().contains("/takeout/download") == true) || decision.authState == .authenticated)
            if decision.authState == .authenticated
                || takeoutResumed
                || decision.challengeKind == .emailOTP
                || decision.challengeKind == .smsIMessageOTP
                || (decision.challengeKind == .otherInteractive && obs.urlOrigin == "https://accounts.google.com" && (obs.pageText.lowercased().contains("g.co/sc") || obs.pageText.lowercased().contains("choose how you want to sign in"))) {
                return await driveTrackedBrowserSession(
                    sessionID: sessionID,
                    receiptID: state.receiptID,
                    req: req,
                    capability: capability,
                    tab: tab,
                    expectedCommitment: state.accountCommitment,
                    startedAt: started,
                    preCapturedEmailBaseline: emailBaseline,
                    preCapturedMsgBaseline: msgBaseline,
                    challengesObserved: state.challengesObserved,
                    downloadReauthAlreadyProbed: true
                )
            }
            try? await Task.sleep(nanoseconds: 1_500_000_000)
        }

        return ScopedAuthResult(
            sessionID: sessionID,
            status: .humanRequired,
            challengeKind: state.challengeKind,
            grantClassification: state.grantClassification,
            appBundleID: state.appBundleID,
            destination: state.destination,
            accountMatch: "pending_human",
            preparedHumanStep: state.preparedHumanStep,
            receiptID: state.receiptID,
            refusalReason: state.refusalReason
        )
    }

    public func listCapabilities() -> [ProviderCapability] {
        ProviderCapabilityRegistry.allBuiltIn(customWebAdapters: webAdapters)
    }

    // MARK: - Helpers

    func cleanupSurfaces(_ surfaces: [TrackedSurface]) async {
        guard let driver = surfaceDriver else { return }
        for surface in surfaces {
            guard cleanedSurfaceIDs.insert(surface.identifier).inserted else { continue }
            await driver.closeTrackedSurface(surface)
        }
    }

    func expectedAccountMatchLabel(expected: String?, detected: String?) -> String {
        guard let expected else { return "verified_existing" }
        guard let detected else { return "expected_bound" }
        return expected == detected ? "matched" : "mismatch_refused"
    }

    func finalizeAuthenticated(
        sessionID: String,
        receiptID: String,
        req: AuthenticateRequest,
        capability: ProviderCapability,
        challengeKind: ChallengeKind,
        grantClassification: GrantClassification,
        challenges: [ChallengeKind],
        otpChannel: OTPChannel? = nil,
        messageCommitment: String? = nil,
        codeCommitment: String? = nil,
        singleSubmissionArmed: Bool = false,
        readback: ReadbackProof,
        cleanedUp: [String],
        startedAt: Date,
        knownSecrets: [String] = []
    ) async -> ScopedAuthResult {
        if isSessionCancelled(sessionID) {
            return await finalizeFailure(
                sessionID: sessionID,
                receiptID: receiptID,
                req: req,
                capability: capability,
                grantClassification: grantClassification,
                challenges: challenges,
                reason: .cancelled,
                otpChannel: otpChannel,
                messageCommitment: messageCommitment,
                codeCommitment: codeCommitment,
                singleSubmissionArmed: singleSubmissionArmed,
                cleanedUp: cleanedUp,
                startedAt: startedAt,
                knownSecrets: knownSecrets
            )
        }
        let now = Date()
        let destination = capability.canonicalOrigin ?? capability.allowedOrigins.first ?? req.destination
        let boundCommitment: String?
        if let metaCommit = readback.metadata["account_commitment"], !metaCommit.isEmpty {
            boundCommitment = metaCommit
        } else if let alias = req.accountAlias, !alias.isEmpty {
            boundCommitment = await vault.resolveAccountCommitment(alias: alias)
        } else {
            boundCommitment = nil
        }
        let minted = try? await vault.mintResumeToken(
            sessionID: sessionID,
            callerAgent: req.callerAgent,
            destination: destination,
            appBundleID: req.appBundleID,
            capabilityID: capability.id,
            accountCommitment: boundCommitment,
            now: now
        )
        let ctx = callContext(for: sessionID)
        let receipt = PorterReceipt(
            receiptID: receiptID,
            sessionID: sessionID,
            callerAgent: req.callerAgent,
            appBundleID: req.appBundleID,
            destination: destination,
            intent: req.intent,
            grantClassification: grantClassification,
            challengesObserved: challenges,
            status: .authenticated,
            otpChannel: otpChannel,
            messageCommitment: messageCommitment,
            codeCommitment: codeCommitment,
            singleSubmissionArmed: singleSubmissionArmed,
            readback: readback,
            cleanedUpSurfaces: cleanedUp,
            startedAt: PorterDateFormat.iso8601(startedAt),
            finishedAt: PorterDateFormat.iso8601(now),
            callID: ctx.callID,
            attempt: ctx.attempt
        )
        // The caller can only recover this terminal result from the original receipt.
        // If persistence fails, leave the destination reservation unresolved and do
        // not return a success token without its durable provenance.
        do {
            try await vault.saveReceipt(receipt, knownSecrets: knownSecrets)
        } catch {
            // Authenticated readback was observed, but without durable provenance this is an
            // uncertain outcome: never "failed and safe to retry". Same idempotency key only.
            let stage = currentTrace(sessionID, singleSubmissionArmed: singleSubmissionArmed).stage
            return ScopedAuthResult(
                sessionID: sessionID, status: .failed, challengeKind: challengeKind,
                grantClassification: grantClassification, appBundleID: req.appBundleID,
                destination: destination, accountMatch: "in_progress_or_uncertain",
                receiptID: receiptID, refusalReason: .missingCapabilityOrSource,
                blocker: BlockerDisposition(
                    blockerClass: .ambiguousResult,
                    stage: stage,
                    retrySafety: .observeOnly,
                    nextAction: .porterStatus,
                    externalEffectPossible: true,
                    detail: "Authenticated readback was observed but its receipt could not be persisted. Porter keeps the destination reserved and will not authenticate again; repair Porter storage, then repeat the SAME idempotency key or porter_cancel.",
                    underlyingReason: .missingCapabilityOrSource
                ),
                callID: ctx.callID, attempt: ctx.attempt
            )
        }
        releaseLocks(forSession: sessionID)
        sessionTraces.removeValue(forKey: sessionID)
        callContexts.removeValue(forKey: sessionID)
        if isSessionCancelled(sessionID) {
            return ScopedAuthResult(
                sessionID: sessionID, status: .cancelled, challengeKind: .none,
                grantClassification: grantClassification, appBundleID: req.appBundleID,
                destination: destination, accountMatch: "cancelled",
                receiptID: receiptID, refusalReason: .cancelled
            )
        }
        return ScopedAuthResult(
            sessionID: sessionID,
            status: .authenticated,
            challengeKind: challengeKind,
            grantClassification: grantClassification,
            appBundleID: req.appBundleID,
            destination: destination,
            accountMatch: "verified",
            resumeToken: minted?.token,
            resumeExpiresAt: minted?.expiresAt,
            readback: readback,
            receiptID: receiptID,
            callID: ctx.callID,
            attempt: ctx.attempt
        )
    }

    func finalizeFailure(
        sessionID: String,
        receiptID: String,
        req: AuthenticateRequest,
        capability: ProviderCapability,
        grantClassification: GrantClassification,
        challenges: [ChallengeKind],
        reason: RefusalReason,
        otpChannel: OTPChannel? = nil,
        messageCommitment: String? = nil,
        codeCommitment: String? = nil,
        singleSubmissionArmed: Bool = false,
        readback: ReadbackProof? = nil,
        cleanedUp: [String] = [],
        startedAt: Date,
        knownSecrets: [String] = [],
        retainedSurfaces: [TrackedSurface] = [],
        dispositionOverride: BlockerDisposition? = nil
    ) async -> ScopedAuthResult {
        let now = Date()
        let destination = capability.canonicalOrigin ?? capability.allowedOrigins.first ?? req.destination
        let trace = currentTrace(sessionID, singleSubmissionArmed: singleSubmissionArmed || codeCommitment != nil)
        let ctx = callContext(for: sessionID)
        var disposition = dispositionOverride ?? Self.classifyFailure(
            reason: reason,
            effectPossible: trace.effect,
            stage: trace.stage,
            transientHint: trace.transientHint,
            attempt: ctx.attempt,
            maxAttempts: Self.maxTransientAttempts
        )
        // A possible external effect with no authoritative outcome is NEVER recorded as a plain
        // failure: hold it as `verifying` for readback-only continuation, keeping the lock.
        if disposition.blockerClass == .ambiguousResult, disposition.retrySafety == .readbackOnly,
           reason != .cancelled, !isSessionCancelled(sessionID) {
            return await holdAmbiguousSession(
                sessionID: sessionID,
                receiptID: receiptID,
                req: req,
                capability: capability,
                grantClassification: grantClassification,
                challenges: challenges,
                otpChannel: otpChannel,
                messageCommitment: messageCommitment,
                codeCommitment: codeCommitment,
                singleSubmissionArmed: singleSubmissionArmed,
                readback: readback,
                cleanedUp: cleanedUp,
                retainedSurfaces: retainedSurfaces,
                startedAt: startedAt,
                knownSecrets: knownSecrets,
                disposition: disposition
            )
        }
        // Not held for reconciliation: every task-owned surface closes now.
        var cleaned = cleanedUp
        if !retainedSurfaces.isEmpty {
            activeTrackedSurfaces.removeValue(forKey: sessionID)
            await cleanupSurfaces(retainedSurfaces)
            for surface in retainedSurfaces where !cleaned.contains(surface.identifier) {
                cleaned.append(surface.identifier)
            }
        }
        let status: AuthSessionStatus = reason == .cancelled ? .cancelled : .failed
        // An idempotent call whose key was never reserved (e.g. refused before reservation) is
        // identified by that key, not by a side continuation.
        let unreservedKey = ctx.idempotencyScopeHash == nil
            && !(req.idempotencyKey?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        if disposition.retrySafety == .safeToRetrySameCall, unreservedKey {
            disposition.nextAction = .newAuthenticateCall
            disposition.detail += " This call's idempotency key was never reserved; repeat porter_authenticate with the SAME idempotency_key after retry_after_seconds."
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
            status: status,
            refusalReason: reason,
            otpChannel: otpChannel,
            messageCommitment: messageCommitment,
            codeCommitment: codeCommitment,
            singleSubmissionArmed: singleSubmissionArmed,
            readback: readback,
            cleanedUpSurfaces: cleaned,
            startedAt: PorterDateFormat.iso8601(startedAt),
            finishedAt: PorterDateFormat.iso8601(now),
            blocker: disposition,
            callID: ctx.callID,
            attempt: ctx.attempt
        )
        var continuation: (token: String, expiresAt: String)?
        do {
            try await vault.saveReceipt(receipt, knownSecrets: knownSecrets)
            releaseLocks(forSession: sessionID)
            if status == .failed, disposition.retrySafety == .safeToRetrySameCall, !unreservedKey {
                continuation = await mintContinuation(
                    sessionID: sessionID,
                    receiptID: receiptID,
                    req: req,
                    capability: capability,
                    expiresAt: now.addingTimeInterval(Self.transientContinuationTTL)
                )
            }
        } catch {
            // A failed terminal write is not proof that the external operation ended.
            // Keep the lock for explicit cancellation or later authoritative evidence.
            if disposition.retrySafety == .safeToRetrySameCall || disposition.retrySafety == .newCallAllowed {
                disposition.retrySafety = .observeOnly
                disposition.nextAction = .porterStatus
                disposition.detail += " The terminal receipt could not be persisted, so the destination stays reserved until porter_cancel or expiry."
            }
        }
        sessionTraces.removeValue(forKey: sessionID)
        callContexts.removeValue(forKey: sessionID)
        return ScopedAuthResult(
            sessionID: sessionID,
            status: status,
            challengeKind: challenges.last ?? .none,
            grantClassification: grantClassification,
            appBundleID: req.appBundleID,
            destination: destination,
            accountMatch: reason == .accountMismatch ? "mismatch_refused" : "unverified",
            readback: readback,
            receiptID: receiptID,
            refusalReason: reason,
            blocker: disposition,
            continuationToken: continuation?.token,
            continuationExpiresAt: continuation?.expiresAt,
            callID: ctx.callID,
            attempt: ctx.attempt
        )
    }

    // MARK: - Pending State Persistence (strictly redacted, 0700/0600)

    func pendingStateURL(sessionID: String) -> URL {
        vault.baseDirectory
            .appendingPathComponent("pending", isDirectory: true)
            .appendingPathComponent("\(sessionID).json")
    }

    @discardableResult
    func savePendingState(_ state: PendingChallengeState) -> Bool {
        let url = pendingStateURL(sessionID: state.sessionID)
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        do {
            let data = try JSONEncoder().encode(state)
            // Hard redaction invariant: abort disk write if any secret is detected.
            try PorterRedactor.assertRedacted(data)
            try data.write(to: url, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            return true
        } catch {
            return false
        }
    }

    func enrichDetectedAccount(_ obs: SurfaceObservation) async -> SurfaceObservation {
        guard let raw = obs.detectedAccountRaw?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return obs
        }
        var copy = obs
        let salt = await vault.salt
        let inferred = PorterVault.inferIdentifierKind(raw)
        let canonical = WebIdentifierReadbackVerifier.canonicalizeIdentifier(raw, kind: inferred)
        if copy.detectedAccountCommitment == nil {
            copy.detectedAccountCommitment = PorterRedactor.commitment(namespace: "acct", salt: salt, secret: canonical)
        }
        if copy.detectedAccountMask == nil {
            copy.detectedAccountMask = PorterRedactor.maskAccount(raw)
        }
        copy.detectedAccountRaw = nil
        return copy
    }

    func isPendingStateExpired(_ state: PendingChallengeState, now: Date = Date()) -> Bool {
        if let expStr = state.expiresAt, let exp = PorterDateFormat.parseISO8601(expStr) {
            return exp <= now
        }
        if let started = PorterDateFormat.parseISO8601(state.startedAt) {
            return now.timeIntervalSince(started) >= Self.defaultPendingTTL
        }
        return false
    }

    func expirePendingState(_ state: PendingChallengeState) async -> ScopedAuthResult {
        restoreContext(state)
        let sessionID = state.sessionID
        var surfacesToClose = state.trackedSurfaces
        if let active = activeTrackedSurfaces.removeValue(forKey: sessionID) {
            for surface in active where !surfacesToClose.contains(where: { $0.identifier == surface.identifier }) {
                surfacesToClose.append(surface)
            }
        }
        if !surfacesToClose.isEmpty {
            await cleanupSurfaces(surfacesToClose)
        }
        vault.keychain.deleteSecret(service: "local.porter.ephemeral.device", account: sessionID)
        deletePendingState(sessionID: sessionID)
        let capability = resolveCapability(destination: state.capabilityID, appBundleID: state.appBundleID)
        let req = AuthenticateRequest(
            callerAgent: state.callerAgent,
            destination: state.destination,
            appBundleID: state.appBundleID,
            accountAlias: state.accountAlias,
            intent: state.intent
        )
        let started = PorterDateFormat.parseISO8601(state.startedAt) ?? Date()
        return await finalizeFailure(
            sessionID: sessionID,
            receiptID: state.receiptID,
            req: req,
            capability: capability,
            grantClassification: state.grantClassification,
            challenges: state.challengesObserved,
            reason: .sessionExpired,
            singleSubmissionArmed: state.identifierSubmissionArmed,
            cleanedUp: surfacesToClose.map(\.identifier),
            startedAt: started
        )
    }

    func idempotencyScopeHash(
        req: AuthenticateRequest,
        capability: ProviderCapability,
        key: String
    ) async -> String {
        let salt = await vault.salt
        let canonicalDest = capability.canonicalOrigin ?? capability.allowedOrigins.first ?? req.destination
        let alias = req.accountAlias?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let payload = "\(req.callerAgent)|\(capability.id)|\(canonicalDest)|\(alias)|\(key)"
        return PorterRedactor.commitment(namespace: "idem", salt: salt, secret: payload)
            .replacingOccurrences(of: "sha256:", with: "")
    }

    func idempotencyFileURL(scopeHash: String) -> URL {
        vault.baseDirectory
            .appendingPathComponent("idempotency", isDirectory: true)
            .appendingPathComponent("\(scopeHash.prefix(32)).json")
    }

    /// Atomically publish a complete, private reservation using a same-directory
    /// hard link. Unlike an atomic overwrite, a link fails if the scope already exists.
    /// A crashed writer can leave only a harmless private staging file. The final name,
    /// once linked, always represents a reserved call and is never removed on uncertainty.
    func reserveIdempotencyRecord(_ record: IdempotencyRecord) -> Bool {
        let url = idempotencyFileURL(scopeHash: record.scopeHash)
        let dir = url.deletingLastPathComponent()
        let stage = dir.appendingPathComponent(".reserve-\(UUID().uuidString)")
        let fm = FileManager.default
        defer { try? fm.removeItem(at: stage) }
        do {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            let data = try JSONEncoder().encode(record)
            try PorterRedactor.assertRedacted(data)
            // The file is private even before contents are written.
            guard fm.createFile(atPath: stage.path, contents: nil, attributes: [.posixPermissions: 0o600]) else { return false }
            let handle = try FileHandle(forWritingTo: stage)
            do {
                try handle.write(contentsOf: data)
                try handle.synchronize()
                try handle.close()
            } catch {
                try? handle.close()
                throw error
            }
            try fm.linkItem(at: stage, to: url)
            return true
        } catch {
            return false
        }
    }

    func loadIdempotencyRecord(scopeHash: String) -> IdempotencyRecord? {
        guard let data = try? Data(contentsOf: idempotencyFileURL(scopeHash: scopeHash)) else { return nil }
        return try? JSONDecoder().decode(IdempotencyRecord.self, from: data)
    }

    func unresolvedIdempotentResult(
        _ record: IdempotencyRecord, reason: RefusalReason = .competingRequest
    ) -> ScopedAuthResult {
        // This is a non-executing observation, NOT a new terminal receipt. In particular,
        // a caller must not turn a lost receipt into permission to submit again.
        ScopedAuthResult(
            sessionID: record.sessionID,
            status: .failed,
            challengeKind: .none,
            grantClassification: .routineVerification,
            appBundleID: record.appBundleID,
            destination: record.destination,
            accountMatch: reason == .accountMismatch ? "mismatch_refused" : "in_progress_or_uncertain",
            receiptID: record.receiptID,
            refusalReason: reason,
            blocker: reason == .accountMismatch
                ? BlockerDisposition(
                    blockerClass: .policyRefusal,
                    stage: .reserved,
                    retrySafety: .doNotRetry,
                    nextAction: .fixBindingOrInputs,
                    externalEffectPossible: true,
                    detail: "The enrolled account behind this alias changed after the call was reserved; Porter will not retarget the call to a different account.",
                    underlyingReason: .accountMismatch
                )
                : BlockerDisposition(
                    blockerClass: .ambiguousResult,
                    stage: .reserved,
                    retrySafety: .observeOnly,
                    nextAction: .porterStatus,
                    externalEffectPossible: true,
                    detail: "This exact call is reserved without a terminal receipt: it is executing elsewhere or stopped after a possible external effect. Porter will not execute it again; poll porter_status, use porter_continue, or porter_cancel the session.",
                    underlyingReason: reason,
                    retryAfterSeconds: 5
                ),
            callID: record.callID ?? record.sessionID
        )
    }

    /// Recovers a prior same-call `authenticate(idempotencyKey:)` result across process restarts
    /// without triggering duplicate sign-ins, leaking raw resume tokens to disk, or bypassing
    /// cancellation finality, expiration, or immutable enrolled-account binding.
    func recoverIdempotentRequest(
        req: AuthenticateRequest,
        capability: ProviderCapability,
        scopeHash: String,
        expectedCommitment: String?
    ) async -> ScopedAuthResult? {
        guard let loadedRecord = loadIdempotencyRecord(scopeHash: scopeHash) else { return nil }
        let destination = capability.canonicalOrigin ?? capability.allowedOrigins.first ?? req.destination
        let safeID = #"^[A-Za-z0-9_-]{4,64}$"#
        guard loadedRecord.scopeHash == scopeHash,
              loadedRecord.sessionID.range(of: safeID, options: .regularExpression) != nil,
              loadedRecord.receiptID.range(of: safeID, options: .regularExpression) != nil,
              loadedRecord.callerAgent == req.callerAgent,
              loadedRecord.capabilityID == capability.id,
              loadedRecord.destination == destination,
              loadedRecord.accountAlias == req.accountAlias,
              loadedRecord.intent == req.intent,
              (loadedRecord.reservationVersion != nil
                  ? loadedRecord.appBundleID == req.appBundleID
                  : (req.appBundleID == nil || loadedRecord.appBundleID == req.appBundleID)) else {
            // Treat corrupt, conflicting or differently bound records as occupied. The
            // exclusive reservation cannot replace this entry even if it is unreadable.
            return nil
        }
        // Follow the bounded transient attempt chain of this same call, if any.
        let callID = loadedRecord.callID ?? loadedRecord.sessionID
        var record = loadedRecord
        var attempt = 1
        if let latest = latestAttemptRecord(callID: callID) {
            record.callID = callID
            record.sessionID = latest.sessionID
            record.receiptID = latest.receiptID
            attempt = latest.attempt
        }
        let binding = CallBinding(
            callID: callID,
            sessionID: record.sessionID,
            receiptID: record.receiptID,
            callerAgent: record.callerAgent,
            destination: record.destination,
            capabilityID: record.capabilityID,
            appBundleID: record.appBundleID,
            accountAlias: record.accountAlias,
            accountCommitment: record.accountCommitment,
            intent: record.intent,
            requestDestination: Self.sanitizedRequestDestination(req.destination, canonical: record.destination),
            idempotencyScopeHash: scopeHash,
            attempt: attempt
        )
        if isSessionCancelled(callID), !isSessionCancelled(record.sessionID) {
            markCrossProcessCancelled(sessionID: record.sessionID)
        }

        // 1. Cancellation finality: cancelled idempotent call stays cancelled after restart.
        if isSessionCancelled(record.sessionID) {
            if let pending = loadPendingState(sessionID: record.sessionID) {
                await cleanupSurfaces(pending.trackedSurfaces)
                deletePendingState(sessionID: record.sessionID)
            }
            vault.keychain.deleteSecret(service: "local.porter.ephemeral.device", account: record.sessionID)
            releaseLocks(forSession: record.sessionID)
            return ScopedAuthResult(
                sessionID: record.sessionID,
                status: .cancelled,
                challengeKind: .none,
                grantClassification: .routineVerification,
                appBundleID: record.appBundleID,
                destination: record.destination,
                accountMatch: "cancelled",
                receiptID: record.receiptID,
                refusalReason: .cancelled
            )
        }

        // 2. Active paused human_required challenge persisted on disk.
        if let state = loadPendingState(sessionID: record.sessionID) {
            guard state.sessionID == record.sessionID,
                  state.receiptID == record.receiptID,
                  state.callerAgent == record.callerAgent,
                  state.capabilityID == record.capabilityID,
                  state.destination == record.destination,
                  state.accountAlias == record.accountAlias,
                  state.intent == record.intent,
                  (state.status == .humanRequired || state.status == .verifying),
                  record.appBundleID == nil || state.appBundleID == record.appBundleID else {
                return unresolvedIdempotentResult(record)
            }
            if isPendingStateExpired(state) {
                return await expirePendingState(state)
            }
            if state.accountAlias != nil,
               expectedCommitment != state.accountCommitment {
                return await failRetargetedPendingState(state)
            }
            if record.accountAlias != nil,
               expectedCommitment != record.accountCommitment {
                return unresolvedIdempotentResult(record, reason: .accountMismatch)
            }
            // The idempotency scope already binds caller, capability, canonical origin and alias.
            let recoveredContinuation = await vault.recoverActiveContinuationToken(
                sessionID: state.sessionID, callerAgent: req.callerAgent
            )
            return ScopedAuthResult(
                sessionID: state.sessionID,
                status: state.status,
                challengeKind: state.challengeKind,
                grantClassification: state.grantClassification,
                appBundleID: state.appBundleID,
                destination: state.destination,
                accountMatch: state.accountCommitment != nil ? "matched" : "unspecified",
                preparedHumanStep: state.preparedHumanStep,
                readback: state.readback,
                receiptID: state.receiptID,
                refusalReason: state.refusalReason,
                blocker: state.blocker ?? pendingBlocker(state),
                continuationToken: recoveredContinuation?.token,
                continuationExpiresAt: recoveredContinuation?.expiresAt,
                callID: callID,
                attempt: attempt
            )
        }

        // 3. Persisted terminal receipt after restart.
        if let receipt = await vault.loadReceipt(id: record.receiptID),
           receipt.receiptID == record.receiptID,
           receipt.sessionID == record.sessionID,
           receipt.callerAgent == record.callerAgent,
           receipt.destination == record.destination,
           receipt.intent == record.intent,
           record.appBundleID == nil || receipt.appBundleID == record.appBundleID {
            if receipt.status == .cancelled {
                return ScopedAuthResult(
                    sessionID: receipt.sessionID,
                    status: .cancelled,
                    challengeKind: .none,
                    grantClassification: receipt.grantClassification,
                    appBundleID: receipt.appBundleID,
                    destination: receipt.destination,
                    accountMatch: "cancelled",
                    receiptID: receipt.receiptID,
                    refusalReason: .cancelled
                )
            }
            if receipt.status == .authenticated {
                guard receipt.readback?.verified == true else {
                    return unresolvedIdempotentResult(record)
                }
                if record.accountAlias != nil,
                   expectedCommitment != record.accountCommitment {
                    return ScopedAuthResult(
                        sessionID: receipt.sessionID,
                        status: .failed,
                        challengeKind: receipt.challengesObserved.last ?? .existingSession,
                        grantClassification: receipt.grantClassification,
                        appBundleID: receipt.appBundleID,
                        destination: receipt.destination,
                        accountMatch: "mismatch_refused",
                        receiptID: receipt.receiptID,
                        refusalReason: .accountMismatch
                    )
                }
                if let recoveredToken = await vault.recoverActiveResumeToken(
                    sessionID: receipt.sessionID,
                    callerAgent: req.callerAgent,
                    destination: receipt.destination
                ) {
                    guard let payload = await vault.validateResumeToken(
                        recoveredToken.token, callerAgent: req.callerAgent, destination: receipt.destination
                    ), payload.sessionID == record.sessionID,
                       payload.capabilityID == record.capabilityID,
                       payload.appBundleID == receipt.appBundleID,
                       (record.accountAlias == nil || payload.accountCommitment == record.accountCommitment),
                       (receipt.readback?.metadata["account_commitment"] == nil ||
                        receipt.readback?.metadata["account_commitment"] == payload.accountCommitment) else {
                        return unresolvedIdempotentResult(record, reason: .accountMismatch)
                    }
                    let recovered = ScopedAuthResult(
                        sessionID: receipt.sessionID,
                        status: .authenticated,
                        challengeKind: receipt.challengesObserved.last ?? .existingSession,
                        grantClassification: receipt.grantClassification,
                        appBundleID: receipt.appBundleID,
                        destination: receipt.destination,
                        accountMatch: "verified",
                        resumeToken: recoveredToken.token,
                        resumeExpiresAt: recoveredToken.expiresAt,
                        readback: receipt.readback,
                        receiptID: receipt.receiptID
                    )
                    // A cancellation racing token recovery still takes precedence.
                    if isSessionCancelled(record.sessionID) {
                        return ScopedAuthResult(
                            sessionID: record.sessionID, status: .cancelled,
                            challengeKind: .none, grantClassification: receipt.grantClassification,
                            appBundleID: receipt.appBundleID, destination: receipt.destination,
                            accountMatch: "cancelled", receiptID: record.receiptID,
                            refusalReason: .cancelled
                        )
                    }
                    return recovered
                }
                return ScopedAuthResult(
                    sessionID: receipt.sessionID,
                    status: .failed,
                    challengeKind: receipt.challengesObserved.last ?? .existingSession,
                    grantClassification: receipt.grantClassification,
                    appBundleID: receipt.appBundleID,
                    destination: receipt.destination,
                    accountMatch: "expired",
                    receiptID: receipt.receiptID,
                    refusalReason: .sessionExpired
                )
            }
            if receipt.status == .failed {
                // A transient failure before any external effect resumes the SAME call with its
                // next bounded attempt instead of replaying a stale failure or starting a new call.
                if receipt.blocker?.retrySafety == .safeToRetrySameCall {
                    return await startNextAttempt(binding)
                }
                return ScopedAuthResult(
                    sessionID: receipt.sessionID,
                    status: .failed,
                    challengeKind: receipt.challengesObserved.last ?? .none,
                    grantClassification: receipt.grantClassification,
                    appBundleID: receipt.appBundleID,
                    destination: receipt.destination,
                    accountMatch: receipt.refusalReason == .accountMismatch ? "mismatch_refused" : "unverified",
                    readback: receipt.readback,
                    receiptID: receipt.receiptID,
                    refusalReason: receipt.refusalReason,
                    blocker: receipt.blocker,
                    callID: callID,
                    attempt: attempt
                )
            }
        }

        // 4. A reservation without definitive evidence may be executing in this actor,
        // another process, or may have crashed after an external effect. Never erase it,
        // release its lock, or resubmit based on absence of a receipt.
        if record.accountAlias != nil, record.accountCommitment != expectedCommitment {
            return unresolvedIdempotentResult(record, reason: .accountMismatch)
        }
        return unresolvedIdempotentResult(record)
    }

    func failRetargetedPendingState(_ state: PendingChallengeState) async -> ScopedAuthResult {
        restoreContext(state)
        let sessionID = state.sessionID
        var surfacesToClose = state.trackedSurfaces
        if let active = activeTrackedSurfaces.removeValue(forKey: sessionID) {
            for surface in active where !surfacesToClose.contains(where: { $0.identifier == surface.identifier }) {
                surfacesToClose.append(surface)
            }
        }
        if !surfacesToClose.isEmpty {
            await cleanupSurfaces(surfacesToClose)
        }
        vault.keychain.deleteSecret(service: "local.porter.ephemeral.device", account: sessionID)
        deletePendingState(sessionID: sessionID)
        let capability = resolveCapability(destination: state.capabilityID, appBundleID: state.appBundleID)
        let req = AuthenticateRequest(
            callerAgent: state.callerAgent,
            destination: state.destination,
            appBundleID: state.appBundleID,
            accountAlias: state.accountAlias,
            intent: state.intent
        )
        let started = PorterDateFormat.parseISO8601(state.startedAt) ?? Date()
        return await finalizeFailure(
            sessionID: sessionID,
            receiptID: state.receiptID,
            req: req,
            capability: capability,
            grantClassification: state.grantClassification,
            challenges: state.challengesObserved,
            reason: .accountMismatch,
            singleSubmissionArmed: state.identifierSubmissionArmed,
            cleanedUp: surfacesToClose.map(\.identifier),
            startedAt: started
        )
    }

    func lockFileURL(for lockKey: String) -> URL {
        let hash = PorterRedactor.commitment(namespace: "lock", salt: "porter-lock-v1", secret: lockKey)
            .replacingOccurrences(of: "sha256:", with: "")
        return vault.baseDirectory
            .appendingPathComponent("locks", isDirectory: true)
            .appendingPathComponent("\(hash.prefix(32)).lock")
    }

    func readLockOwner(_ url: URL) -> String? {
        (try? String(contentsOf: url, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// This permanent sidecar serializes ONLY short local file mutations. Never hold
    /// it across an await or unlink the guard inode. This lets a stale-owner comparison
    /// and deletion happen atomically relative to every new owner.
    func withDestinationFileGuard(_ url: URL, _ body: () -> Bool) -> Bool {
        #if os(macOS)
        let guardURL = url.appendingPathExtension("guard")
        let fd = open(guardURL.path, O_CREAT | O_RDWR, 0o600)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        guard flock(fd, LOCK_EX) == 0 else { return false }
        defer { _ = flock(fd, LOCK_UN) }
        #endif
        return body()
    }

    func removeOwnedLock(_ url: URL, sessionID: String) {
        _ = withDestinationFileGuard(url) {
            guard readLockOwner(url) == sessionID else { return false }
            do {
                try FileManager.default.removeItem(at: url)
                return true
            } catch {
                return false
            }
        }
    }

    func acquireCrossProcessLock(lockKey: String, sessionID: String) async -> Bool {
        let url = lockFileURL(for: lockKey)
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        } catch {
            return false
        }
        // Reclaim only after recorded cancellation, expired pending state, or a
        // terminal receipt. Age alone cannot establish that an external effect ended.
        if let owner = readLockOwner(url), !owner.isEmpty {
            if isSessionCancelled(owner) {
                removeOwnedLock(url, sessionID: owner)
            } else if let pending = loadPendingState(sessionID: owner) {
                if isPendingStateExpired(pending) {
                    _ = await expirePendingState(pending)
                }
            } else if let priorReceipt = await vault.listReceipts().first(where: { $0.sessionID == owner }),
                      priorReceipt.status == .authenticated || priorReceipt.status == .failed || priorReceipt.status == .cancelled {
                removeOwnedLock(url, sessionID: owner)
            }
        }
        return withDestinationFileGuard(url) {
            #if os(macOS)
            let fd = open(url.path, O_CREAT | O_EXCL | O_WRONLY, 0o600)
            guard fd >= 0 else { return false }
            let body = Data(sessionID.utf8)
            let written = body.withUnsafeBytes { write(fd, $0.baseAddress, $0.count) }
            let synced = written == body.count && fsync(fd) == 0
            close(fd)
            if !synced {
                // We own the guard and haven't performed a provider action.
                try? FileManager.default.removeItem(at: url)
                return false
            }
            #endif
            return true
        }
    }

    func releaseLocks(forSession sessionID: String) {
        activeDestinationLocks = activeDestinationLocks.filter { $0.value != sessionID }
        let dir = vault.baseDirectory.appendingPathComponent("locks", isDirectory: true)
        guard let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else { return }
        for f in files where f.pathExtension == "lock" {
            // The second comparison inside the guard prevents a competing reclaimer
            // from removing a newer owner's lock.
            if readLockOwner(f) == sessionID {
                removeOwnedLock(f, sessionID: sessionID)
            }
        }
    }

    func cancelMarkerURL(sessionID: String) -> URL {
        vault.baseDirectory
            .appendingPathComponent("cancelled", isDirectory: true)
            .appendingPathComponent("\(sessionID).cancel")
    }

    func markCrossProcessCancelled(sessionID: String) {
        guard sessionID.range(of: #"^[A-Za-z0-9_-]{4,64}$"#, options: .regularExpression) != nil else { return }
        let url = cancelMarkerURL(sessionID: sessionID)
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try? Data("cancelled".utf8).write(to: url, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    func isSessionCancelled(_ sessionID: String) -> Bool {
        if cancelledSessions.contains(sessionID) { return true }
        return FileManager.default.fileExists(atPath: cancelMarkerURL(sessionID: sessionID).path)
    }

    func loadPendingState(sessionID: String) -> PendingChallengeState? {
        guard sessionID.range(of: #"^[A-Za-z0-9_-]{4,64}$"#, options: .regularExpression) != nil else { return nil }
        guard let data = try? Data(contentsOf: pendingStateURL(sessionID: sessionID)) else { return nil }
        return try? JSONDecoder().decode(PendingChallengeState.self, from: data)
    }

    func deletePendingState(sessionID: String) {
        try? FileManager.default.removeItem(at: pendingStateURL(sessionID: sessionID))
    }
}
