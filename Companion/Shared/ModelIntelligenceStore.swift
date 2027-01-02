import Foundation
import LimitBarKit
import Security
import SwiftUI

// MARK: - Private Backup-Excluded Storage

private final class PrivateModelFiles: @unchecked Sendable {
    let folder: URL
    let isIsolated: Bool

    init(overrideDirectory: URL?) {
        if let overrideDirectory {
            folder = overrideDirectory
            isIsolated = true
        } else {
            folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("PrivateModelIntelligence", isDirectory: true)
            isIsolated = false
        }
    }

    func exists(_ name: String) -> Bool {
        FileManager.default.fileExists(atPath: folder.appendingPathComponent(name).path)
    }

    func load<T: Decodable>(_ name: String, as _: T.Type) -> T? {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent(name)) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    func loadData(_ name: String) -> Data? {
        try? Data(contentsOf: folder.appendingPathComponent(name))
    }

    func save<T: Encodable>(_ value: T, _ name: String) throws {
        let data = try JSONEncoder().encode(value)
        try saveData(data, name)
    }

    func saveData(_ data: Data, _ name: String) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var url = folder
        var resources = URLResourceValues()
        resources.isExcludedFromBackup = true
        try? url.setResourceValues(resources)
        #if os(iOS) || os(visionOS)
        try data.write(to: folder.appendingPathComponent(name), options: [.atomic, .completeFileProtection])
        #else
        try data.write(to: folder.appendingPathComponent(name), options: [.atomic])
        #endif
    }

    func remove(_ name: String) {
        try? FileManager.default.removeItem(at: folder.appendingPathComponent(name))
    }
}

// MARK: - Device Keychain (WhenUnlockedThisDeviceOnly)

enum ModelKeychain {
    static let aaService = "Roomies.ArtificialAnalysis.personal"
    static let councilService = "Roomies.Council.personal"

    private static func query(service: String, account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account]
    }

    static func read(service: String, account: String = "api-key") -> String? {
        var q = query(service: service, account: account)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func set(_ value: String, service: String, account: String = "api-key") throws {
        let data = Data(value.utf8)
        let base = query(service: service, account: account)
        if value.isEmpty {
            let status = SecItemDelete(base as CFDictionary)
            guard status == errSecSuccess || status == errSecItemNotFound else {
                throw ModelIntelligenceError.keychain(status)
            }
            return
        }
        let update = SecItemUpdate(base as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if update == errSecSuccess { return }
        guard update == errSecItemNotFound else { throw ModelIntelligenceError.keychain(update) }
        var q = base
        q[kSecValueData as String] = data
        q[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        let add = SecItemAdd(q as CFDictionary, nil)
        guard add == errSecSuccess else { throw ModelIntelligenceError.keychain(add) }
    }
}

enum ModelIntelligenceError: LocalizedError {
    case keychain(OSStatus)
    case missingKey
    case invalidResponse
    case http(Int)
    case inconsistent
    case incomplete
    case invalidEndpoint

    var errorDescription: String? {
        switch self {
        case .keychain(let code): "Could not update the device Keychain (status \(code))."
        case .missingKey: "Add your free Artificial Analysis API key first."
        case .invalidResponse: "Unexpected server response. Previous cached data retained."
        case .http(401): "The API key was rejected (HTTP 401). Check your free key."
        case .http(429): "Free API quota reached (HTTP 429). Try again after reset."
        case .http(let status): "Artificial Analysis returned HTTP \(status). Cached data retained."
        case .inconsistent: "Catalog changed during pagination. Previous data retained."
        case .incomplete: "Catalog pagination was incomplete. Previous data retained."
        case .invalidEndpoint: "Enter a valid http(s) Council host URL."
        }
    }
}

// MARK: - Demo Catalog Fixture (Explicitly Badged, Never Persisted Over Real Data)

#if DEBUG
enum ModelIntelligenceDemoData {
    static func build(now: Date = Date()) -> (current: AACatalog, previous: AACatalog, council: CouncilBenchmarkReport, prefs: ModelIntelligencePreferences) {
        let day: TimeInterval = 86_400
        func iso(_ daysAgo: Double) -> String {
            let df = DateFormatter()
            df.locale = Locale(identifier: "en_US_POSIX")
            df.timeZone = TimeZone(secondsFromGMT: 0)
            df.dateFormat = "yyyy-MM-dd"
            return df.string(from: now.addingTimeInterval(-daysAgo * day))
        }

        let anthropic = AAModel.Creator(id: "anthropic", name: "Anthropic")
        let openai = AAModel.Creator(id: "openai", name: "OpenAI")
        let google = AAModel.Creator(id: "google", name: "Google")
        let xai = AAModel.Creator(id: "xai", name: "xAI")
        let deepseek = AAModel.Creator(id: "deepseek", name: "DeepSeek")
        let qwen = AAModel.Creator(id: "qwen", name: "Qwen")

        func model(
            _ id: String, _ name: String, _ creator: AAModel.Creator, _ relDaysAgo: Double,
            intel: Double?, code: Double?, agentic: Double?, math: Double?,
            speed: Double?, ttft: Double?, taskSec: Double? = nil,
            inPrice: Double?, outPrice: Double?,
            swe: Double? = nil, gpqa: Double? = nil
        ) -> AAModel {
            var evals: [String: Double?] = [:]
            if let intel { evals["artificial_analysis_intelligence_index"] = intel } else { evals["artificial_analysis_intelligence_index"] = nil }
            if let code { evals["artificial_analysis_coding_index"] = code } else { evals["artificial_analysis_coding_index"] = nil }
            if let agentic { evals["artificial_analysis_agentic_index"] = agentic } else { evals["artificial_analysis_agentic_index"] = nil }
            if let math { evals["artificial_analysis_math_index"] = math } else { evals["artificial_analysis_math_index"] = nil }
            if let swe { evals["swe_bench_verified"] = swe }
            if let gpqa { evals["gpqa_diamond"] = gpqa }

            var prices: [String: Double?] = [:]
            if let inPrice { prices["price_1m_input_tokens"] = inPrice } else { prices["price_1m_input_tokens"] = nil }
            if let outPrice { prices["price_1m_output_tokens"] = outPrice } else { prices["price_1m_output_tokens"] = nil }

            let taskCosts: [String: Double] = [
                "demo-claude-opus-55-high": 5.80, "demo-claude-opus-55-med": 3.10, "demo-claude-opus-55-low": 1.75,
                "demo-claude-opus-55-max": 9.30, "demo-claude-sonnet-55-med": 0.92,
                "demo-gpt-62-sol-low": 1.10, "demo-gpt-62-sol-med": 1.70, "demo-gpt-62-sol-high": 2.65,
                "demo-gpt-62-sol-xhigh": 4.90, "demo-gemini-4-pro-low": 0.88, "demo-gemini-4-pro-high": 1.30,
                "demo-gemini-4-flash": 0.22, "demo-grok-45-beta": 0.40, "demo-qwen-local-zero": 0
            ]
            let perf: [String: Double?]? = (speed != nil || ttft != nil || taskSec != nil)
                ? ["mean_output_tokens_per_second": speed, "mean_time_to_first_answer_token_seconds": ttft, "time_per_task_seconds": taskSec]
                : nil

            return AAModel(
                id: id, name: name, slug: id, release_date: iso(relDaysAgo),
                model_creator: creator, evaluations: evals, pricing: prices, performance_v3: perf,
                artificial_analysis_intelligence_index_cost: taskCosts[id].map(AAModel.EvaluationCost.init(costPerTask:))
            )
        }

        let previousModels: [AAModel] = [
            model("demo-claude-opus-55-high", "Claude Opus 5.5 (High)", anthropic, 45,
                  intel: 64.2, code: 61.5, agentic: 66.0, math: 71.0,
                  speed: 58, ttft: 3.8, taskSec: 19, inPrice: 5.0, outPrice: 25.0, swe: 74.2, gpqa: 83.4),
            model("demo-claude-opus-55-low", "Claude Opus 5.5 (Low)", anthropic, 45,
                  intel: 57.4, code: 55.0, agentic: 56.2, math: 63.0,
                  speed: 92, ttft: 1.4, taskSec: 9, inPrice: 4.0, outPrice: 20.0, swe: 66.0, gpqa: 76.2),
            model("demo-claude-sonnet-55-med", "Claude Sonnet 5.5 (Medium)", anthropic, 55,
                  intel: 59.1, code: 57.8, agentic: 58.4, math: 64.5,
                  speed: 108, ttft: 1.1, taskSec: 8, inPrice: 2.0, outPrice: 10.0, swe: 69.8, gpqa: 77.5),
            model("demo-gpt-62-sol-med", "GPT-6.2 Sol (Medium)", openai, 50,
                  intel: 62.0, code: 60.2, agentic: 61.5, math: 73.0,
                  speed: 86, ttft: 2.2, taskSec: 13, inPrice: 2.0, outPrice: 10.0, swe: 72.1, gpqa: 82.0),
            model("demo-gpt-62-sol-high", "GPT-6.2 Sol (High)", openai, 50,
                  intel: 65.1, code: 62.4, agentic: 64.8, math: 77.5,
                  speed: 62, ttft: 3.6, taskSec: 18, inPrice: 2.5, outPrice: 12.0, swe: 75.0, gpqa: 85.1),
            model("demo-gemini-4-pro-high", "Gemini 4 Pro (High)", google, 68,
                  intel: 63.0, code: 59.0, agentic: 60.2, math: 74.0,
                  speed: 74, ttft: 2.6, taskSec: 15, inPrice: 4.0, outPrice: 20.0, swe: 70.5, gpqa: 84.0),
            model("demo-gemini-4-flash", "Gemini 4 Flash", google, 42,
                  intel: 56.8, code: 53.1, agentic: 52.0, math: 66.0,
                  speed: 178, ttft: 0.6, taskSec: 4, inPrice: 1.5, outPrice: 7.5, swe: 62.4, gpqa: 75.0),
        ]

        let currentModels: [AAModel] = [
            // Roster models (price drop on Opus High + methodology bump v5.0 -> v5.1)
            model("demo-claude-opus-55-high", "Claude Opus 5.5 (High)", anthropic, 45,
                  intel: 65.4, code: 62.8, agentic: 67.2, math: 72.5,
                  speed: 58, ttft: 3.8, taskSec: 19, inPrice: 4.0, outPrice: 20.0, swe: 74.8, gpqa: 84.1),
            model("demo-claude-opus-55-med", "Claude Opus 5.5 (Medium)", anthropic, 45,
                  intel: 63.6, code: 60.9, agentic: 63.8, math: 70.0,
                  speed: 76, ttft: 2.1, taskSec: 12, inPrice: 4.0, outPrice: 20.0, swe: 72.9, gpqa: 82.0),
            model("demo-claude-opus-55-low", "Claude Opus 5.5 (Low)", anthropic, 45,
                  intel: 57.9, code: 55.2, agentic: 56.5, math: 63.2,
                  speed: 96, ttft: 1.3, taskSec: 8, inPrice: 4.0, outPrice: 20.0, swe: 66.4, gpqa: 76.5),
            model("demo-claude-fable-55", "Claude Fable 5.5", anthropic, 22,
                  intel: 61.4, code: 57.0, agentic: 58.2, math: 64.0,
                  speed: 68, ttft: 2.0, taskSec: 14, inPrice: 6.0, outPrice: 30.0, swe: 68.5, gpqa: 79.0),
            model("demo-claude-sonnet-55-med", "Claude Sonnet 5.5 (Medium)", anthropic, 55,
                  intel: 60.2, code: 58.6, agentic: 59.1, math: 65.4,
                  speed: 112, ttft: 1.0, taskSec: 7.5, inPrice: 2.0, outPrice: 10.0, swe: 70.2, gpqa: 78.1),
            model("demo-gpt-62-sol-low", "GPT-6.2 Sol (Low)", openai, 50,
                  intel: 58.0, code: 56.0, agentic: 55.4, math: 68.0,
                  speed: 126, ttft: 1.1, taskSec: 6.5, inPrice: 1.2, outPrice: 6.0, swe: 67.0, gpqa: 77.2),
            model("demo-gpt-62-sol-med", "GPT-6.2 Sol (Medium)", openai, 50,
                  intel: 62.6, code: 60.8, agentic: 62.1, math: 73.8,
                  speed: 86, ttft: 2.2, taskSec: 13, inPrice: 2.0, outPrice: 10.0, swe: 72.4, gpqa: 82.3),
            model("demo-gpt-62-sol-high", "GPT-6.2 Sol (High)", openai, 50,
                  intel: 65.8, code: 63.1, agentic: 65.4, math: 78.2,
                  speed: 62, ttft: 3.6, taskSec: 18, inPrice: 2.5, outPrice: 12.0, swe: 75.6, gpqa: 85.4),
            model("demo-gpt-62-sol-xhigh", "GPT-6.2 Sol (XHigh)", openai, 15,
                  intel: 66.4, code: 63.8, agentic: 66.1, math: 79.5,
                  speed: 39, ttft: 6.1, taskSec: 27, inPrice: 5.0, outPrice: 24.0, swe: 76.4, gpqa: 86.2),
            model("demo-gemini-4-pro-high", "Gemini 4 Pro (High)", google, 68,
                  intel: 63.5, code: 59.4, agentic: 60.8, math: 74.6,
                  speed: 74, ttft: 2.6, taskSec: 15, inPrice: 4.0, outPrice: 20.0, swe: 70.9, gpqa: 84.3),
            model("demo-gemini-4-ultra", "Gemini 4 Ultra (High)", google, 18,
                  intel: 65.1, code: 61.0, agentic: 62.4, math: 76.8,
                  speed: 44, ttft: 4.5, taskSec: 23, inPrice: 7.0, outPrice: 35.0, swe: 73.0, gpqa: 85.9),
            model("demo-gemini-4-flash", "Gemini 4 Flash", google, 42,
                  intel: 57.5, code: 54.0, agentic: 52.8, math: 66.8,
                  speed: 182, ttft: 0.6, taskSec: 4, inPrice: 1.5, outPrice: 7.5, swe: 63.1, gpqa: 75.4),
            // New Frontier Upgrade (not yet on roster!)
            model("demo-claude-opus-55-max", "Claude Opus 5.5 (Max)", anthropic, 4,
                  intel: 66.3, code: 63.4, agentic: 68.1, math: 74.0,
                  speed: 41, ttft: 6.4, taskSec: 29, inPrice: 4.0, outPrice: 20.0, swe: 76.2, gpqa: 85.0),
            model("demo-gpt-62-astra-high", "GPT-6.2 Astra (High)", openai, 6,
                  intel: 68.1, code: 65.0, agentic: 67.6, math: 81.4,
                  speed: 48, ttft: 5.2, taskSec: 24, inPrice: 8.0, outPrice: 40.0, swe: 77.8, gpqa: 87.2),
            // Smarter Value / Speed Alternative (within 2.5 pts, much cheaper & faster!)
            model("demo-deepseek-v4-reason", "DeepSeek V4 (Thinking)", deepseek, 9,
                  intel: 63.8, code: 61.2, agentic: 60.5, math: 75.9,
                  speed: 138, ttft: 1.2, taskSec: 6.2, inPrice: 0.55, outPrice: 2.2, swe: 73.1, gpqa: 81.8),
            // New variant of roster family
            model("demo-gemini-4-pro-low", "Gemini 4 Pro (Low)", google, 11,
                  intel: 58.6, code: 54.8, agentic: 53.9, math: 68.2,
                  speed: 134, ttft: 0.9, taskSec: 6.8, inPrice: 2.0, outPrice: 10.0, swe: 65.1, gpqa: 78.2),
            // Unpriced / missing-metric / genuine-zero edge cases
            model("demo-grok-45-beta", "Grok 4.5 (High)", xai, 14,
                  intel: 64.9, code: 61.8, agentic: nil, math: 76.0,
                  speed: 88, ttft: 1.9, taskSec: nil, inPrice: 3.0, outPrice: 15.0, swe: 72.8, gpqa: 83.2),
            model("demo-qwen-local-zero", "Qwen 3.5 32B Local", qwen, 20,
                  intel: 46.2, code: 44.0, agentic: 39.5, math: 52.0,
                  speed: 64, ttft: 0.4, taskSec: 5.5, inPrice: 0.0, outPrice: 0.0, swe: nil, gpqa: nil),
            model("demo-stealth-unpriced", "Stealth Preview (XHigh)", xai, 2,
                  intel: 67.0, code: nil, agentic: 66.2, math: nil,
                  speed: nil, ttft: nil, taskSec: nil, inPrice: nil, outPrice: nil),
            model("demo-legacy-small", "Nano Lite", openai, 28,
                  intel: 36.0, code: 31.0, agentic: 29.0, math: 38.0,
                  speed: 240, ttft: 0.25, taskSec: 2.1, inPrice: 0.1, outPrice: 0.5),
        ]

        let previous = AACatalog(models: previousModels, fetchedAt: now.addingTimeInterval(-3 * day), indexVersion: 5.0)
        let current = AACatalog(models: currentModels, fetchedAt: now.addingTimeInterval(-12 * 60), indexVersion: 5.1)

        let globalEntries: [CouncilBenchmarkReport.Entry] = [
            .init(contestant_id: "claude|claude-opus-5-5|cli", personal_index: 69.2, index_ci_low: 61.4, index_ci_high: 76.8,
                  n_raw: 18, n_eff: 16.4, gate: "verified", wins: 13, losses: 3, ties: 2, ecao_usd: 1.42, etao_sec: 38.0, median_tok_s: 58),
            .init(contestant_id: "codex|gpt-6.2-sol|cli", personal_index: 64.5, index_ci_low: 55.2, index_ci_high: 73.1,
                  n_raw: 11, n_eff: 9.8, gate: "emerging", wins: 7, losses: 3, ties: 1, ecao_usd: 0.94, etao_sec: 29.0, median_tok_s: 86),
            .init(contestant_id: "gemini|gemini-4-pro|cli", personal_index: 59.0, index_ci_low: 44.0, index_ci_high: 74.0,
                  n_raw: 3, n_eff: 2.6, gate: "exploratory", wins: 2, losses: 1, ties: 0),
            .init(contestant_id: "hermes|deepseek-v4|cli", personal_index: 50.0, index_ci_low: 0, index_ci_high: 100,
                  n_raw: 0, n_eff: 0.0, gate: "exploratory"),
        ]
        let codingEntries: [CouncilBenchmarkReport.Entry] = [
            .init(contestant_id: "claude|claude-opus-5-5|cli", personal_index: 72.1, index_ci_low: 63.0, index_ci_high: 80.5,
                  n_raw: 10, n_eff: 9.1, gate: "emerging", category: "backend-swift", wins: 8, losses: 1, ties: 1),
            .init(contestant_id: "codex|gpt-6.2-sol|cli", personal_index: 66.8, index_ci_low: 54.0, index_ci_high: 78.2,
                  n_raw: 6, n_eff: 5.2, gate: "emerging", category: "backend-swift", wins: 4, losses: 2, ties: 0),
        ]
        let council = CouncilBenchmarkReport(
            generated_at: ISO8601DateFormatter().string(from: now.addingTimeInterval(-25 * 60)),
            total_comparisons: 18,
            total_calls: 42,
            leaderboards: [
                "__global__": .init(entries: globalEntries, statistical_tie_top2: false, p_leader_beats_runner_up: 0.78),
                "backend-swift": .init(entries: codingEntries),
            ]
        )

        var prefs = ModelIntelligencePreferences()
        prefs.roster = [
            "demo-claude-opus-55-high",
            "demo-claude-opus-55-med",
            "demo-claude-opus-55-low",
            "demo-claude-sonnet-55-med",
            "demo-gpt-62-sol-high",
            "demo-gpt-62-sol-med",
            "demo-gpt-62-sol-low",
            "demo-gemini-4-pro-high",
            "demo-gemini-4-flash",
        ]
        prefs.favorites = ["demo-claude-opus-55-high", "demo-gpt-62-sol-med"]
        prefs.rosterInitializedFromProviders = true
        prefs.disabledReasoningTiers = [.xhigh, .max]
        prefs.watchlist = ["demo-gpt-62-astra-high", "demo-deepseek-v4-reason", "demo-grok-45-beta", "demo-qwen-local-zero"]
        prefs.baselineModelID = "demo-claude-opus-55-high"
        prefs.accessOverrides = [
            "demo-claude-opus-55-high": .subscription,
            "demo-claude-opus-55-med": .subscription,
            "demo-claude-opus-55-low": .subscription,
            "demo-claude-sonnet-55-med": .subscription,
            "demo-gpt-62-sol-high": .subscription,
            "demo-gpt-62-sol-med": .subscription,
            "demo-gpt-62-sol-low": .subscription,
            "demo-gemini-4-pro-high": .subscription,
            "demo-gemini-4-flash": .subscription,
            "demo-qwen-local-zero": .freeOrLocal,
            "demo-deepseek-v4-reason": .apiKey,
        ]
        prefs.councilLinks = [
            "demo-claude-opus-55-high": "claude|claude-opus-5-5|cli",
            "demo-gpt-62-sol-med": "codex|gpt-6.2-sol|cli",
            "demo-gemini-4-pro-high": "gemini|gemini-4-pro|cli",
            "demo-deepseek-v4-reason": "hermes|deepseek-v4|cli",
        ]
        prefs.savedRosters = [
            .init(name: "Daily Coding", modelIDs: ["demo-claude-opus-55-high", "demo-claude-sonnet-55-med", "demo-gpt-62-sol-med"], baselineModelID: "demo-claude-opus-55-high"),
            .init(name: "Fast & Cheap", modelIDs: ["demo-gemini-4-flash", "demo-gpt-62-sol-low", "demo-claude-sonnet-55-med"], baselineModelID: "demo-gemini-4-flash"),
        ]
        prefs.comparisons = [
            .init(name: "Flagship Reasoning", modelIDs: ["demo-claude-opus-55-high", "demo-gpt-62-sol-high", "demo-gemini-4-pro-high", "demo-grok-45-beta"], metric: .intelligence),
            .init(name: "Opus Effort Tiers", modelIDs: ["demo-claude-opus-55-low", "demo-claude-opus-55-med", "demo-claude-opus-55-high"], metric: .coding),
        ]
        return (current, previous, council, prefs)
    }
}
#endif

// MARK: - Shared Store (iPhone, iPad, Duo, Vision Pro, Mac)

@MainActor
final class ModelIntelligenceStore: ObservableObject {
    static let shared = ModelIntelligenceStore()

    private let files: PrivateModelFiles
    private var isolatedKeyValue: [String: String] = [:]
    private var suppressPersist = false
    private var lastAttempt: Date?
    private var lastCouncilSyncAttempt: Date?
    private var historyLoad: Task<AACatalogHistory?, Never>?
    private var historyGeneration = UUID()

    @Published var preferences: ModelIntelligencePreferences {
        didSet {
            guard !suppressPersist, !isDemoCatalog else { return }
            do { try files.save(preferences, "preferences.json") }
            catch { issue = "Could not save preferences: \(error.localizedDescription)" }
        }
    }
    @Published private(set) var catalog: AACatalog?
    @Published private(set) var history: AACatalogHistory
    @Published private(set) var council: CouncilBenchmarkReport?
    /// Provider-neutral multi-source benchmark snapshot (LiveBench 2.0, Arena, Epoch AI internal, OpenRouter metadata).
    /// Always scrubbed through `governancePolicy` so public/customer modes never surface Artificial Analysis or unverified third-party rows.
    @Published private(set) var multiSourceSnapshot: MultiSourceBenchmarkSnapshot
    @Published private(set) var multiSourceHistory: MultiSourceSnapshotHistory
    @Published private(set) var refreshingSources: Set<BenchmarkSourceID> = []
    @Published private(set) var sourceIssues: [BenchmarkSourceID: String] = [:]
    @Published private(set) var lastMultiSourceRefreshAttempt: Date?
    @Published private(set) var isDemoCatalog = false
    @Published private(set) var configured = false
    @Published private(set) var councilTokenConfigured = false
    @Published private(set) var hasCouncilBookmark = false
    @Published private(set) var refreshing = false
    @Published private(set) var councilSyncing = false
    @Published private(set) var isOfflineCached = false
    @Published private(set) var quotaRemaining: Int?
    @Published private(set) var quotaReset: Date?
    @Published private(set) var lastCouncilSyncDate: Date?
    @Published var issue: String?

    /// Customer-facing public governance policy: strictly excludes Artificial Analysis scores/derived indexes
    /// and unverified third-party rows until explicit written permission is obtained.
    var governancePolicy: BenchmarkGovernancePolicy {
        .publicDefault
    }

    private var multiSourceHistoryLoad: Task<MultiSourceSnapshotHistory?, Never>?

    init(overrideDirectory: URL? = nil, forceDemo: Bool = false,
         historyLoader: (@Sendable () async -> AACatalogHistory?)? = nil) {
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        let cliDir: URL? = {
            if let overrideDirectory { return overrideDirectory }
            if let idx = args.firstIndex(of: "-RoomiesModelDataDir"), idx + 1 < args.count {
                return URL(fileURLWithPath: args[idx + 1], isDirectory: true)
            }
            return nil
        }()
        let demoArg = forceDemo || args.contains("-RoomiesModelDemo")
        #else
        let cliDir = overrideDirectory
        let demoArg = forceDemo
        #endif

        let storage = PrivateModelFiles(overrideDirectory: cliDir)
        files = storage

        // Initialize @Published properties directly without firing didSet disk writes at launch.
        let loadedPrefs = storage.load("preferences.json", as: ModelIntelligencePreferences.self) ?? .init()
        let loadedCatalog = storage.load("catalog.json", as: AACatalog.self)
        let loadedCouncil = storage.load("council.json", as: CouncilBenchmarkReport.self)
        let loadedMulti = storage.load("multisource_snapshot.json", as: MultiSourceBenchmarkSnapshot.self)
            .map { BenchmarkRegistryEngine.scrub($0, policy: .publicDefault) }
            ?? PermittedBenchmarkFixtures.buildPublicSnapshot()
        let initialMultiHistory = MultiSourceSnapshotHistory(
            snapshots: [loadedMulti],
            releaseHistory: loadedMulti.sourceReleases.mapValues { [$0] }
        )

        _preferences = Published(initialValue: loadedPrefs)
        _catalog = Published(initialValue: loadedCatalog)
        // History holds up to 20 full catalog snapshots; decoding it synchronously at launch
        // stalls first paint, so it loads off the main actor right after init.
        _history = Published(initialValue: AACatalogHistory(snapshots: loadedCatalog.map { [$0] } ?? []))
        _council = Published(initialValue: loadedCouncil)
        _multiSourceSnapshot = Published(initialValue: loadedMulti)
        _multiSourceHistory = Published(initialValue: initialMultiHistory)
        _hasCouncilBookmark = Published(initialValue: storage.exists("council-bookmark.dat"))
        _configured = Published(initialValue: storage.isIsolated ? false : (ModelKeychain.read(service: ModelKeychain.aaService) != nil))
        _councilTokenConfigured = Published(initialValue: storage.isIsolated ? false : (ModelKeychain.read(service: ModelKeychain.councilService, account: "token") != nil))

        historyLoad = Task.detached(priority: .userInitiated) {
            if let historyLoader { return await historyLoader() }
            return storage.load("history.json", as: AACatalogHistory.self)
        }
        multiSourceHistoryLoad = Task.detached(priority: .userInitiated) {
            storage.load("multisource_history.json", as: MultiSourceSnapshotHistory.self)
        }
        Task { [weak self] in
            await self?.finishHistoryLoading()
            await self?.finishMultiSourceHistoryLoading()
        }

        #if DEBUG
        if demoArg {
            activateDemoCatalog()
        }
        #endif
    }

    /// All history writers await the same decode. The generation check also rejects a
    /// late completion after demo entry/exit, so it cannot overwrite a newer state.
    func finishHistoryLoading() async {
        guard let load = historyLoad else { return }
        let generation = historyGeneration
        let decoded = await load.value
        guard generation == historyGeneration, historyLoad != nil, !isDemoCatalog else { return }
        historyLoad = nil
        if let decoded { history = decoded }
        if let catalog, history.snapshots.last.map({ $0.fetchedAt <= catalog.fetchedAt }) ?? true {
            history.record(catalog)
        }
    }

    /// The refresh commit is serialized behind hydration, not behind first paint.
    /// Internal so the storage race can be exercised with synthetic snapshots offline.
    func cacheCatalog(_ snapshot: AACatalog) async throws {
        let generation = historyGeneration
        await finishHistoryLoading()
        guard generation == historyGeneration, !isDemoCatalog else { return }
        var nextHistory = history
        let changed = nextHistory.record(snapshot)
        try files.save(snapshot, "catalog.json")
        if changed { try files.save(nextHistory, "history.json") }
        history = nextHistory
        catalog = snapshot
        isOfflineCached = false
    }

    // MARK: - Independent Multi-Source Benchmark Registry & Incremental Refresh

    func finishMultiSourceHistoryLoading() async {
        guard let load = multiSourceHistoryLoad else { return }
        let generation = historyGeneration
        let decoded = await load.value
        guard generation == historyGeneration, multiSourceHistoryLoad != nil else { return }
        multiSourceHistoryLoad = nil
        if let decoded {
            var clean = decoded
            clean.snapshots = decoded.snapshots.map { BenchmarkRegistryEngine.scrub($0, policy: governancePolicy) }
            multiSourceHistory = clean
        }
        multiSourceHistory.record(multiSourceSnapshot)
    }

    func cacheMultiSourceSnapshot(_ snapshot: MultiSourceBenchmarkSnapshot) async throws {
        let generation = historyGeneration
        await finishMultiSourceHistoryLoading()
        guard generation == historyGeneration else { return }
        let scrubbed = BenchmarkRegistryEngine.scrub(snapshot, policy: governancePolicy)
        var nextHistory = multiSourceHistory
        let changed = nextHistory.record(scrubbed)
        try files.save(scrubbed, "multisource_snapshot.json")
        if changed { try files.save(nextHistory, "multisource_history.json") }
        multiSourceHistory = nextHistory
        multiSourceSnapshot = scrubbed
    }

    var enabledBenchmarkSources: [BenchmarkSourceID] {
        let allowed = BenchmarkSourceID.defaultPublicSources
        guard let stored = preferences.enabledBenchmarkSourceIDs else { return allowed }
        return allowed.filter { stored.contains($0.rawValue) }
    }

    func isSourceEnabled(_ sourceID: BenchmarkSourceID) -> Bool {
        guard sourceID != .artificialAnalysis else { return false }
        guard let stored = preferences.enabledBenchmarkSourceIDs else {
            return BenchmarkSourceID.defaultPublicSources.contains(sourceID)
        }
        return stored.contains(sourceID.rawValue)
    }

    func setSourceEnabled(_ sourceID: BenchmarkSourceID, enabled: Bool) {
        guard sourceID != .artificialAnalysis else { return }
        var current = preferences.enabledBenchmarkSourceIDs ?? Set(BenchmarkSourceID.defaultPublicSources.map(\.rawValue))
        if enabled {
            current.insert(sourceID.rawValue)
        } else {
            // Keep at least one benchmark source enabled
            let remainingBenchmarks = current.filter { $0 != sourceID.rawValue && $0 != BenchmarkSourceID.openRouter.rawValue }
            if sourceID == .openRouter || !remainingBenchmarks.isEmpty {
                current.remove(sourceID.rawValue)
            }
        }
        preferences.enabledBenchmarkSourceIDs = current
    }

    func defaultAdapters(for sources: [BenchmarkSourceID]? = nil) -> [any BenchmarkSourceAdapter] {
        let target = sources ?? enabledBenchmarkSources
        return target.compactMap { id -> (any BenchmarkSourceAdapter)? in
            switch id {
            case .liveBench: return LiveBenchAdapter()
            case .arena: return ArenaDatasetAdapter()
            case .epochAI: return EpochAIAdapter(includeExternalRowsWithProvenance: false)
            case .openRouter: return OpenRouterModelsAdapter()
            default: return nil // Artificial Analysis stays isolated & off in public mode
            }
        }
    }

    /// Incrementally refreshes one or all enabled independent benchmark/metadata sources.
    /// Each adapter runs independently; if one source fails or returns 304 Not Modified,
    /// all other sources' snapshots and release history remain intact.
    func refreshMultiSource(
        sources: [BenchmarkSourceID]? = nil,
        adapters overrideAdapters: [any BenchmarkSourceAdapter]? = nil
    ) async {
        let adapters = overrideAdapters ?? defaultAdapters(for: sources)
        guard !adapters.isEmpty else { return }
        let ids = Set(adapters.map(\.sourceID))
        guard refreshingSources.isDisjoint(with: ids) else { return }

        lastMultiSourceRefreshAttempt = .now
        refreshingSources.formUnion(ids)
        for id in ids { sourceIssues.removeValue(forKey: id) }
        defer { refreshingSources.subtract(ids) }

        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 25
        config.httpCookieStorage = nil
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }

        var working = multiSourceSnapshot
        var anyUpdated = false

        for adapter in adapters {
            guard governancePolicy.permits(sourceID: adapter.sourceID, receipt: adapter.license) else {
                sourceIssues[adapter.sourceID] = BenchmarkAdapterError.unauthorizedRestrictedSource(adapter.sourceID).localizedDescription
                continue
            }
            do {
                let prev = working.sourceReleases[adapter.sourceID]
                let outcome = try await adapter.fetchLatest(session: session, previousRelease: prev)
                switch outcome {
                case .notModified:
                    break
                case .updated(let ingest):
                    working = BenchmarkRegistryEngine.merging(
                        ingest: ingest,
                        into: working,
                        policy: governancePolicy,
                        generatedAt: .now,
                        isFixtureSnapshot: false
                    )
                    anyUpdated = true
                }
            } catch {
                sourceIssues[adapter.sourceID] = error.localizedDescription
            }
        }

        if anyUpdated {
            do {
                try await cacheMultiSourceSnapshot(working)
            } catch {
                issue = "Could not save refreshed benchmark snapshot: \(error.localizedDescription)"
            }
        }
    }

    var activeBenchmarkSourceID: BenchmarkSourceID {
        if let raw = preferences.selectedBenchmarkSourceID {
            let id = BenchmarkSourceID(raw)
            if multiSourceSnapshot.benchmarkSources.contains(id) { return id }
        }
        return multiSourceSnapshot.benchmarkSources.first ?? .liveBench
    }

    var activeBenchmarkMetricID: String {
        if let raw = preferences.selectedBenchmarkMetricID,
           let def = multiSourceSnapshot.metrics[raw],
           def.sourceID == activeBenchmarkSourceID {
            return raw
        }
        return multiSourceSnapshot.metrics(for: activeBenchmarkSourceID).first?.id ?? "livebench:overall"
    }

    var activeComparisonIDs: [String] {
        if let saved = preferences.multiSourceComparisonIDs {
            let valid = saved.filter { multiSourceSnapshot.model(id: $0) != nil }
            return valid
        }
        // Default initial selection: top 3 distinct families on the active metric so the dashboard is immediately useful
        let ranked = MultiSourceDashboardProjection.rankedBars(
            snapshot: multiSourceSnapshot,
            metricID: activeBenchmarkMetricID,
            providerFilter: preferences.publishedProviderIDs,
            selectedIDs: []
        )
        var seenFamilies = Set<String>()
        var picks: [String] = []
        for row in ranked where seenFamilies.insert(row.model.identity.familyKey).inserted {
            picks.append(row.model.id)
            if picks.count == 3 { break }
        }
        return picks
    }

    func toggleComparisonModel(_ modelID: String) {
        var ids = activeComparisonIDs
        if let idx = ids.firstIndex(of: modelID) {
            ids.remove(at: idx)
        } else {
            ids.append(modelID)
        }
        preferences.multiSourceComparisonIDs = ids
    }

    func swapComparisonVariant(_ newID: String, replacing oldID: String) {
        let updated = PublishedComparisonSelection.replacing(oldID, with: newID, in: activeComparisonIDs)
        preferences.multiSourceComparisonIDs = updated
    }

    func clearComparisonSelection() {
        preferences.multiSourceComparisonIDs = []
    }

    func saveNamedMultiSourceComparison(name: String, focusedMetricIDs: [String] = []) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !activeComparisonIDs.isEmpty else { return }
        var list = preferences.savedMultiSourceComparisons ?? []
        list.append(SavedMultiSourceComparison(
            name: trimmed,
            modelIDs: activeComparisonIDs,
            primarySourceID: activeBenchmarkSourceID,
            primaryMetricID: activeBenchmarkMetricID,
            focusedMetricIDs: focusedMetricIDs
        ))
        preferences.savedMultiSourceComparisons = list
    }

    func applySavedMultiSourceComparison(_ saved: SavedMultiSourceComparison) {
        preferences.selectedBenchmarkSourceID = saved.primarySourceID.rawValue
        preferences.selectedBenchmarkMetricID = saved.primaryMetricID
        preferences.multiSourceComparisonIDs = saved.modelIDs
    }

    func saveNamedPreferredRoster(name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let ids = preferences.roster.isEmpty ? activeComparisonIDs : Array(preferences.roster).sorted()
        guard !ids.isEmpty else { return }
        var list = preferences.savedPreferredRosters ?? []
        list.append(SavedPreferredRoster(
            name: trimmed,
            modelIDs: ids,
            baselineModelID: preferences.baselineModelID
        ))
        preferences.savedPreferredRosters = list
    }

    func applySavedPreferredRoster(_ saved: SavedPreferredRoster) {
        preferences.roster = Set(saved.modelIDs)
        preferences.multiSourceComparisonIDs = saved.modelIDs
        if let base = saved.baselineModelID {
            preferences.baselineModelID = base
        }
    }

    // MARK: Derived Intelligence

    var diffReport: CatalogDiffReport? {
        guard let catalog else { return nil }
        return CatalogDiffEngine.analyze(
            current: catalog,
            previous: history.previous(before: catalog),
            preferences: preferences
        )
    }

    var isStale: Bool {
        guard let catalog else { return false }
        return Date().timeIntervalSince(catalog.fetchedAt) > 86_400
    }

    // MARK: Demo Mode (DEBUG Only, In-Memory, Never Saved Over Real Data)

    #if DEBUG
    func activateDemoCatalog() {
        let demo = ModelIntelligenceDemoData.build()
        suppressPersist = true
        historyGeneration = UUID()
        historyLoad?.cancel()
        historyLoad = nil
        isDemoCatalog = true
        catalog = demo.current
        history = AACatalogHistory(snapshots: [demo.previous, demo.current])
        council = demo.council
        preferences = demo.prefs
        isOfflineCached = false
        issue = nil
        suppressPersist = false
    }

    func exitDemoCatalog() {
        guard isDemoCatalog else { return }
        suppressPersist = true
        isDemoCatalog = false
        preferences = files.load("preferences.json", as: ModelIntelligencePreferences.self) ?? .init()
        catalog = files.load("catalog.json", as: AACatalog.self)
        history = files.load("history.json", as: AACatalogHistory.self) ?? AACatalogHistory(snapshots: catalog.map { [$0] } ?? [])
        council = files.load("council.json", as: CouncilBenchmarkReport.self)
        issue = nil
        suppressPersist = false
    }
    #endif

    // MARK: Keychain Management

    private func readSecret(service: String, account: String = "api-key") -> String? {
        if files.isIsolated { return isolatedKeyValue["\(service)|\(account)"] }
        return ModelKeychain.read(service: service, account: account)
    }

    func assignKey(_ key: String) {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        if files.isIsolated {
            if trimmed.isEmpty { isolatedKeyValue.removeValue(forKey: "\(ModelKeychain.aaService)|api-key") }
            else { isolatedKeyValue["\(ModelKeychain.aaService)|api-key"] = trimmed }
            configured = !trimmed.isEmpty
            quotaRemaining = nil; quotaReset = nil; issue = nil
            return
        }
        do {
            try ModelKeychain.set(trimmed, service: ModelKeychain.aaService)
            configured = ModelKeychain.read(service: ModelKeychain.aaService) != nil
            quotaRemaining = nil; quotaReset = nil; issue = nil
        } catch { issue = error.localizedDescription }
    }

    func assignCouncilToken(_ token: String) {
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        if files.isIsolated {
            if trimmed.isEmpty { isolatedKeyValue.removeValue(forKey: "\(ModelKeychain.councilService)|token") }
            else { isolatedKeyValue["\(ModelKeychain.councilService)|token"] = trimmed }
            councilTokenConfigured = !trimmed.isEmpty
            return
        }
        do {
            try ModelKeychain.set(trimmed, service: ModelKeychain.councilService, account: "token")
            councilTokenConfigured = ModelKeychain.read(service: ModelKeychain.councilService, account: "token") != nil
        } catch { issue = error.localizedDescription }
    }

    // MARK: Artificial Analysis Free API Refresh (Rate-Limit Safe, Offline Resilient)

    func refresh() async {
        guard !refreshing else { return }
        if isDemoCatalog {
            issue = "Showing demo catalog. Add your free API key to load live data."
            return
        }
        issue = nil
        guard let key = readSecret(service: ModelKeychain.aaService) else {
            issue = ModelIntelligenceError.missingKey.localizedDescription
            return
        }
        if quotaRemaining == 0, let reset = quotaReset, reset > .now {
            issue = "Daily API quota resets \(reset.formatted()). Cached data retained."
            return
        }
        if let lastAttempt, Date().timeIntervalSince(lastAttempt) < 60 {
            issue = "Wait one minute between API refreshes."
            return
        }
        lastAttempt = .now
        refreshing = true
        let generation = historyGeneration
        defer { refreshing = false }

        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 25
        config.httpCookieStorage = nil
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }

        do {
            var models: [String: AAModel] = [:]
            var version: Double?
            var total: Int?
            for page in 1...20 {
                var request = URLRequest(url: URL(string: "https://artificialanalysis.ai/api/v2/language/models/free?page=\(page)")!)
                request.setValue(key, forHTTPHeaderField: "x-api-key")
                let (data, response) = try await session.data(for: request)
                guard let http = response as? HTTPURLResponse else { throw ModelIntelligenceError.invalidResponse }
                quotaRemaining = http.value(forHTTPHeaderField: "X-RateLimit-Remaining").flatMap(Int.init)
                quotaReset = http.value(forHTTPHeaderField: "X-RateLimit-Reset").flatMap(Double.init).map { Date(timeIntervalSince1970: $0) }
                guard http.statusCode == 200 else { throw ModelIntelligenceError.http(http.statusCode) }
                let result = try JSONDecoder().decode(AAFreePage.self, from: data)
                guard result.pagination.page == page, result.pagination.total_pages >= page,
                      version == nil || version == result.intelligence_index_version,
                      total == nil || total == result.pagination.total_pages else {
                    throw ModelIntelligenceError.inconsistent
                }
                version = result.intelligence_index_version
                total = result.pagination.total_pages
                for model in result.data {
                    guard models[model.id] == nil else { throw ModelIntelligenceError.inconsistent }
                    models[model.id] = model
                }
                if !result.pagination.has_more {
                    guard page == total, !models.isEmpty else { throw ModelIntelligenceError.incomplete }
                    let snapshot = AACatalog(
                        models: models.values.sorted { $0.id < $1.id },
                        fetchedAt: .now,
                        indexVersion: result.intelligence_index_version
                    )
                    guard generation == historyGeneration, !isDemoCatalog else { return }
                    try await cacheCatalog(snapshot)
                    await syncCouncilIfAvailable(force: false)
                    return
                }
                if quotaRemaining == 0 { throw ModelIntelligenceError.http(429) }
            }
            throw ModelIntelligenceError.incomplete
        } catch {
            if catalog != nil { isOfflineCached = true }
            issue = error.localizedDescription
        }
    }

    // MARK: Council Evidence Import & Automatic Synchronization

    func importCouncil(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            let data = try Data(contentsOf: url)
            let report = try decodeCouncilReport(from: data)
            try files.save(report, "council.json")
            #if os(iOS) || os(visionOS)
            if let bookmark = try? url.bookmarkData(options: [], includingResourceValuesForKeys: [.contentModificationDateKey], relativeTo: nil) {
                try? files.saveData(bookmark, "council-bookmark.dat")
                hasCouncilBookmark = true
            }
            #else
            if let bookmark = try? url.bookmarkData(options: [.withSecurityScope], includingResourceValuesForKeys: [.contentModificationDateKey], relativeTo: nil) {
                try? files.saveData(bookmark, "council-bookmark.dat")
                hasCouncilBookmark = true
            }
            #endif
            council = report
            lastCouncilSyncDate = .now
            issue = nil
        } catch {
            issue = "Council import: \(error.localizedDescription)"
        }
    }

    private func decodeCouncilReport(from data: Data) throws -> CouncilBenchmarkReport {
        if let report = try? JSONDecoder().decode(CouncilBenchmarkReport.self, from: data),
           report.leaderboards["__global__"] != nil {
            return report
        }
        if let standing = try? JSONDecoder().decode(CouncilStandingResponse.self, from: data) {
            return standing.toBenchmarkReport()
        }
        throw ModelIntelligenceError.invalidResponse
    }

    /// Refreshes Council evidence from whichever authorized local/host path is configured:
    /// 1) Authorized Council Host `GET /preferences?mode=equal`
    /// 2) Security-scoped bookmarked Council JSON export (auto-reloads when newer)
    /// 3) macOS local Council runtime CLI (`council benchmark --json`, read-only)
    func syncCouncilIfAvailable(force: Bool = false) async {
        guard !councilSyncing, !isDemoCatalog else { return }
        if !force, let last = lastCouncilSyncAttempt, Date().timeIntervalSince(last) < 60 { return }
        lastCouncilSyncAttempt = .now
        councilSyncing = true
        defer { councilSyncing = false }

        // Path A: Configured Council Host endpoint
        if let rawURL = preferences.councilEndpointURL?.trimmingCharacters(in: .whitespacesAndNewlines),
           !rawURL.isEmpty {
            if let synced = await fetchCouncilEndpoint(rawURL) {
                try? files.save(synced, "council.json")
                council = synced
                lastCouncilSyncDate = .now
                return
            } else if force {
                return
            }
        }

        // Path B: Security-scoped file bookmark auto-reload
        if let bmData = files.loadData("council-bookmark.dat") {
            var stale = false
            #if os(iOS) || os(visionOS)
            let url = try? URL(resolvingBookmarkData: bmData, options: [], relativeTo: nil, bookmarkDataIsStale: &stale)
            #else
            let url = try? URL(resolvingBookmarkData: bmData, options: [.withSecurityScope], relativeTo: nil, bookmarkDataIsStale: &stale)
            #endif
            if let url {
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                if let data = try? Data(contentsOf: url),
                   let report = try? decodeCouncilReport(from: data),
                   force || report.generated_at != council?.generated_at || report.total_comparisons != council?.total_comparisons {
                    try? files.save(report, "council.json")
                    council = report
                    lastCouncilSyncDate = .now
                    return
                }
            }
        }

        // Path C: macOS local Council runtime CLI (dynamic home directory lookup)
        #if os(macOS)
        if let cliReport = await Task.detached(priority: .utility, operation: { () -> CouncilBenchmarkReport? in
            let cliURL = FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Application Support/Council/runtime/council")
            guard FileManager.default.isExecutableFile(atPath: cliURL.path) else { return nil }
            let proc = Process()
            proc.executableURL = cliURL
            proc.arguments = ["benchmark", "--json"]
            let pipe = Pipe()
            proc.standardOutput = pipe
            proc.standardError = Pipe()
            do {
                try proc.run()
                let out = pipe.fileHandleForReading.readDataToEndOfFile()
                proc.waitUntilExit()
                guard proc.terminationStatus == 0, !out.isEmpty else { return nil }
                return try? JSONDecoder().decode(CouncilBenchmarkReport.self, from: out)
            } catch { return nil }
        }).value, cliReport.leaderboards["__global__"] != nil {
            try? files.save(cliReport, "council.json")
            council = cliReport
            lastCouncilSyncDate = .now
        }
        #endif
    }

    private func fetchCouncilEndpoint(_ rawBase: String) async -> CouncilBenchmarkReport? {
        guard var comps = URLComponents(string: rawBase),
              let scheme = comps.scheme?.lowercased(), scheme == "https" || scheme == "http" else {
            issue = ModelIntelligenceError.invalidEndpoint.localizedDescription
            return nil
        }
        if !comps.path.hasSuffix("/preferences") && !comps.path.hasSuffix("/benchmark") {
            let trimmedPath = comps.path.hasSuffix("/") ? String(comps.path.dropLast()) : comps.path
            comps.path = trimmedPath + "/preferences"
            comps.queryItems = [URLQueryItem(name: "mode", value: "equal")]
        }
        guard let url = comps.url else {
            issue = ModelIntelligenceError.invalidEndpoint.localizedDescription
            return nil
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 8
        if let token = readSecret(service: ModelKeychain.councilService, account: "token"), !token.isEmpty {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 8
        config.httpCookieStorage = nil
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
                issue = "Council sync returned an error. Previous report retained."
                return nil
            }
            return try decodeCouncilReport(from: data)
        } catch {
            issue = "Council sync failed: \(error.localizedDescription)"
            return nil
        }
    }

    static var hasLocalMacCouncilRuntime: Bool {
        #if os(macOS)
        let url = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Council/runtime/council")
        return FileManager.default.isExecutableFile(atPath: url.path)
        #else
        return false
        #endif
    }

    // MARK: Preference Mutations

    func toggleRoster(_ id: String) {
        if preferences.roster.contains(id) {
            preferences.roster.remove(id)
            preferences.favorites.remove(id)
            if preferences.baselineModelID == id {
                preferences.baselineModelID = preferences.roster.sorted().first
            }
        } else {
            preferences.roster.insert(id)
            if preferences.baselineModelID == nil {
                preferences.baselineModelID = id
            }
        }
    }

    func toggleFavorite(_ id: String) {
        if preferences.favorites.contains(id) { preferences.favorites.remove(id) }
        else {
            preferences.roster.insert(id)
            preferences.favorites.insert(id)
        }
    }

    func setBaseline(_ id: String) {
        preferences.roster.insert(id)
        preferences.baselineModelID = id
    }

    func toggleWatch(_ id: String) {
        if preferences.watchlist.contains(id) { preferences.watchlist.remove(id) }
        else { preferences.watchlist.insert(id) }
    }

    func toggleBenchmarkHidden(_ id: String) {
        if preferences.hiddenBenchmarks.contains(id) {
            preferences.hiddenBenchmarks.remove(id)
            if !preferences.prioritizedBenchmarks.contains(id) {
                preferences.prioritizedBenchmarks.append(id)
            }
        } else {
            // Keep at least one benchmark visible.
            if preferences.visiblePrioritizedBenchmarks.count > 1 || !preferences.prioritizedBenchmarks.contains(id) {
                preferences.hiddenBenchmarks.insert(id)
            }
        }
    }

    func moveBenchmarks(from source: IndexSet, to destination: Int) {
        var list = preferences.prioritizedBenchmarks
        list.move(fromOffsets: source, toOffset: destination)
        preferences.prioritizedBenchmarks = list
    }

    func ensureAllBenchmarksInPriorityList() {
        guard let catalog else { return }
        let existing = Set(preferences.prioritizedBenchmarks)
        var list = preferences.prioritizedBenchmarks
        for desc in catalog.availableBenchmarks() where !existing.contains(desc.id) {
            list.append(desc.id)
        }
        if list != preferences.prioritizedBenchmarks {
            preferences.prioritizedBenchmarks = list
        }
    }

    func applyQuickRoster(_ ids: Set<String>, baseline: String?) {
        preferences.roster = ids
        if let baseline, ids.contains(baseline) {
            preferences.baselineModelID = baseline
        } else {
            preferences.baselineModelID = ids.sorted().first
        }
        preferences.rosterInitializedFromProviders = true
        preferences.defaultScope = .overview
    }

    func autoInitializeRosterIfNeeded(activeReadings: [ProviderReading]) {
        guard let catalog, !isDemoCatalog, !preferences.rosterInitializedFromProviders, preferences.roster.isEmpty else { return }
        let primaryID = preferences.visiblePrioritizedBenchmarks.first(where: { $0.category == .quality })?.id
            ?? IntelligenceMetric.intelligence.rawValue
        let auto = RosterHierarchyBuilder.autoSelectedRoster(
            catalog: catalog,
            activeReadings: activeReadings,
            disabledTiers: preferences.disabledReasoningTiers,
            preferredTiers: preferences.preferredReasoningTierByFamily,
            primaryMetricID: primaryID
        )
        preferences.roster = auto.roster
        preferences.baselineModelID = auto.baselineID
        preferences.rosterInitializedFromProviders = true
    }

    func syncRosterFromActiveProviders(activeReadings: [ProviderReading]) {
        guard let catalog else { return }
        let primaryID = preferences.visiblePrioritizedBenchmarks.first(where: { $0.category == .quality })?.id
            ?? IntelligenceMetric.intelligence.rawValue
        let auto = RosterHierarchyBuilder.autoSelectedRoster(
            catalog: catalog,
            activeReadings: activeReadings,
            disabledTiers: preferences.disabledReasoningTiers,
            preferredTiers: preferences.preferredReasoningTierByFamily,
            primaryMetricID: primaryID
        )
        preferences.roster = auto.roster
        preferences.baselineModelID = auto.baselineID
        preferences.rosterInitializedFromProviders = true
    }

    func toggleProviderNode(_ provider: RosterHierarchyBuilder.ProviderNode) {
        var copy = preferences
        RosterHierarchyBuilder.toggleProvider(provider, preferences: &copy)
        preferences = copy
    }

    func toggleFamilyNode(_ family: RosterHierarchyBuilder.FamilyNode) {
        var copy = preferences
        RosterHierarchyBuilder.toggleFamily(family, preferences: &copy)
        preferences = copy
    }

    func toggleVariantModel(_ model: AAModel) {
        var copy = preferences
        RosterHierarchyBuilder.toggleVariant(model, preferences: &copy)
        preferences = copy
    }

    /// Sets a model family's preferred reasoning tier; when the family is rostered, the
    /// rostered sibling variants are swapped for exactly this variant.
    func setFamilyReasoningVariant(_ variant: AAModel, family: RosterHierarchyBuilder.FamilyNode) {
        var copy = preferences
        RosterHierarchyBuilder.selectFamilyVariant(variant, family: family, preferences: &copy)
        preferences = copy
    }

    func toggleReasoningTier(_ tier: CanonicalReasoningTier, activeReadings: [ProviderReading]) {
        guard let catalog else { return }
        var copy = preferences
        RosterHierarchyBuilder.toggleReasoningTier(tier, in: catalog, activeReadings: activeReadings, preferences: &copy)
        preferences = copy
    }

    func saveWorkload(_ workload: RepresentativeWorkload) {
        if let idx = preferences.workloads.firstIndex(where: { $0.id == workload.id }) {
            preferences.workloads[idx] = workload
        } else {
            preferences.workloads.append(workload)
        }
        preferences.selectedWorkloadID = workload.id
    }

    func deleteWorkload(id: UUID) {
        guard preferences.workloads.count > 1 else { return }
        preferences.workloads.removeAll { $0.id == id }
        if preferences.selectedWorkloadID == id {
            preferences.selectedWorkloadID = preferences.workloads.first?.id
        }
    }

    func acknowledgeDigest(_ id: String) {
        preferences.acknowledgedDigestIDs.insert(id)
    }

    func clearCouncilBookmark() {
        files.remove("council-bookmark.dat")
        hasCouncilBookmark = false
    }
}
