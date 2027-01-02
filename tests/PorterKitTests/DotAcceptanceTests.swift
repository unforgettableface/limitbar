import Foundation
import Testing
@testable import PorterKit

@Suite("Dot exact preserved candidate independent acceptance")
struct DotAcceptanceTests {
    @Test func refusesExpectedEmailInUnrelatedPageText() {
        let a = OpenRouterWebAdapter(), salt = "fixture", good = "owner@example.invalid"
        let expected = PorterRedactor.commitment(namespace: "acct", salt: salt, secret: good)
        let o = SurfaceObservation(appBundleID: "fixture.browser", appName: "Fixture", windowTitle: "Account Settings", urlOrigin: "https://openrouter.ai", urlPath: "/settings", pageText: "Manage account Sign out", elements: [
            SurfaceElement(role: "AXStaticText", label: "Billing contact "+good, inWebContent: true),
            SurfaceElement(role: "AXStaticText", label: "Signed in as different@example.invalid", inWebContent: true)
        ])
        #expect(!a.verifyAuthenticatedReadback(observation: o, expectedAccountCommitment: expected, salt: salt).verified)
    }
    @Test func boundAuthenticationSameCallAfterEngineRestartDoesNotOpenNewTab() async throws {
        let dir = makeTempPorterDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let vault = PorterVault(baseDirectory: dir, keychain: InMemoryKeychainStore())
        _ = try await vault.enrollAccount(alias: "fixture-account", kind: "email", rawIdentifier: "owner@example.invalid")
        let o = SurfaceObservation(appBundleID: "fixture.browser", appName: "Fixture", windowTitle: "Account Settings", urlOrigin: "https://openrouter.ai", urlPath: "/settings", pageText: "Manage account Sign out", elements: [SurfaceElement(role: "AXStaticText", label: "Signed in as owner@example.invalid", inWebContent: true)])
        let firstDriver = FakeSurfaceDriver(observations: [o])
        let first = PorterEngine(vault: vault, otpBroker: OTPBroker(salt: await vault.salt), surfaceDriver: firstDriver)
        let req = AuthenticateRequest(callerAgent: "fixture-agent", destination: "web.openrouter", accountAlias: "fixture-account", idempotencyKey: "same-call")
        let result = await first.authenticate(req)
        #expect(result.status == .authenticated)
        let secondDriver = FakeSurfaceDriver(observations: [o])
        let second = PorterEngine(vault: vault, otpBroker: OTPBroker(salt: await vault.salt), surfaceDriver: secondDriver)
        let retry = await second.authenticate(req)
        #expect(retry.sessionID == result.sessionID)
        #expect(retry.status == .authenticated)
        #expect(secondDriver.openedTabs.isEmpty)
    }
}

@Suite("Dot repair independent lifecycle and identity")
struct DotRepairAcceptanceTests {
    @Test func explicitIdentityMustBeUniqueAndInsideWebContent() {
        let adapter = OpenRouterWebAdapter(), salt = "synthetic"
        let account = "owner@example.invalid"
        let expected = PorterRedactor.commitment(namespace: "acct", salt: salt, secret: account)
        func check(_ els: [SurfaceElement], page: String = "Manage account Sign out") -> Bool {
            let o = SurfaceObservation(appBundleID: "fixture.browser", appName: "Fixture", windowTitle: "Account Settings", urlOrigin: "https://openrouter.ai", urlPath: "/settings", pageText: page, elements: els)
            return adapter.verifyAuthenticatedReadback(observation: o, expectedAccountCommitment: expected, salt: salt).verified
        }
        let matching = SurfaceElement(role: "AXStaticText", label: "Signed in as "+account, inWebContent: true)
        let wrong = SurfaceElement(role: "AXStaticText", label: "Signed in as wrong@example.invalid", inWebContent: true)
        #expect(check([matching]))
        #expect(!check([matching, wrong]))
        #expect(!check([wrong, SurfaceElement(role: "AXStaticText", label: "Billing contact "+account, inWebContent: true)]))
        #expect(!check([SurfaceElement(role: "AXStaticText", label: "Signed in as "+account, inWebContent: false)]))
        #expect(!check([SurfaceElement(role: "AXTextField", label: "Email", value: account, inWebContent: true)], page: "Manage account Sign out Signed in as "+account))
    }

    @Test func pendingSameCallRecoveryCancellationAndExpiryAcrossEngines() async throws {
        for expire in [false,true] {
            let dir = makeTempPorterDir(); defer { try? FileManager.default.removeItem(at: dir) }
            let vault = PorterVault(baseDirectory: dir, keychain: InMemoryKeychainStore())
            _ = try await vault.enrollAccount(alias: "fixture-account", kind: "email", rawIdentifier: "owner@example.invalid")
            let o = SurfaceObservation(appBundleID: "fixture.browser", appName: "Fixture", windowTitle: "Use your passkey", urlOrigin: "https://openrouter.ai", urlPath: "/sign-in", pageText: "Use your passkey Touch ID", elements: [])
            let firstDriver = FakeSurfaceDriver(observations: [o])
            let first = PorterEngine(vault: vault, otpBroker: OTPBroker(salt: await vault.salt), surfaceDriver: firstDriver)
            let req = AuthenticateRequest(callerAgent: "fixture-agent", destination: "web.openrouter", accountAlias: "fixture-account", idempotencyKey: "one")
            let paused = await first.authenticate(req)
            #expect(paused.status == .humanRequired)
            #expect(firstDriver.openedTabs.count == 1 && firstDriver.clickLog.isEmpty)
            let nextDriver = FakeSurfaceDriver(observations: [o])
            let next = PorterEngine(vault: vault, otpBroker: OTPBroker(salt: await vault.salt), surfaceDriver: nextDriver)
            let again = await next.authenticate(req)
            #expect(again.sessionID == paused.sessionID && again.status == .humanRequired)
            #expect(nextDriver.openedTabs.isEmpty)
            if expire {
                let p = dir.appendingPathComponent("pending").appendingPathComponent(paused.sessionID+".json")
                var state = try JSONDecoder().decode(PendingChallengeState.self, from: Data(contentsOf: p))
                state.expiresAt = "2000-01-01T00:00:00Z"
                try JSONEncoder().encode(state).write(to: p)
                let result = await next.status(sessionID: paused.sessionID)
                #expect(result?.refusalReason == .sessionExpired)
                #expect(!FileManager.default.fileExists(atPath: p.path))
            } else {
                let result = await next.cancel(sessionID: paused.sessionID)
                #expect(result.status == .cancelled)
                let third = PorterEngine(vault: vault, otpBroker: OTPBroker(salt: await vault.salt), surfaceDriver: nextDriver)
                let retry = await third.authenticate(req)
                #expect(retry.status == .cancelled && retry.sessionID == paused.sessionID)
                #expect(retry.resumeToken == nil)
                #expect(nextDriver.openedTabs.isEmpty)
            }
            #expect(nextDriver.closedTabs.count == 1)
        }
    }
}

private actor GatedSyntheticDriver: SurfaceDriverProtocol {
    let observation:SurfaceObservation
    var opens=0
    var gate:CheckedContinuation<Void,Never>?
    init(_ observation:SurfaceObservation) { self.observation=observation }
    func inspectActiveSurface(appBundleID:String?,destination:String) async -> SurfaceObservation { observation }
    func fillField(observation:SurfaceObservation,roleHint:String,value:String) async throws -> String { "fixture-field" }
    func clickButton(observation:SurfaceObservation,labelKeywords:[String]) async throws {}
    func openBrowserTab(url:String,incognito:Bool) async throws -> TrackedSurface {
        opens += 1; let sequence=opens
        if sequence==1 { await withCheckedContinuation { gate=$0 } }
        return TrackedSurface(kind:"chrome_tab",identifier:"synthetic-gated-\(sequence)",windowID:sequence,tabID:sequence)
    }
    func closeTrackedSurface(_ surface:TrackedSurface) async {}
    func observeTrackedSurface(_ surface:TrackedSurface) async -> SurfaceObservation { observation }
    func release() { gate?.resume();gate=nil }
}

@Suite("Dot repeated receipts and in-flight concurrency")
struct DotPorterRaceTests {
    @Test func concurrentSameCallMustNotReopenWhileOriginalIsInFlight() async throws {
        let dir=makeTempPorterDir();defer{try? FileManager.default.removeItem(at:dir)}
        let vault=PorterVault(baseDirectory:dir,keychain:InMemoryKeychainStore())
        _=try await vault.enrollAccount(alias:"fixture-account",kind:"email",rawIdentifier:"owner@example.invalid")
        let o=SurfaceObservation(appBundleID:"fixture.browser",appName:"Fixture",windowTitle:"Account Settings",urlOrigin:"https://openrouter.ai",urlPath:"/settings",pageText:"Manage account Sign out",elements:[SurfaceElement(role:"AXStaticText",label:"Signed in as owner@example.invalid",inWebContent:true)])
        let driver=GatedSyntheticDriver(o)
        let e=PorterEngine(vault:vault,otpBroker:OTPBroker(salt:await vault.salt),surfaceDriver:driver)
        let req=AuthenticateRequest(callerAgent:"fixture-agent",destination:"web.openrouter",accountAlias:"fixture-account",idempotencyKey:"in-flight")
        let first=Task { await e.authenticate(req) }
        for _ in 0..<100 { if await driver.opens>=1 { break }; try await Task.sleep(for:.milliseconds(10)) }
        let didOpen=await driver.opens
        #expect(didOpen==1)
        guard didOpen==1 else { first.cancel(); await driver.release();return }
        let second=await e.authenticate(req)
        await driver.release()
        let original=await first.value
        #expect(await driver.opens==1,"same in-flight key must not open another auth surface")
        #expect(second.status != .authenticated || second.sessionID==original.sessionID)
    }

    @Test func resumeExpiryAndOriginalReceiptLineage() async throws {
        let dir=makeTempPorterDir();defer{try? FileManager.default.removeItem(at:dir)}
        let vault=PorterVault(baseDirectory:dir,keychain:InMemoryKeychainStore())
        _=try await vault.enrollAccount(alias:"fixture-account",kind:"email",rawIdentifier:"owner@example.invalid")
        let o=SurfaceObservation(appBundleID:"fixture.browser",appName:"Fixture",windowTitle:"Account Settings",urlOrigin:"https://openrouter.ai",urlPath:"/settings",pageText:"Manage account Sign out",elements:[SurfaceElement(role:"AXStaticText",label:"Signed in as owner@example.invalid",inWebContent:true)])
        let driver=FakeSurfaceDriver(observations:[o])
        let e=PorterEngine(vault:vault,otpBroker:OTPBroker(salt:await vault.salt),surfaceDriver:driver)
        let res=await e.authenticate(AuthenticateRequest(callerAgent:"fixture-agent",destination:"web.openrouter",accountAlias:"fixture-account",idempotencyKey:"receipt"))
        #expect(res.status == .authenticated)
        let token=try #require(res.resumeToken)
        let destination="https://openrouter.ai"
        let one=await e.verifyResume(token:token,callerAgent:"fixture-agent",destination:destination)
        let two=await e.verifyResume(token:token,callerAgent:"fixture-agent",destination:destination)
        #expect(one.valid && two.valid)
        #expect(one.readback?.metadata["source_receipt_id"]==res.receiptID)
        #expect(two.readback?.metadata["source_receipt_id"]==res.receiptID)
        let old=Date().addingTimeInterval(-3600)
        let expired=try await vault.mintResumeToken(sessionID:res.sessionID,callerAgent:"fixture-agent",destination:destination,ttl:1,now:old)
        #expect(await vault.validateResumeToken(expired.token,callerAgent:"fixture-agent",destination:destination)==nil)
        let expiredResult=await e.verifyResume(token:expired.token,callerAgent:"fixture-agent",destination:destination)
        #expect(!expiredResult.valid)
        #expect(driver.openedTabs.count==1)
    }
}
