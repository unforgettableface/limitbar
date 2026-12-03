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
///   LimitBarSync --login on|off  start automatically at login (SMAppService)
enum SyncAgent {
    static let outbox = URL(fileURLWithPath: NSHomeDirectory())
        .appendingPathComponent("Library/Caches/limitbar/companion/outbox.v1.json")
    static var containerID: String {
        Bundle.main.object(forInfoDictionaryKey: "LBCloudContainer") as? String ?? "iCloud.local.limitbar"
    }

    static func log(_ s: String) {
        FileHandle.standardError.write(Data("[\(ISO8601DateFormatter().string(from: Date()))] \(s)\n".utf8))
    }

    static func readOutbox() throws -> QuotaEnvelope {
        let data = try Data(contentsOf: outbox)
        let e = try QuotaCodec.decode(data)
        guard e.origin == .collector else { throw QuotaCodecError.malformed }   // only real readings go to iCloud
        return e
    }

    static func summary(_ e: QuotaEnvelope) -> String {
        let ps = e.providers.map { p -> String in
            let h = p.headline.map { "\($0.label) \(QuotaFormat.percent($0.usedPercent))" } ?? p.status.rawValue
            return "\(p.id.rawValue)=\(h)"
        }
        return "v\(e.version) \(e.origin.rawValue) from \(e.source.name) at \(ISO8601DateFormatter().string(from: e.generatedAt)): \(ps.joined(separator: ", "))"
    }
}

@MainActor
final class SyncLoop {
    private let cloud = CloudQuotaSync(containerID: SyncAgent.containerID)
    private var lastPublished: Date?
    private var notBefore = Date.distantPast
    private var failures = 0
    private var busy = false
    private var timer: Timer?

    func start() {
        timer = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        timer?.tolerance = 5
        tick()
    }

    func tick() {
        guard !busy, Date() >= notBefore else { return }
        guard let e = try? SyncAgent.readOutbox() else { return }             // no outbox yet, or LimitBar off
        if let last = lastPublished, e.generatedAt <= last { return }       // nothing new since the last publish
        busy = true
        Task { @MainActor in
            defer { busy = false }
            do {
                try await cloud.publish(e)
                lastPublished = e.generatedAt; failures = 0
                SyncAgent.log("published \(SyncAgent.summary(e))")
            } catch {
                failures += 1
                let issue = CloudSyncIssue(error)
                let wait = issue.retryAfter ?? min(3600, 30 * pow(2, Double(min(failures, 7))))
                notBefore = Date().addingTimeInterval(wait)
                SyncAgent.log("publish failed (\(issue)); retrying in \(Int(wait)) s")
            }
        }
    }
}

let args = CommandLine.arguments

func runAsync(_ body: @escaping @MainActor () async -> Int32) -> Never {
    Task { @MainActor in exit(await body()) }
    RunLoop.main.run()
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
        } catch { print("failed: \(error)"); return 1 }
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
let loop = MainActor.assumeIsolated { SyncLoop() }
MainActor.assumeIsolated { loop.start() }
app.run()
