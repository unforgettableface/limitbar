import AppKit
import Foundation
import LimitBarCloud
import LimitBarKit
import ServiceManagement

/// LimitBar Sync: a tiny, team-signed menu-less agent that carries the menu bar's outbox file to the user's
/// private CloudKit database. It reads ~/Library/Caches/limitbar/companion/outbox.v1.json (written by LimitBar)
/// and never runs a CLI, opens a web session or reads anything else.
///
///   LimitBarSync                 run as an agent: publish on every outbox change (polled every 15 s)
///   LimitBarSync --once          publish the current outbox once, print the result, exit (validation)
///   LimitBarSync --fetch         read back what the private database holds, print a summary, exit (validation)
///   LimitBarSync --diagnose      print a redacted JSON sync diagnostic receipt without touching CloudKit
///   LimitBarSync --login on|off  start automatically at login (SMAppService)
///
/// Prefer scripts/install-sync-agent.sh over --login: its LaunchAgent also restarts the helper if it exits.
@MainActor
enum SyncAgent {
    static let outbox = URL(fileURLWithPath: NSHomeDirectory())
        .appendingPathComponent("Library/Caches/limitbar/companion/outbox.v1.json")
    static let commandsFile = URL(fileURLWithPath: NSHomeDirectory())
        .appendingPathComponent("Library/Caches/limitbar/companion/commands.v1.json")

    static func writeCommands(_ batches: [ProviderCommandBatch]) {
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        enc.outputFormatting = [.sortedKeys]
        guard let data = try? enc.encode(batches) else { return }
        let dir = commandsFile.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        let tmp = commandsFile.path + ".\(getpid())"
        guard FileManager.default.createFile(atPath: tmp, contents: data, attributes: [.posixPermissions: 0o600]) else { return }
        if rename(tmp, commandsFile.path) != 0 { unlink(tmp) }
    }
    static var containerID: String {
        Bundle.main.object(forInfoDictionaryKey: "LBCloudContainer") as? String ?? "iCloud.com.joseledea.roomies"
    }
    static var cloudEnvironment: CloudEnvironmentName {
        CloudEnvironmentName(infoPlistValue: Bundle.main.object(forInfoDictionaryKey: "LBCloudEnvironment") as? String)
    }
    static var appVersion: String {
        let short = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String
        if let short, let build, short != build { return "\(short) (\(build))" }
        return build ?? short ?? "unknown"
    }

    private static let isoFormatter = ISO8601DateFormatter()

    static func log(_ s: String) {
        let stamp = isoFormatter.string(from: Date())
        FileHandle.standardError.write(Data("[\(stamp)] \(s)\n".utf8))
    }

    static func outboxStamp(at url: URL = outbox) -> (mtime: Date, size: UInt64)? {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let mtime = attrs[.modificationDate] as? Date,
              let size = (attrs[.size] as? NSNumber)?.uint64Value else {
            return nil
        }
        return (mtime, size)
    }

    static func readOutbox(from url: URL = outbox) throws -> QuotaEnvelope {
        let data = try Data(contentsOf: url)
        let e = try QuotaCodec.decode(data)
        guard e.origin == .collector else { throw QuotaCodecError.malformed }   // only real readings go to iCloud
        return e
    }

    static func diagnose(outboxURL: URL = outbox, now: Date = Date()) -> SyncDiagnosticReceipt {
        var envelope: QuotaEnvelope?
        var decodeError: String?
        if FileManager.default.fileExists(atPath: outboxURL.path) {
            do {
                envelope = try readOutbox(from: outboxURL)
            } catch {
                decodeError = String(describing: error)
            }
        }
        return SyncDiagnosticReceipt.diagnoseMacPublisher(
            outbox: envelope,
            outboxDecodeError: decodeError,
            policyState: SyncPublishPolicy(),
            now: now,
            cloudEnvironment: cloudEnvironment,
            appVersion: appVersion
        )
    }

    static func summary(_ e: QuotaEnvelope) -> String {
        let ps = e.providers.map { p -> String in
            let h = p.headline.map { "\($0.label) \(QuotaFormat.percent($0.usedPercent))" } ?? p.status.rawValue
            return "\(p.id.rawValue)=\(h)"
        }
        return "v\(e.version) \(e.origin.rawValue) from \(e.source.name) at \(isoFormatter.string(from: e.generatedAt)): \(ps.joined(separator: ", "))"
    }
}

@MainActor
final class SyncLoop {
    private let cloud = CloudQuotaSync(containerID: SyncAgent.containerID)
    private var policy = SyncPublishPolicy()
    private var timer: Timer?
    private var dirWatch: DispatchSourceFileSystemObject?
    private var dirFD: Int32 = -1
    private var cachedStamp: (mtime: Date, size: UInt64)?
    private var cachedOutbox: QuotaEnvelope?
    private var commandPollInFlight = false
    private var lastCommandPoll = Date.distantPast

    func start() {
        startDirectoryWatch()
        // A backoff earned before sleep (usually "no network") says nothing about the network after wake.
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil,
                                                          queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.policy.handleWake(at: Date())
                self.tick()
            }
        }
        timer = Timer.scheduledTimer(withTimeInterval: policy.pollInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        timer?.tolerance = 5
        tick()
    }

    private func startDirectoryWatch() {
        let dirURL = SyncAgent.outbox.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
        let fd = open(dirURL.path, O_EVTONLY)
        guard fd >= 0 else { return }
        dirFD = fd
        let src = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .rename, .extend, .attrib],
            queue: .main
        )
        src.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.tick() }
        }
        src.setCancelHandler {
            close(fd)
        }
        dirWatch = src
        src.resume()
    }

    private func currentOutbox() -> QuotaEnvelope? {
        guard let stamp = SyncAgent.outboxStamp() else {
            cachedStamp = nil
            cachedOutbox = nil
            return nil
        }
        if let prev = cachedStamp, prev.mtime == stamp.mtime, prev.size == stamp.size {
            return cachedOutbox
        }
        cachedStamp = stamp
        cachedOutbox = try? SyncAgent.readOutbox()
        return cachedOutbox
    }

    func tick() {
        let now = Date()
        pollCommandsIfNeeded(now: now)
        let outbox = currentOutbox()
        switch policy.evaluateTick(now: now, outbox: outbox) {
        case .exitStuck:
            SyncAgent.log("publish stuck for \(Int(policy.stuckAfter)) s; exiting for a restart")
            exit(1)
        case .skip:
            return
        case .publish:
            guard let e = outbox else { return }
            policy.beginPublish(at: now)
            let publishActivity = ProcessInfo.processInfo.beginActivity(
                options: .userInitiatedAllowingIdleSystemSleep,
                reason: "Publishing quota readings"
            )
            Task { @MainActor in
                defer { ProcessInfo.processInfo.endActivity(publishActivity) }
                do {
                    try await cloud.publish(e)
                    policy.recordSuccess(publishedGeneratedAt: e.generatedAt, at: Date())
                    SyncAgent.log("published \(SyncAgent.summary(e))")
                } catch {
                    let issue = CloudSyncIssue(error)
                    let wait = policy.recordFailure(kind: issue.errorKind, description: issue.description,
                                                    retryAfter: issue.retryAfter, at: Date())
                    let context = (error as? CloudPublishFailure).map { " \($0)" } ?? ""
                    SyncAgent.log("publish failed (\(issue)\(context)); retrying in \(Int(wait)) s")
                }
            }
        }
    }

    /// Pulls pending non-secret enable/reconnect requests written by iOS/iPad companions into `LimitBarCommands`.
    private func pollCommandsIfNeeded(now: Date) {
        guard !commandPollInFlight, now.timeIntervalSince(lastCommandPoll) >= 15 else { return }
        commandPollInFlight = true
        lastCommandPoll = now
        Task { @MainActor in
            defer { self.commandPollInFlight = false }
            if let batches = try? await cloud.fetchCommands(), !batches.isEmpty {
                SyncAgent.writeCommands(batches)
            }
        }
    }
}

@main
@MainActor
enum LimitBarSyncMain {
    private static func runAsync(_ body: @escaping @MainActor () async -> Int32) -> Never {
        Task { @MainActor in exit(await body()) }
        RunLoop.main.run()
        exit(0)
    }

    static func main() {
        let args = CommandLine.arguments

        if args.contains("--diagnose") {
            let customURL: URL = {
                if let i = args.firstIndex(of: "--outbox"), i + 1 < args.count {
                    return URL(fileURLWithPath: args[i + 1])
                }
                return SyncAgent.outbox
            }()
            print(SyncAgent.diagnose(outboxURL: customURL).redactedJSON())
            exit(0)
        }

        if args.contains("--once") {
            runAsync {
                let cloud = CloudQuotaSync(containerID: SyncAgent.containerID)
                if let issue = await cloud.accountIssue() { print("iCloud: \(issue)"); return 2 }
                do {
                    let e = try SyncAgent.readOutbox()
                    try await cloud.publish(e)
                    print("published \(SyncAgent.summary(e))")
                    return 0
                } catch {
                    let context = (error as? CloudPublishFailure).map { " \($0)" } ?? ""
                    print("failed: \(CloudSyncIssue(error))\(context)")
                    return 1
                }
            }
        }

        if args.contains("--fetch") {
            runAsync {
                let cloud = CloudQuotaSync(containerID: SyncAgent.containerID)
                if let issue = await cloud.accountIssue() { print("iCloud: \(issue)"); return 2 }
                do {
                    let r = try await cloud.fetchChanges(since: nil)
                    print("records: \(r.envelopes.count), rejected: \(r.rejected.count)")
                    for e in r.envelopes { print(SyncAgent.summary(e)) }
                    return 0
                } catch { print("failed: \(error) [\(CloudSyncIssue(error))]"); return 1 }
            }
        }

        if let i = args.firstIndex(of: "--login"), i + 1 < args.count {
            do {
                if args[i + 1] == "on" { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                print("login item: \(SMAppService.mainApp.status == .enabled ? "on" : "off")")
                exit(0)
            } catch { print("login item: \(error)"); exit(1) }
        }

        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)      // no Dock icon, no menu: LimitBar's own menu bar item is the UI
        let loop = SyncLoop()
        loop.start()
        app.run()
    }
}
