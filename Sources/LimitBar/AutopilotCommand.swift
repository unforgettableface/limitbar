import Foundation
import LimitBarKit

extension UsageSummary {
    /// A hint from the existing seven-day index, never a reason to scan private logs.
    var modelHints: [ProviderID: [String]] {
        Dictionary(uniqueKeysWithValues: vendors.map { vendor, usage in
            (ProviderID(vendor.rawValue), usage.models(keys).map(\.model))
        })
    }
}

/// CLI companion to the Limits card. Read the already-published outbox or replay explicit v1
/// envelopes in memory. No Store init, CLI calls, defaults writes, publishing or collection.
enum AutopilotCommand {
    private static let usage = "Usage: LimitBar --use-next tiny|coding|research|overnight [--json] [--envelopes file … [--now unix]]"

    static func run(_ args: [String]) -> Never {
        guard args.count >= 3, args[1] == "--use-next", let task = QuotaTask(rawValue: args[2]) else { fail(usage) }
        var now = Date()
        var paths: [String] = []
        var json = false, replay = false
        var i = 3
        while i < args.count {
            switch args[i] {
            case "--json": json = true
            case "--envelopes":
                guard !replay else { fail(usage) }
                replay = true
                while i + 1 < args.count && !args[i + 1].hasPrefix("--") {
                    i += 1
                    paths.append(args[i])
                }
                guard !paths.isEmpty else { fail(usage) }
            case "--now":
                guard replay, i + 1 < args.count, let epoch = Double(args[i + 1]), epoch.isFinite,
                      (0...253_402_300_799).contains(epoch) else { fail(usage) }
                now = Date(timeIntervalSince1970: epoch)
                i += 1
            default: fail(usage)
            }
            i += 1
        }
        let root = "\(CLI.home)/Library/Caches/limitbar"
        var history = QuotaHistory()
        var models: [ProviderID: [String]] = [:]
        if !replay {
            paths = ["\(root)/companion/outbox.v1.json"]
            history = .restore(try? Data(contentsOf: URL(fileURLWithPath: "\(root)/autopilot.v1.json")))
            models = UsageScanner.cachedSummary(cacheFile: "\(root)/usage.json", now: now)?.modelHints ?? [:]
        }
        let envelopes: [QuotaEnvelope]
        do {
            envelopes = try paths.map { try QuotaCodec.decode(Data(contentsOf: URL(fileURLWithPath: $0))) }
                .sorted { $0.generatedAt < $1.generatedAt }
        } catch {
            fail(replay ? "Unreadable or unsupported quota envelope." : "No readable outbox. Refresh Roomies on the Mac.")
        }
        guard let first = envelopes.first, envelopes.allSatisfy({ $0.origin == first.origin }) else {
            fail("Use a single data origin for a replay.")
        }
        if replay { history = QuotaHistory(origin: first.origin) }
        var snapshot = CompanionSnapshot()
        for envelope in envelopes {
            if QuotaMerge.ingest(envelope, receivedAt: now, into: &snapshot) == .accepted {
                history.record(snapshot.readings, now: min(now, envelope.generatedAt))
            }
        }
        let plan = QuotaAutopilot.plan(task: task, readings: snapshot.readings, history: history, recentModels: models, now: now)
        if json {
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            guard let payload = try? encoder.encode(plan) else { fail("Unable to encode the recommendation.") }
            print(String(decoding: payload, as: UTF8.self))
        } else {
            print("\(task.title) · \(plan.origin.rawValue)\(replay ? " replay" : "") · \(task.reserve)% minimum · \(QuotaFormat.duration(task.duration))")
            if let pick = plan.recommendation, let measured = pick.measuredAt, let score = pick.score {
                print("Use next  \(pick.title) · \(pick.confidence.title.lowercased()) confidence · \(QuotaFormat.age(measured, now: now))")
                print("  \(score.summary)")
                print("  \(pick.modelExplanation)")
                for w in pick.windows { print("  \(w.detail(now: now))") }
            } else {
                print("No reliable pick. Check limits and refresh before starting.")
            }
            for event in plan.highlights { print("  \(event.when(now: now))  \(event.subject) · \(event.outcome)") }
            for route in plan.alternatives { print("  \(route.title) — \(route.whyNot(plan.recommendation))") }
        }
        exit(0)
    }

    private static func fail(_ message: String) -> Never {
        FileHandle.standardError.write(Data("\(message)\n".utf8))
        exit(2)
    }
}
