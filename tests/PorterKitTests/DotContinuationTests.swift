import Foundation
import Testing
import LimitBarKit
@testable import PorterKit

private actor TransientFixtureDriver: SurfaceDriverProtocol {
    let observation: SurfaceObservation
    private(set) var opens = 0
    private(set) var closes = 0
    private(set) var fills = 0
    private(set) var clicks = 0
    let failCount: Int
    init(observation: SurfaceObservation, failCount: Int) { self.observation = observation; self.failCount = failCount }
    func inspectActiveSurface(appBundleID: String?, destination: String) async -> SurfaceObservation { observation }
    func fillField(observation: SurfaceObservation, roleHint: String, value: String) async throws -> String { fills += 1; return "fixture" }
    func clickButton(observation: SurfaceObservation, labelKeywords: [String]) async throws { clicks += 1 }
    func openBrowserTab(url: String, incognito: Bool) async throws -> TrackedSurface {
        opens += 1
        if opens <= failCount { throw NSError(domain: "synthetic-browser", code: 1) }
        return TrackedSurface(kind: "chrome_tab", identifier: "fixture-tab-\(opens)", windowID: opens, tabID: opens)
    }
    func closeTrackedSurface(_ surface: TrackedSurface) async { closes += 1 }
    func observeTrackedSurface(_ surface: TrackedSurface) async -> SurfaceObservation { observation }
}
private actor GatedRoomiesFixture: RoomiesAdapterProtocol {
    private(set) var reconnects = 0
    private(set) var waits = 0
    private var gate: CheckedContinuation<Void,Never>?
    private var released = false
    func readStatus(vendor: PorterWebVendor) async -> RoomiesCacheReading { .init(vendor: vendor.rawValue,state:"expired",measuredAt:"2026-12-31T00:00:00Z") }
    func triggerReconnect(vendor: PorterWebVendor) async throws { reconnects += 1 }
    func waitForFreshReadback(vendor: PorterWebVendor,previousMeasuredAt: String?,timeout: TimeInterval) async -> ReadbackProof {
        waits += 1
        if waits == 1 { return .init(verified:false,surface:"fixture",statusSummary:"timeout") }
        if waits == 2 && !released { await withCheckedContinuation { gate=$0 } }
        return .init(verified:true,surface:"roomies_state_web",statusSummary:"ok",measuredAt:"2027-01-01T18:00:00Z")
    }
    func release() { released=true;gate?.resume();gate=nil }
}
@Suite("Dot continuation independent acceptance")
struct DotContinuationTests {
    private let observation = SurfaceObservation(appBundleID:"fixture.browser",appName:"Fixture",windowTitle:"Account Settings",urlOrigin:"https://openrouter.ai",urlPath:"/settings",pageText:"Manage account Sign out",elements:[SurfaceElement(role:"AXStaticText",label:"Signed in as owner@example.invalid",inWebContent:true)])
    private let web = AuthenticateRequest(callerAgent:"fixture-agent",destination:"web.openrouter",accountAlias:"fixture",idempotencyKey:"fixture-call")
    private let muse = AuthenticateRequest(callerAgent:"fixture-agent",destination:"https://muse.ai",appBundleID:"io.github.dancik.limitbar",intent:.recoverSession,idempotencyKey:"muse-call")
    private func vault(_ dir: URL) async throws -> PorterVault {
        let v=PorterVault(baseDirectory:dir,keychain:InMemoryKeychainStore());_ = try await v.enrollAccount(alias:"fixture",kind:"email",rawIdentifier:"owner@example.invalid");return v
    }
    @Test func brokerCapabilitiesAndNoOwnerApproval() async throws {
        let dir=makeTempPorterDir();defer{try? FileManager.default.removeItem(at:dir)}
        let v=try await vault(dir);let e=PorterEngine(vault:v,otpBroker:OTPBroker(salt:await v.salt));let server=PorterMCPServer(engine:e)
        let hello=try #require(await server.handleLine(#"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{}}"#));#expect(hello.contains("1.1.0"))
        let list=try #require(await server.handleLine(#"{"jsonrpc":"2.0","id":2,"method":"tools/list","params":{}}"#));#expect(list.contains("porter_continue"));#expect(!list.contains("owner_approve"))
    }
    @Test func roomiesAmbiguousRecoveryIsBoundWithoutDuplicateReconnect() async throws {
        let dir=makeTempPorterDir();defer{try? FileManager.default.removeItem(at:dir)};let v=try await vault(dir)
        let adapter=FakeRoomiesAdapter(reading:.init(vendor:"muse",state:"expired",measuredAt:"2026-12-31T00:00:00Z"),readback:.init(verified:false,surface:"fixture",statusSummary:"timeout"))
        let first=PorterEngine(vault:v,otpBroker:OTPBroker(salt:await v.salt),roomiesAdapter:adapter)
        let begun=await first.authenticate(muse);#expect(begun.status == .verifying);#expect(begun.blocker?.retrySafety == .readbackOnly);let token=try #require(begun.continuationToken)
        let next=PorterEngine(vault:v,otpBroker:OTPBroker(salt:await v.salt),roomiesAdapter:adapter)
        let repeated=await next.authenticate(muse);#expect(repeated.sessionID==begun.sessionID);#expect(repeated.status == .verifying);#expect(adapter.reconnectCount==1)
        let wrongCaller=await next.continueSession(token:token,callerAgent:"other-agent",destination:"https://muse.ai",maxWaitSeconds:1);#expect(wrongCaller.refusalReason == .callerMismatch);#expect(wrongCaller.sessionID != begun.sessionID)
        let wrongDest=await next.continueSession(token:token,callerAgent:"fixture-agent",destination:"https://ring.com",maxWaitSeconds:1);#expect(wrongDest.refusalReason == .destinationMismatch)
        let wrongSession=await next.continueSession(token:token,callerAgent:"fixture-agent",destination:"https://muse.ai",sessionID:"prt_ses_wrong",maxWaitSeconds:1);#expect(wrongSession.refusalReason == .continuationInvalid)
        let tamper=await next.continueSession(token:token+"bad",callerAgent:"fixture-agent",maxWaitSeconds:1);#expect(tamper.refusalReason == .continuationInvalid)
        adapter.readback = .init(verified:true,surface:"roomies_state_web",statusSummary:"ok",measuredAt:"2027-01-01T18:00:00Z")
        let done=await next.continueSession(token:token,callerAgent:"fixture-agent",destination:"https://muse.ai",maxWaitSeconds:1);#expect(done.status == .authenticated);#expect(done.sessionID==begun.sessionID);#expect(done.receiptID==begun.receiptID);#expect(done.resumeToken != nil);#expect(adapter.reconnectCount==1)
        let again=await next.continueSession(token:token,callerAgent:"fixture-agent",destination:"https://muse.ai",maxWaitSeconds:1);#expect(again.status == .authenticated);#expect(again.sessionID==done.sessionID);#expect(adapter.reconnectCount==1)
        for file in [dir.appendingPathComponent("continuations.json"),dir.appendingPathComponent("receipts/\(done.receiptID).json")] { let d=try Data(contentsOf:file);try PorterRedactor.assertRedacted(d);#expect(!String(decoding:d,as:UTF8.self).contains(token)) }
    }
    @Test func transientBeforeEffectRetriesSameLogicalCallAndStopsAtThree() async throws {
        for failureCount in [1,3] {
            let dir=makeTempPorterDir();defer{try? FileManager.default.removeItem(at:dir)};let v=try await vault(dir)
            let driver=TransientFixtureDriver(observation:observation,failCount:failureCount);let e=PorterEngine(vault:v,otpBroker:OTPBroker(salt:await v.salt),surfaceDriver:driver)
            let first=await e.authenticate(web);#expect(first.status == .failed);#expect(first.blocker?.retrySafety == .safeToRetrySameCall);#expect(first.blocker?.externalEffectPossible==false)
            var outcome=first
            for _ in 0..<2 { if let t=outcome.continuationToken { outcome=await e.continueSession(token:t,callerAgent:"fixture-agent",destination:"https://openrouter.ai",maxWaitSeconds:1) } }
            #expect(outcome.callID==first.callID);#expect(await driver.fills==0);#expect(await driver.clicks==0)
            if failureCount==1 { #expect(outcome.status == .authenticated);#expect(await driver.opens==2);#expect(await driver.closes==1) }
            else { #expect(outcome.status == .failed);#expect(outcome.blocker?.retrySafety == .newCallAllowed);#expect(outcome.continuationToken == nil);#expect(await driver.opens==3) }
        }
    }
    @Test func overlappingContinuationReadbackIsSingleFlight() async throws {
        let dir=makeTempPorterDir();defer{try? FileManager.default.removeItem(at:dir)};let v=try await vault(dir)
        let driver=GatedRoomiesFixture();let e=PorterEngine(vault:v,otpBroker:OTPBroker(salt:await v.salt),roomiesAdapter:driver)
        let first=await e.authenticate(muse);let token=try #require(first.continuationToken)
        let task=Task { await e.continueSession(token:token,callerAgent:"fixture-agent",maxWaitSeconds:2) }
        for _ in 0..<100 { if await driver.waits==2 { break };try await Task.sleep(for:.milliseconds(10)) }
        guard await driver.waits==2 else { await driver.release();_ = await task.value;Issue.record("continuation did not reach readback gate");return }
        let second=await e.continueSession(token:token,callerAgent:"fixture-agent",maxWaitSeconds:1);#expect(second.blocker?.retrySafety == .observeOnly);#expect(await driver.waits==2)
        await driver.release();let done=await task.value;#expect(done.status == .authenticated);#expect(await driver.reconnects==1)
    }
    @Test func cancelAmbiguousRoomiesPreventsAllSubsequentRecoveryEffects() async throws {
        let dir=makeTempPorterDir();defer{try? FileManager.default.removeItem(at:dir)};let v=try await vault(dir)
        let adapter=FakeRoomiesAdapter(reading:.init(vendor:"muse",state:"expired",measuredAt:"2026-12-31T00:00:00Z"),readback:.init(verified:false,surface:"fixture",statusSummary:"timeout"))
        let e=PorterEngine(vault:v,otpBroker:OTPBroker(salt:await v.salt),roomiesAdapter:adapter)
        let start=await e.authenticate(muse);let t=try #require(start.continuationToken);#expect(start.status == .verifying)
        let cancelled=await e.cancel(sessionID:start.sessionID);#expect(cancelled.status == .cancelled);#expect(cancelled.blocker?.retrySafety == .verifyBeforeNewCall)
        adapter.readback = .init(verified:true,surface:"roomies_state_web",statusSummary:"ok",measuredAt:"2027-01-01T18:00:00Z")
        let later=await e.continueSession(token:t,callerAgent:"fixture-agent",destination:"https://muse.ai",maxWaitSeconds:1);#expect(later.status == .cancelled);#expect(adapter.reconnectCount==1);#expect(later.resumeToken==nil)
    }
    @Test func retargetedAliasRefusesAgentContinuationAndCleansOwnedTab() async throws {
        let dir=makeTempPorterDir();defer{try? FileManager.default.removeItem(at:dir)};let v=try await vault(dir)
        let o=SurfaceObservation(appBundleID:"fixture.browser",appName:"Fixture",windowTitle:"Use your passkey",urlOrigin:"https://openrouter.ai",urlPath:"/sign-in",pageText:"Use your passkey Touch ID",elements:[])
        let driver=FakeSurfaceDriver(observations:[o]);let e=PorterEngine(vault:v,otpBroker:OTPBroker(salt:await v.salt),surfaceDriver:driver)
        let paused=await e.authenticate(web);#expect(paused.status == .humanRequired);let t=try #require(paused.continuationToken)
        _=try await v.enrollAccount(alias:"fixture",kind:"email",rawIdentifier:"other@example.invalid")
        let got=await e.continueSession(token:t,callerAgent:"fixture-agent",destination:"https://openrouter.ai",maxWaitSeconds:1)
        #expect(got.refusalReason == .accountMismatch);#expect(got.resumeToken == nil);#expect(driver.clickLog.isEmpty);#expect(driver.closedTabs.count==1)
    }
    @Test func expiredContinuationWithWrongExpectedSessionCannotMutateBoundSession() async throws {
        let dir=makeTempPorterDir();defer{try? FileManager.default.removeItem(at:dir)};let v=try await vault(dir)
        let o=SurfaceObservation(appBundleID:"fixture.browser",appName:"Fixture",windowTitle:"Use your passkey",urlOrigin:"https://openrouter.ai",urlPath:"/sign-in",pageText:"Use your passkey Touch ID",elements:[])
        let driver=FakeSurfaceDriver(observations:[o]);let e=PorterEngine(vault:v,otpBroker:OTPBroker(salt:await v.salt),surfaceDriver:driver)
        let paused=await e.authenticate(web);let t=try #require(paused.continuationToken);let p:ContinuationTokenPayload
        switch await v.validateContinuationToken(t,callerAgent:"fixture-agent",destination:"https://openrouter.ai") {
        case .valid(let value):p=value
        default:Issue.record("fixture could not recover valid token payload");return
        }
        let expired=try await v.mintContinuationToken(sessionID:p.sessionID,receiptID:p.receiptID,callID:p.callID,callerAgent:p.callerAgent,destination:p.destination,capabilityID:p.capabilityID,appBundleID:p.appBundleID,accountAlias:p.accountAlias,accountCommitment:p.accountCommitment,intent:p.intent,requestDestination:p.requestDestination,idempotencyScopeHash:p.idempotencyScopeHash,attempt:p.attempt,expiresAt:Date().addingTimeInterval(-1))
        let got=await e.continueSession(token:expired.token,callerAgent:"fixture-agent",destination:"https://openrouter.ai",sessionID:"prt_ses_wrong",maxWaitSeconds:1)
        #expect(got.refusalReason == .continuationInvalid);#expect(got.sessionID != paused.sessionID);#expect(driver.closedTabs.isEmpty);let state=await e.status(sessionID:paused.sessionID);#expect(state?.status == .humanRequired)
        _=await e.cancel(sessionID:paused.sessionID)
    }

}
