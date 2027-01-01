import Foundation
import Testing
@testable import PorterKit

private actor ReservationGateDriver: SurfaceDriverProtocol {
    let observation: SurfaceObservation
    private(set) var opens = 0
    private var released = false
    private var continuation: CheckedContinuation<Void, Never>?

    init(_ observation: SurfaceObservation) { self.observation = observation }

    func inspectActiveSurface(appBundleID: String?, destination: String) async -> SurfaceObservation { observation }
    func fillField(observation: SurfaceObservation, roleHint: String, value: String) async throws -> String { "fixture" }
    func clickButton(observation: SurfaceObservation, labelKeywords: [String]) async throws {}
    func openBrowserTab(url: String, incognito: Bool) async throws -> TrackedSurface {
        opens += 1
        let number = opens
        if number == 1, !released {
            await withCheckedContinuation { continuation = $0 }
        }
        return TrackedSurface(kind: "chrome_tab", identifier: "reservation-test-\(number)", windowID: number, tabID: number)
    }
    func closeTrackedSurface(_ surface: TrackedSurface) async {}
    func observeTrackedSurface(_ surface: TrackedSurface) async -> SurfaceObservation { observation }
    func release() {
        released = true
        continuation?.resume()
        continuation = nil
    }
}

@Suite("Durable idempotency reservation")
struct IdempotencyReservationTests {
    private let observation = SurfaceObservation(
        appBundleID: "fixture.browser", appName: "Fixture", windowTitle: "Account Settings",
        urlOrigin: "https://openrouter.ai", urlPath: "/settings",
        pageText: "Manage account Sign out",
        elements: [SurfaceElement(role: "AXStaticText", label: "Signed in as owner@example.invalid", inWebContent: true)]
    )
    private let request = AuthenticateRequest(
        callerAgent: "fixture-agent", destination: "web.openrouter",
        accountAlias: "fixture-account", idempotencyKey: "reservation-test"
    )

    private func setupVault(_ dir: URL) async throws -> PorterVault {
        let vault = PorterVault(baseDirectory: dir, keychain: InMemoryKeychainStore())
        _ = try await vault.enrollAccount(alias: "fixture-account", kind: "email", rawIdentifier: "owner@example.invalid")
        return vault
    }

    private func recordURL(_ dir: URL) throws -> URL {
        let files = try FileManager.default.contentsOfDirectory(
            at: dir.appendingPathComponent("idempotency"), includingPropertiesForKeys: nil
        ).filter { $0.pathExtension == "json" }
        #expect(files.count == 1)
        return try #require(files.first)
    }

    @Test func overlappingSameCallNeverReopensOrReleasesOriginalLock() async throws {
        let dir = makeTempPorterDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let vault = try await setupVault(dir)
        let driver = ReservationGateDriver(observation)
        let engine = PorterEngine(vault: vault, otpBroker: OTPBroker(salt: await vault.salt), surfaceDriver: driver)
        let originalTask = Task { await engine.authenticate(request) }
        for _ in 0..<200 {
            if await driver.opens > 0 { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        guard await driver.opens == 1 else {
            await driver.release()
            _ = await originalTask.value
            Issue.record("First call did not reach the gated browser")
            return
        }
        // The reservation must exist before the first provider effect. Release the
        // gate even if fixture readback fails, so the test never strands an actor.
        let before: Data
        do {
            before = try Data(contentsOf: recordURL(dir))
        } catch {
            await driver.release()
            _ = await originalTask.value
            throw error
        }
        let sameActor = await engine.authenticate(request)
        let otherDriver = FakeSurfaceDriver(observations: [observation])
        let other = PorterEngine(vault: vault, otpBroker: OTPBroker(salt: await vault.salt), surfaceDriver: otherDriver)
        let sameScope = await other.authenticate(request)
        let lockStillPresent: Bool
        do {
            let locks = try FileManager.default.contentsOfDirectory(
                at: dir.appendingPathComponent("locks"), includingPropertiesForKeys: nil
            ).filter { $0.pathExtension == "lock" }
            lockStillPresent = !locks.isEmpty
            for lock in locks {
                // A long-running owner must not be stolen after the old 10-minute cutoff.
                try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -3600)], ofItemAtPath: lock.path)
            }
        } catch {
            await driver.release()
            _ = await originalTask.value
            throw error
        }
        var differentKey = request
        differentKey.idempotencyKey = "different-key"
        let competing = await other.authenticate(differentKey)
        await driver.release()
        let original = await originalTask.value
        #expect(original.status == .authenticated)
        #expect(sameActor.status == .failed && sameActor.refusalReason == .competingRequest)
        #expect(sameScope.status == .failed && sameScope.refusalReason == .competingRequest)
        #expect(sameActor.sessionID == original.sessionID && sameActor.receiptID == original.receiptID)
        #expect(sameScope.sessionID == original.sessionID && sameScope.receiptID == original.receiptID)
        #expect(lockStillPresent)
        #expect(competing.refusalReason == .competingRequest)
        #expect(await driver.opens == 1)
        #expect(otherDriver.openedTabs.isEmpty)
        #expect(try Data(contentsOf: recordURL(dir)) == before)
        let recovered = await other.authenticate(request)
        #expect(recovered.status == .authenticated && recovered.receiptID == original.receiptID)
        #expect(otherDriver.openedTabs.isEmpty)
    }

    @Test func crashUncertainReservationRejectsReplayAndUnrelatedReceipt() async throws {
        let dir = makeTempPorterDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let vault = try await setupVault(dir)
        let driver = FakeSurfaceDriver(observations: [observation])
        let first = PorterEngine(vault: vault, otpBroker: OTPBroker(salt: await vault.salt), surfaceDriver: driver)
        let original = await first.authenticate(request)
        #expect(original.status == .authenticated)
        let file = try recordURL(dir)
        let reservation = try Data(contentsOf: file)
        let loadedReceipt = await vault.loadReceipt(id: original.receiptID)
        let receipt = try #require(loadedReceipt)
        // Simulate a process crash after reservation/effect but before original receipt
        // durability; the lock may also have been lost. A same-session non-original
        // verification receipt cannot establish the initial call's terminal outcome.
        let receiptPath = dir.appendingPathComponent("receipts/\(original.receiptID).json")
        try FileManager.default.removeItem(at: receiptPath)
        var unrelated = receipt
        unrelated.receiptID = "prt_rcpt_fixture_unrelated"
        unrelated.intent = .recoverSession
        try await vault.saveReceipt(unrelated)

        let secondDriver = FakeSurfaceDriver(observations: [observation])
        let second = PorterEngine(vault: vault, otpBroker: OTPBroker(salt: await vault.salt), surfaceDriver: secondDriver)
        let retry = await second.authenticate(request)
        #expect(retry.status == .failed && retry.refusalReason == .competingRequest)
        #expect(retry.accountMatch == "in_progress_or_uncertain")
        #expect(retry.sessionID == original.sessionID && retry.receiptID == original.receiptID)
        #expect(retry.resumeToken == nil)
        #expect(secondDriver.openedTabs.isEmpty)
        #expect(try Data(contentsOf: file) == reservation)
        #expect(await vault.loadReceipt(id: original.receiptID) == nil)

        // Genuine late evidence can resolve the same call without another sign-in.
        try await vault.saveReceipt(receipt)
        let recovered = await second.authenticate(request)
        #expect(recovered.status == .authenticated && recovered.receiptID == original.receiptID)
        #expect(secondDriver.openedTabs.isEmpty)
    }

    @Test func reservationPersistenceFailureBlocksBeforeProviderEffect() async throws {
        let dir = makeTempPorterDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let vault = try await setupVault(dir)
        let blocked = dir.appendingPathComponent("idempotency")
        try Data("blocked".utf8).write(to: blocked)
        let driver = FakeSurfaceDriver(observations: [observation])
        let engine = PorterEngine(vault: vault, otpBroker: OTPBroker(salt: await vault.salt), surfaceDriver: driver)
        let result = await engine.authenticate(request)
        #expect(result.status == .failed && result.refusalReason == .missingCapabilityOrSource)
        #expect(driver.openedTabs.isEmpty)
        #expect(driver.clickLog.isEmpty && driver.fillLog.isEmpty)
        #expect(try Data(contentsOf: blocked) == Data("blocked".utf8))
    }

    @Test func failedTerminalPersistenceKeepsUncertainReservation() async throws {
        let dir = makeTempPorterDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let vault = try await setupVault(dir)
        let blocked = dir.appendingPathComponent("receipts")
        try Data("blocked".utf8).write(to: blocked)
        let driver = FakeSurfaceDriver(observations: [observation])
        let engine = PorterEngine(vault: vault, otpBroker: OTPBroker(salt: await vault.salt), surfaceDriver: driver)
        let original = await engine.authenticate(request)
        #expect(original.status == .failed && original.refusalReason == .missingCapabilityOrSource)
        #expect(original.resumeToken == nil)
        #expect(driver.openedTabs.count == 1)
        let record = try recordURL(dir)
        let bytes = try Data(contentsOf: record)
        let secondDriver = FakeSurfaceDriver(observations: [observation])
        let second = PorterEngine(vault: vault, otpBroker: OTPBroker(salt: await vault.salt), surfaceDriver: secondDriver)
        let repeated = await second.authenticate(request)
        #expect(repeated.refusalReason == .competingRequest)
        #expect(repeated.sessionID == original.sessionID && repeated.receiptID == original.receiptID)
        var newRequest = request
        newRequest.idempotencyKey = "different-key-after-receipt-failure"
        let competing = await second.authenticate(newRequest)
        #expect(competing.refusalReason == .competingRequest)
        #expect(secondDriver.openedTabs.isEmpty)
        #expect(try Data(contentsOf: record) == bytes)
    }

    @Test func corruptReservationCannotBeOverwrittenByRetry() async throws {
        let dir = makeTempPorterDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let vault = try await setupVault(dir)
        let driver = FakeSurfaceDriver(observations: [observation])
        let engine = PorterEngine(vault: vault, otpBroker: OTPBroker(salt: await vault.salt), surfaceDriver: driver)
        let original = await engine.authenticate(request)
        #expect(original.status == .authenticated)
        let file = try recordURL(dir)
        let corrupt = Data("{".utf8)
        try corrupt.write(to: file)
        let secondDriver = FakeSurfaceDriver(observations: [observation])
        let second = PorterEngine(vault: vault, otpBroker: OTPBroker(salt: await vault.salt), surfaceDriver: secondDriver)
        let result = await second.authenticate(request)
        #expect(result.status == .failed && result.refusalReason == .missingCapabilityOrSource)
        #expect(secondDriver.openedTabs.isEmpty)
        #expect(try Data(contentsOf: file) == corrupt)
    }
}
