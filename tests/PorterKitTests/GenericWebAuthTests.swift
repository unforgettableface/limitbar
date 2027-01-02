import Foundation
import Testing
@testable import PorterKit

@Suite("Generic website authentication contract")
struct GenericWebAuthTests {
    @Test func openRouterIsSeparateAndExactOriginsAreRequired() {
        let adapter = OpenRouterWebAdapter()
        #expect(adapter.contract.isValid())
        #expect(ProviderCapabilityRegistry.resolve(destination: "openrouter").id == "web.openrouter")
        #expect(ProviderCapabilityRegistry.resolve(destination: "roomies.openrouter").id == "roomies.openrouter")
        #expect(!adapter.contract.isOriginAllowed("https://openrouter.ai.evil.invalid"))
        #expect(!adapter.contract.isOriginAllowed("https://openrouter.ai:8443"))
        #expect(!adapter.contract.isAuthenticatedOrigin("https://accounts.openrouter.ai"))
        #expect(adapter.resolveEntryURL(for: "https://openrouter.ai/settings?token=fixture#fragment") == "https://openrouter.ai/settings")
        var invalid = adapter.contract
        invalid.allowedOrigins = ["*"]
        #expect(!invalid.isValid())
    }

    @Test func completeIdentifierMustMatchBoundCommitment() {
        let expected = "fixture-owner@example.invalid", salt = "test-salt"
        let commit = PorterRedactor.commitment(namespace: "acct", salt: salt, secret: expected)
        func check(_ observed: String?, _ commitment: String) -> IdentifierSubmissionReadback {
            WebIdentifierReadbackVerifier.verify(observedRawValue: observed, expectedRawIdentifier: expected, identifierKind: "email", expectedAccountCommitment: commitment, origin: "https://openrouter.ai", fieldFingerprint: "fixture-field", salt: salt)
        }
        #expect(check(expected, commit).verified)
        #expect(!check("fixture-owner@exam", commit).verified)
        #expect(!check(nil, commit).verified)
        #expect(!check(expected, "wrong-bound-account").verified)
        #expect(!check("other@example.invalid", commit).verified)
    }

    @Test func authenticatedReadbackRejectsLoginSecondaryOriginAndWrongAccount() {
        let adapter = OpenRouterWebAdapter(), salt = "fixture-salt"
        let account = "fixture-owner@example.invalid"
        let expected = PorterRedactor.commitment(namespace: "acct", salt: salt, secret: account)
        var obs = SurfaceObservation(appBundleID: "fixture.browser", appName: "Fixture", windowTitle: "Account Settings", urlOrigin: "https://openrouter.ai", urlPath: "/settings", pageText: "Manage account Sign out", elements: [SurfaceElement(role: "AXStaticText", label: "Signed in as "+account, inWebContent: true)])
        #expect(adapter.verifyAuthenticatedReadback(observation: obs, expectedAccountCommitment: expected, salt: salt).verified)
        obs.urlPath = "/sign-in"
        #expect(!adapter.verifyAuthenticatedReadback(observation: obs, expectedAccountCommitment: expected, salt: salt).verified)
        obs.urlPath = "/settings"; obs.urlOrigin = "https://accounts.openrouter.ai"
        #expect(!adapter.verifyAuthenticatedReadback(observation: obs, expectedAccountCommitment: expected, salt: salt).verified)
        obs.urlOrigin = "https://openrouter.ai"; obs.elements = [SurfaceElement(role: "AXTextField", label: "Email", value: account)]
        #expect(!adapter.verifyAuthenticatedReadback(observation: obs, expectedAccountCommitment: expected, salt: salt).verified)
        #expect(!adapter.verifyAuthenticatedReadback(observation: obs, expectedAccountCommitment: nil, salt: salt).verified)
        obs.elements = [SurfaceElement(role: "AXStaticText", label: "Signed in as other@example.invalid", inWebContent: true)]
        #expect(adapter.verifyAuthenticatedReadback(observation: obs, expectedAccountCommitment: expected, salt: salt).refusalReason == .accountMismatch)
    }

    @Test func noEnrolledAliasRefusesBeforeOpeningSurface() async {
        let dir = makeTempPorterDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let vault = PorterVault(baseDirectory: dir, keychain: InMemoryKeychainStore())
        let driver = FakeSurfaceDriver(observations: [])
        let engine = PorterEngine(vault: vault, otpBroker: OTPBroker(salt: await vault.salt), surfaceDriver: driver)
        let result = await engine.authenticate(AuthenticateRequest(callerAgent: "fixture-agent", destination: "web.openrouter"))
        #expect(result.status == .failed)
        #expect(result.refusalReason == .accountBindingRequired)
        #expect(driver.openedTabs.isEmpty && driver.fillLog.isEmpty)
    }

    @Test func existingBoundSessionGetsScopedReceiptAndOwnedTabCleanup() async throws {
        let dir = makeTempPorterDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let vault = PorterVault(baseDirectory: dir, keychain: InMemoryKeychainStore())
        _ = try await vault.enrollAccount(alias: "fixture-account", kind: "email", rawIdentifier: "fixture-owner@example.invalid")
        let obs = SurfaceObservation(appBundleID: "fixture.browser", appName: "Fixture", windowTitle: "Account Settings", urlOrigin: "https://openrouter.ai", urlPath: "/settings", pageText: "Manage account Sign out", elements: [SurfaceElement(role: "AXStaticText", label: "Signed in as fixture-owner@example.invalid", inWebContent: true)])
        let driver = FakeSurfaceDriver(observations: [obs])
        let engine = PorterEngine(vault: vault, otpBroker: OTPBroker(salt: await vault.salt), surfaceDriver: driver)
        let result = await engine.authenticate(AuthenticateRequest(callerAgent: "fixture-agent", destination: "web.openrouter", accountAlias: "fixture-account"))
        #expect(result.status == .authenticated)
        #expect(driver.openedTabs.count == 1 && driver.closedTabs.count == 1 && driver.fillLog.isEmpty)
        let token = try #require(result.resumeToken)
        let verified = await engine.verifyResume(token: token, callerAgent: "fixture-agent", destination: "https://openrouter.ai")
        #expect(verified.valid)
        let wrong = await engine.verifyResume(token: token, callerAgent: "another-agent", destination: "https://openrouter.ai")
        #expect(!wrong.valid)
        let receipt = try #require(await vault.loadReceipt(id: result.receiptID))
        try PorterRedactor.assertRedacted(JSONEncoder().encode(receipt), knownSecrets: ["fixture-owner@example.invalid"])
    }
    @Test func pausedAliasCannotBeRetargetedByReenrollment() async throws {
        let dir = makeTempPorterDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let vault = PorterVault(baseDirectory: dir, keychain: InMemoryKeychainStore())
        _ = try await vault.enrollAccount(alias: "fixture-account", kind: "email", rawIdentifier: "fixture-owner@example.invalid")
        let obs = SurfaceObservation(appBundleID: "fixture.browser", appName: "Fixture", windowTitle: "Use your passkey", urlOrigin: "https://openrouter.ai", urlPath: "/sign-in", pageText: "Use your passkey Touch ID", elements: [])
        let driver = FakeSurfaceDriver(observations: [obs])
        let engine = PorterEngine(vault: vault, otpBroker: OTPBroker(salt: await vault.salt), surfaceDriver: driver)
        let paused = await engine.authenticate(AuthenticateRequest(callerAgent: "fixture-agent", destination: "web.openrouter", accountAlias: "fixture-account"))
        #expect(paused.status == .humanRequired)
        _ = try await vault.enrollAccount(alias: "fixture-account", kind: "email", rawIdentifier: "other@example.invalid")
        let resumed = await engine.resumePendingChallenge(sessionID: paused.sessionID, maxWaitSeconds: 1)
        #expect(resumed.status == .failed && resumed.refusalReason == .accountMismatch)
        #expect(driver.closedTabs.count == 1 && driver.clickLog.isEmpty)
    }

}
