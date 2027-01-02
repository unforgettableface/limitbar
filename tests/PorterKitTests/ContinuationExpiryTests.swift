import Foundation
import Testing
@testable import PorterKit

@Suite("Scoped continuation expiry binding")
struct ContinuationExpiryTests {
    @Test func expiryCannotMutateOrRevealAnotherSessionAndRequiresExpiredPendingState() async throws {
        let dir = makeTempPorterDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let vault = PorterVault(baseDirectory: dir, keychain: InMemoryKeychainStore())
        _ = try await vault.enrollAccount(alias: "fixture", kind: "email", rawIdentifier: "owner@example.invalid")
        let observation = SurfaceObservation(appBundleID: "fixture.browser", appName: "Fixture", windowTitle: "Use your passkey", urlOrigin: "https://openrouter.ai", urlPath: "/sign-in", pageText: "Use your passkey Touch ID", elements: [])
        let driver = FakeSurfaceDriver(observations: [observation])
        let engine = PorterEngine(vault: vault, otpBroker: OTPBroker(salt: await vault.salt), surfaceDriver: driver)
        let request = AuthenticateRequest(callerAgent: "fixture-agent", destination: "web.openrouter", accountAlias: "fixture", idempotencyKey: "fixture-expiry")
        let paused = await engine.authenticate(request)
        #expect(paused.status == .humanRequired)
        let valid = try #require(paused.continuationToken)
        let p: ContinuationTokenPayload
        switch await vault.validateContinuationToken(valid, callerAgent: "fixture-agent", destination: "https://openrouter.ai") {
        case .valid(let payload): p = payload
        default: Issue.record("Could not recover fixture token"); return
        }
        let expired = try await vault.mintContinuationToken(sessionID: p.sessionID, receiptID: p.receiptID, callID: p.callID, callerAgent: p.callerAgent, destination: p.destination, capabilityID: p.capabilityID, appBundleID: p.appBundleID, accountAlias: p.accountAlias, accountCommitment: p.accountCommitment, intent: p.intent, requestDestination: p.requestDestination, idempotencyScopeHash: p.idempotencyScopeHash, attempt: p.attempt, expiresAt: Date().addingTimeInterval(-1))
        for token in [valid, expired.token] {
            let wrong = await engine.continueSession(token: token, callerAgent: p.callerAgent, destination: p.destination, sessionID: "prt_ses_wrong", maxWaitSeconds: 1)
            #expect(wrong.refusalReason == .continuationInvalid)
            #expect(wrong.sessionID != paused.sessionID)
            #expect(wrong.receiptID != paused.receiptID)
        }
        let wrongOrigin = await engine.continueSession(token: expired.token, callerAgent: p.callerAgent, destination: "https://ring.com", sessionID: paused.sessionID, maxWaitSeconds: 1)
        #expect(wrongOrigin.refusalReason == .destinationMismatch)
        #expect(wrongOrigin.sessionID != paused.sessionID)
        let early = await engine.continueSession(token: expired.token, callerAgent: p.callerAgent, destination: p.destination, sessionID: paused.sessionID, maxWaitSeconds: 1)
        #expect(early.refusalReason == .sessionExpired)
        #expect(driver.closedTabs.isEmpty)
        #expect(await engine.status(sessionID: paused.sessionID)?.status == .humanRequired)
        var pending = try #require(await engine.loadPendingState(sessionID: paused.sessionID))
        pending.expiresAt = PorterDateFormat.iso8601(Date().addingTimeInterval(-60))
        #expect(await engine.savePendingState(pending))
        let matching = await engine.continueSession(token: expired.token, callerAgent: p.callerAgent, destination: p.destination, sessionID: paused.sessionID, maxWaitSeconds: 1)
        #expect(matching.refusalReason == .sessionExpired)
        #expect(matching.sessionID == paused.sessionID)
        #expect(driver.closedTabs.count == 1)
        let terminalWrong = await engine.continueSession(token: expired.token, callerAgent: p.callerAgent, destination: p.destination, sessionID: "prt_ses_wrong", maxWaitSeconds: 1)
        #expect(terminalWrong.refusalReason == .continuationInvalid)
        #expect(terminalWrong.sessionID != paused.sessionID)
        let terminal = await engine.continueSession(token: expired.token, callerAgent: p.callerAgent, destination: p.destination, sessionID: paused.sessionID, maxWaitSeconds: 1)
        #expect(terminal.sessionID == paused.sessionID)
        #expect(terminal.refusalReason == .sessionExpired)
        #expect(driver.closedTabs.count == 1)
        #expect(driver.clickLog.isEmpty)
    }
}
