import Foundation
import LimitBarKit
@testable import PorterKit

final class FakeOTPSource: OTPSourceProtocol, @unchecked Sendable {
    let channel: OTPChannel
    private let lock = NSLock()
    var baselineRowID: Int64?
    var baselineIDs: Set<String>
    var candidates: [RawOTPCandidate]

    init(channel: OTPChannel, baselineRowID: Int64? = nil, baselineIDs: Set<String> = [], candidates: [RawOTPCandidate] = []) {
        self.channel = channel
        self.baselineRowID = baselineRowID
        self.baselineIDs = baselineIDs
        self.candidates = candidates
    }

    func setCandidates(_ new: [RawOTPCandidate]) {
        lock.withLock { candidates = new }
    }

    func captureBaseline() async -> (rowID: Int64?, messageIDs: Set<String>) {
        lock.withLock { (baselineRowID, baselineIDs) }
    }

    func pollCandidates(
        afterRowID: Int64?,
        notBefore: Date,
        senderDomains: [String],
        brandKeywords: [String],
        salt: String,
        expectedAccountFallback: String?
    ) async -> [RawOTPCandidate] {
        lock.withLock { candidates }
    }
}

final class FakeSurfaceDriver: SurfaceDriverProtocol, @unchecked Sendable {
    private let lock = NSLock()
    var observations: [SurfaceObservation]
    var fillLog: [(String, String)] = []
    var clickLog: [[String]] = []
    var openedTabs: [TrackedSurface] = []
    var closedTabs: [TrackedSurface] = []
    private var inspectCount = 0

    init(observations: [SurfaceObservation]) {
        self.observations = observations
    }

    func inspectActiveSurface(appBundleID: String?, destination: String) async -> SurfaceObservation {
        lock.withLock {
            let idx = min(inspectCount, max(observations.count - 1, 0))
            inspectCount += 1
            return observations[idx]
        }
    }

    func fillField(observation: SurfaceObservation, roleHint: String, value: String) async throws -> String {
        lock.withLock {
            fillLog.append((roleHint, value))
            return "fake:\(roleHint)"
        }
    }

    func clickButton(observation: SurfaceObservation, labelKeywords: [String]) async throws {
        lock.withLock { clickLog.append(labelKeywords) }
    }

    func openBrowserTab(url: String, incognito: Bool = false) async throws -> TrackedSurface {
        lock.withLock {
            let tab = TrackedSurface(kind: incognito ? "chrome_incognito_window" : "chrome_tab", identifier: "fake-tab-\(openedTabs.count + 1)", windowID: 1, tabID: openedTabs.count + 1)
            openedTabs.append(tab)
            return tab
        }
    }

    func closeTrackedSurface(_ surface: TrackedSurface) async {
        lock.withLock { closedTabs.append(surface) }
    }

    func observeTrackedSurface(_ surface: TrackedSurface) async -> SurfaceObservation {
        await inspectActiveSurface(appBundleID: "com.google.Chrome", destination: "")
    }
}

final class FakeDeviceAuthClient: DeviceAuthClientProtocol, @unchecked Sendable {
    var initResponse: DeviceAuthInitResponse
    var pollSequence: [DeviceTokenPollResult]
    var readback: ReadbackProof
    private let lock = NSLock()
    private var pollIndex = 0

    init(initResponse: DeviceAuthInitResponse, pollSequence: [DeviceTokenPollResult], readback: ReadbackProof) {
        self.initResponse = initResponse
        self.pollSequence = pollSequence
        self.readback = readback
    }

    func initiate(url: String) async throws -> DeviceAuthInitResponse { initResponse }

    func pollToken(url: String, deviceCode: String) async throws -> DeviceTokenPollResult {
        lock.withLock {
            let idx = min(pollIndex, max(pollSequence.count - 1, 0))
            pollIndex += 1
            return pollSequence[idx]
        }
    }

    func verifyAuthenticatedReadback(url: String, bearerToken: String, expectedField: String) async -> ReadbackProof {
        readback
    }
}

final class FakeRoomiesAdapter: RoomiesAdapterProtocol, @unchecked Sendable {
    var reading: RoomiesCacheReading
    var readback: ReadbackProof
    var reconnectCount = 0

    init(reading: RoomiesCacheReading, readback: ReadbackProof) {
        self.reading = reading
        self.readback = readback
    }

    func readStatus(vendor: PorterWebVendor) async -> RoomiesCacheReading { reading }
    func triggerReconnect(vendor: PorterWebVendor) async throws { reconnectCount += 1 }
    func waitForFreshReadback(vendor: PorterWebVendor, previousMeasuredAt: String?, timeout: TimeInterval) async -> ReadbackProof {
        readback
    }
}

func makeTempPorterDir() -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("porter-test-\(UUID().uuidString)", isDirectory: true)
    try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}
