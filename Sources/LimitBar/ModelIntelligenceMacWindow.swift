#if DEBUG || ROOMIES_INTERNAL_TEST
import AppKit
import Charts
import LimitBarKit
import Security
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Self-Contained Mac Store (Shares exact JSON files & Keychain service with iOS/iPad/Duo/Vision)

@MainActor
final class MacModelIntelligenceStore: ObservableObject {
    static let shared = MacModelIntelligenceStore()

    private let folder: URL
    private var suppressPersist = false
    private var lastAttempt: Date?

    @Published var preferences: ModelIntelligencePreferences {
        didSet {
            guard !suppressPersist, !isDemoCatalog else { return }
            try? save(preferences, "preferences.json")
        }
    }
    @Published private(set) var catalog: AACatalog?
    @Published private(set) var history: AACatalogHistory
    @Published private(set) var council: CouncilBenchmarkReport?
    @Published private(set) var isDemoCatalog = false
    @Published private(set) var configured = false
    @Published private(set) var refreshing = false
    @Published private(set) var councilSyncing = false
    @Published private(set) var isOfflineCached = false
    @Published private(set) var quotaRemaining: Int?
    @Published var issue: String?

    private init() {
        folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("PrivateModelIntelligence", isDirectory: true)
        let loadedPrefs: ModelIntelligencePreferences = Self.loadStatic(from: folder, "preferences.json") ?? .init()
        let loadedCat: AACatalog? = Self.loadStatic(from: folder, "catalog.json")
        let loadedHist: AACatalogHistory = Self.loadStatic(from: folder, "history.json") ?? AACatalogHistory(snapshots: loadedCat.map { [$0] } ?? [])
        let loadedCouncil: CouncilBenchmarkReport? = Self.loadStatic(from: folder, "council.json")

        _preferences = Published(initialValue: loadedPrefs)
        _catalog = Published(initialValue: loadedCat)
        _history = Published(initialValue: loadedHist)
        _council = Published(initialValue: loadedCouncil)
        _configured = Published(initialValue: Self.readKey() != nil)

        #if DEBUG
        if CommandLine.arguments.contains("--models-demo") {
            activateDemoCatalog()
        }
        #endif
    }

    private static func loadStatic<T: Decodable>(from folder: URL, _ name: String) -> T? {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent(name)) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    private func save<T: Encodable>(_ value: T, _ name: String) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var url = folder
        var rv = URLResourceValues()
        rv.isExcludedFromBackup = true
        try? url.setResourceValues(rv)
        try JSONEncoder().encode(value).write(to: folder.appendingPathComponent(name), options: [.atomic])
    }

    private static var keychainQuery: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "Roomies.ArtificialAnalysis.personal",
         kSecAttrAccount as String: "api-key"]
    }

    private static func readKey() -> String? {
        var q = keychainQuery
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    func assignKey(_ raw: String) {
        let key = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let data = Data(key.utf8)
        if key.isEmpty {
            SecItemDelete(Self.keychainQuery as CFDictionary)
            configured = false
            issue = nil
            return
        }
        let status = SecItemUpdate(Self.keychainQuery as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            var q = Self.keychainQuery
            q[kSecValueData as String] = data
            q[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            let add = SecItemAdd(q as CFDictionary, nil)
            if add != errSecSuccess { issue = "Keychain write failed (\(add))."; return }
        } else if status != errSecSuccess {
            issue = "Keychain update failed (\(status))."; return
        }
        configured = Self.readKey() != nil
        issue = nil
    }

    func refresh() async {
        guard !refreshing else { return }
        if isDemoCatalog { issue = "Showing demo catalog. Add your free API key for live data."; return }
        guard let key = Self.readKey() else { issue = "Add your free Artificial Analysis API key first."; return }
        if let lastAttempt, Date().timeIntervalSince(lastAttempt) < 60 { issue = "Wait one minute between refreshes."; return }
        lastAttempt = .now
        refreshing = true
        issue = nil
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
                var req = URLRequest(url: URL(string: "https://artificialanalysis.ai/api/v2/language/models/free?page=\(page)")!)
                req.setValue(key, forHTTPHeaderField: "x-api-key")
                let (data, resp) = try await session.data(for: req)
                guard let http = resp as? HTTPURLResponse else { throw URLError(.badServerResponse) }
                quotaRemaining = http.value(forHTTPHeaderField: "X-RateLimit-Remaining").flatMap(Int.init)
                guard http.statusCode == 200 else {
                    issue = http.statusCode == 401 ? "API key rejected (401)." : "HTTP \(http.statusCode). Cached data retained."
                    if catalog != nil { isOfflineCached = true }
                    return
                }
                let result = try JSONDecoder().decode(AAFreePage.self, from: data)
                version = result.intelligence_index_version
                total = result.pagination.total_pages
                for m in result.data { models[m.id] = m }
                if !result.pagination.has_more {
                    guard page == total, !models.isEmpty else { issue = "Incomplete catalog pagination."; return }
                    let snap = AACatalog(models: models.values.sorted { $0.id < $1.id }, fetchedAt: .now, indexVersion: version ?? result.intelligence_index_version)
                    try save(snap, "catalog.json")
                    var nextHist = history
                    if nextHist.record(snap) {
                        try save(nextHist, "history.json")
                        history = nextHist
                    }
                    catalog = snap
                    isOfflineCached = false
                    return
                }
            }
        } catch {
            if catalog != nil { isOfflineCached = true }
            issue = error.localizedDescription
        }
    }

    func syncLocalCouncilCLI() async {
        guard !councilSyncing, !isDemoCatalog else { return }
        councilSyncing = true
        defer { councilSyncing = false }
        let report = await Task.detached(priority: .utility) { () -> CouncilBenchmarkReport? in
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
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                proc.waitUntilExit()
                guard proc.terminationStatus == 0, !data.isEmpty else { return nil }
                return try? JSONDecoder().decode(CouncilBenchmarkReport.self, from: data)
            } catch { return nil }
        }.value
        if let report, report.leaderboards["__global__"] != nil {
            try? save(report, "council.json")
            council = report
            issue = nil
        } else {
            issue = "Local Council CLI not found or returned no report."
        }
    }

    func importCouncil(from url: URL) {
        do {
            let data = try Data(contentsOf: url)
            if let report = try? JSONDecoder().decode(CouncilBenchmarkReport.self, from: data), report.leaderboards["__global__"] != nil {
                try save(report, "council.json")
                council = report
                issue = nil
            } else if let standing = try? JSONDecoder().decode(CouncilStandingResponse.self, from: data) {
                let converted = standing.toBenchmarkReport()
                try save(converted, "council.json")
                council = converted
                issue = nil
            } else {
                issue = "Unrecognized Council JSON format."
            }
        } catch {
            issue = "Council import failed: \(error.localizedDescription)"
        }
    }

    var diffReport: CatalogDiffReport? {
        guard let catalog else { return nil }
        return CatalogDiffEngine.analyze(current: catalog, previous: history.previous(before: catalog), preferences: preferences)
    }

    static var hasLocalCouncilCLI: Bool {
        let cliURL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Council/runtime/council")
        return FileManager.default.isExecutableFile(atPath: cliURL.path)
    }

    #if DEBUG
    func activateDemoCatalog() {
        let now = Date()
        let day: TimeInterval = 86_400
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.timeZone = TimeZone(secondsFromGMT: 0)
        df.dateFormat = "yyyy-MM-dd"
        func iso(_ d: Double) -> String { df.string(from: now.addingTimeInterval(-d * day)) }
        let ant = AAModel.Creator(id: "anthropic", name: "Anthropic")
        let oai = AAModel.Creator(id: "openai", name: "OpenAI")
        let goo = AAModel.Creator(id: "google", name: "Google")
        let dsk = AAModel.Creator(id: "deepseek", name: "DeepSeek")

        func mk(_ id: String, _ name: String, _ c: AAModel.Creator, _ rel: Double,
                _ intel: Double, _ code: Double?, _ agentic: Double?, _ spd: Double?, _ inP: Double?, _ outP: Double?) -> AAModel {
            AAModel(
                id: id, name: name, slug: id, release_date: iso(rel), model_creator: c,
                evaluations: [
                    "artificial_analysis_intelligence_index": intel,
                    "artificial_analysis_coding_index": code,
                    "artificial_analysis_agentic_index": agentic,
                ],
                pricing: ["price_1m_input_tokens": inP, "price_1m_output_tokens": outP],
                performance_v3: spd.map { ["mean_output_tokens_per_second": $0] }
            )
        }
        let prev = AACatalog(models: [
            mk("mac-opus-high", "Claude Opus 5.5 (High)", ant, 45, 64.2, 61.5, 66.0, 58, 5.0, 25.0),
            mk("mac-sol-med", "GPT-6.2 Sol (Medium)", oai, 50, 62.0, 60.2, 61.5, 86, 2.0, 10.0),
        ], fetchedAt: now.addingTimeInterval(-3 * day), indexVersion: 5.0)
        let cur = AACatalog(models: [
            mk("mac-opus-high", "Claude Opus 5.5 (High)", ant, 45, 65.4, 62.8, 67.2, 58, 4.0, 20.0),
            mk("mac-opus-med", "Claude Opus 5.5 (Medium)", ant, 45, 63.6, 60.9, 63.8, 76, 4.0, 20.0),
            mk("mac-opus-low", "Claude Opus 5.5 (Low)", ant, 45, 57.9, 55.2, 56.5, 96, 4.0, 20.0),
            mk("mac-sol-high", "GPT-6.2 Sol (High)", oai, 50, 65.8, 63.1, 65.4, 62, 2.5, 12.0),
            mk("mac-sol-med", "GPT-6.2 Sol (Medium)", oai, 50, 62.6, 60.8, 62.1, 86, 2.0, 10.0),
            mk("mac-gem-pro", "Gemini 4 Pro (High)", goo, 68, 63.5, 59.4, 60.8, 74, 4.0, 20.0),
            mk("mac-gem-flash", "Gemini 4 Flash", goo, 42, 57.5, 54.0, 52.8, 182, 1.5, 7.5),
            mk("mac-astra-high", "GPT-6.2 Astra (High)", oai, 5, 68.1, 65.0, 67.6, 48, 8.0, 40.0),
            mk("mac-deepseek-v4", "DeepSeek V4 (Thinking)", dsk, 8, 63.8, 61.2, 60.5, 138, 0.55, 2.2),
            mk("mac-opus-max", "Claude Opus 5.5 (Max)", ant, 3, 66.3, 63.4, 68.1, 41, 4.0, 20.0),
        ], fetchedAt: now.addingTimeInterval(-600), indexVersion: 5.1)

        var p = ModelIntelligencePreferences()
        p.roster = ["mac-opus-high", "mac-opus-med", "mac-opus-low", "mac-sol-high", "mac-sol-med", "mac-gem-pro", "mac-gem-flash"]
        p.baselineModelID = "mac-opus-high"
        p.favorites = ["mac-opus-high", "mac-sol-med"]
        p.councilLinks = ["mac-opus-high": "claude|claude-opus-5-5|cli", "mac-sol-med": "codex|gpt-6.2-sol|cli"]
        let report = CouncilBenchmarkReport(
            generated_at: ISO8601DateFormatter().string(from: now.addingTimeInterval(-1800)),
            total_comparisons: 18,
            leaderboards: ["__global__": .init(entries: [
                .init(contestant_id: "claude|claude-opus-5-5|cli", personal_index: 69.2, index_ci_low: 61.4, index_ci_high: 76.8, n_raw: 18, n_eff: 16.4, gate: "verified", wins: 13, losses: 3, ties: 2),
                .init(contestant_id: "codex|gpt-6.2-sol|cli", personal_index: 64.5, index_ci_low: 55.2, index_ci_high: 73.1, n_raw: 11, n_eff: 9.8, gate: "emerging", wins: 7, losses: 3, ties: 1),
            ])]
        )
        suppressPersist = true
        isDemoCatalog = true
        catalog = cur
        history = AACatalogHistory(snapshots: [prev, cur])
        council = report
        preferences = p
        suppressPersist = false
    }
    #endif
}

// MARK: - Popover Summary Section (Menu Bar)

struct ModelsPopoverSection: View {
    @ObservedObject var store: Store
    @StateObject private var modelStore = MacModelIntelligenceStore.shared

    var body: some View {
        let now = Date()
        let readings: [ProviderReading] = Vendor.allCases.compactMap { v in
            guard let snap = store.snaps[v], snap.state != .disabled else { return nil }
            let q = CompanionExport.provider(snap)
            return ProviderReading(quota: q, source: SourceDevice(id: "mac", name: "This Mac"), generatedAt: now, origin: .collector)
        }
        let bridge = RoomiesModelBridge(readings: readings, now: now)
        let ready = modelStore.catalog.flatMap { bridge.bestAvailableNow(in: $0, preferences: modelStore.preferences) }
        let rosterModels = (modelStore.catalog?.models ?? []).filter { modelStore.preferences.roster.contains($0.id) }
        let primary = modelStore.preferences.visiblePrioritizedBenchmarks.first(where: { $0.category == .quality }) ?? .canonical(.intelligence)

        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Model Intelligence").font(.system(size: 12, weight: .semibold))
                Spacer()
                if modelStore.isDemoCatalog {
                    Text("Test data").font(.system(size: 9.5, weight: .bold)).foregroundStyle(.orange)
                } else if let cat = modelStore.catalog {
                    Text("AA v\(cat.indexVersion.formatted())").font(.system(size: 10)).foregroundStyle(.secondary)
                }
            }

            if let ready {
                HStack(spacing: 6) {
                    Circle().fill(ready.preferredModelIsConstrained ? Color.orange : Color.green).frame(width: 6, height: 6)
                    Text(ready.preferredModelIsConstrained ? "Switch to \(ready.model.name)" : "Best ready: \(ready.model.name)")
                        .font(.system(size: 11, weight: .medium)).lineLimit(1)
                    Spacer()
                    if let rem = ready.context.bindingRemainingPercent {
                        Text("\(QuotaFormat.percent(rem)) left").font(.system(size: 10).monospacedDigit()).foregroundStyle(.secondary)
                    }
                }
            }

            if rosterModels.isEmpty {
                Text("Open the workspace to connect your free AA key, configure benchmarks, or sync local Council results.")
                    .font(.system(size: 10.5)).foregroundStyle(.secondary)
            } else {
                ForEach(rosterModels.prefix(3)) { m in
                    HStack {
                        Text(m.name).font(.system(size: 11)).lineLimit(1)
                        Spacer()
                        Text(m.value(for: primary.id).map { $0.formatted(.number.precision(.fractionLength(0...1))) } ?? "—")
                            .font(.system(size: 11, weight: .semibold).monospacedDigit())
                    }
                }
            }

            HStack {
                Button("Open Workspace…") {
                    ModelIntelligenceMacWindow.shared.show(limitBarStore: store)
                }
                .controlSize(.small)
                Spacer()
                if MacModelIntelligenceStore.hasLocalCouncilCLI {
                    Button("Sync Council") {
                        Task { await modelStore.syncLocalCouncilCLI() }
                    }
                    .controlSize(.small)
                    .disabled(modelStore.councilSyncing)
                }
            }
        }
        .padding(10)
        .panelCard()
    }
}

// MARK: - Resizable Native Mac Window (980×680)

@MainActor
final class ModelIntelligenceMacWindow: NSObject {
    static let shared = ModelIntelligenceMacWindow()
    private var window: NSWindow?

    func show(limitBarStore: Store) {
        if let window {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        let host = NSHostingController(rootView: MacModelIntelligenceWorkspaceView(limitBarStore: limitBarStore))
        let win = NSWindow(contentViewController: host)
        win.title = "Roomies — Model Intelligence"
        win.setContentSize(NSSize(width: 1040, height: 740))
        win.minSize = NSSize(width: 820, height: 560)
        win.styleMask = [.titled, .closable, .miniaturizable, .resizable]
        win.center()
        win.isReleasedWhenClosed = false
        window = win
        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func close() { window?.close() }

    #if DEBUG
    func snapshotPNG(limitBarStore: Store, to path: String) {
        show(limitBarStore: limitBarStore)
        guard let win = window, let content = win.contentView else {
            NSApp.terminate(nil)
            return
        }
        win.setContentSize(NSSize(width: 1040, height: 740))
        win.center()
        win.orderFrontRegardless()
        win.layoutIfNeeded()
        content.layoutSubtreeIfNeeded()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
            win.displayIfNeeded()
            content.layoutSubtreeIfNeeded()
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            proc.arguments = ["-x", "-o", "-l", "\(win.windowNumber)", path]
            try? proc.run()
            proc.waitUntilExit()
            if proc.terminationStatus != 0 || !FileManager.default.fileExists(atPath: path) {
                fputs("screencapture failed (status=\(proc.terminationStatus)), falling back to ImageRenderer\n", stderr)
                let view = MacModelIntelligenceWorkspaceView(limitBarStore: limitBarStore)
                    .frame(width: 980, height: 680)
                    .background(Color(nsColor: .windowBackgroundColor))
                let renderer = ImageRenderer(content: view)
                renderer.scale = 2.0
                if let nsImg = renderer.nsImage,
                   let tiff = nsImg.tiffRepresentation,
                   let rep = NSBitmapImageRep(data: tiff),
                   let png = rep.representation(using: .png, properties: [:]) {
                    let url = URL(fileURLWithPath: path)
                    try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try? png.write(to: url, options: .atomic)
                }
            }
            win.close()
            NSApp.terminate(nil)
        }
    }
    #endif
}

struct MacModelIntelligenceWorkspaceView: View {
    @ObservedObject var limitBarStore: Store
    @StateObject private var modelStore = MacModelIntelligenceStore.shared
    @State private var scope: ModelWorkspaceScope = .overview
    @State private var chartMode: ModelChartMode = .valueFrontier
    @State private var selectedModelID: String? = nil
    @State private var keyEntry = ""
    @State private var showKeySheet = false
    @State private var showProvidersSheet = false

    private var readings: [ProviderReading] {
        let now = Date()
        return Vendor.allCases.compactMap { v in
            guard let snap = limitBarStore.snaps[v], snap.state != .disabled else { return nil }
            return ProviderReading(quota: CompanionExport.provider(snap), source: SourceDevice(id: "mac", name: "This Mac"), generatedAt: now, origin: .collector)
        }
    }
    private var catalogModels: [AAModel] { modelStore.catalog?.models ?? [] }
    private var rosterModels: [AAModel] {
        catalogModels.filter { modelStore.preferences.roster.contains($0.id) }
            .sorted { ($0.value(.intelligence) ?? -1) > ($1.value(.intelligence) ?? -1) }
    }
    private var baseline: AAModel? {
        modelStore.preferences.effectiveBaselineID(in: modelStore.catalog).flatMap { modelStore.catalog?.model(id: $0) }
    }
    private var activeModel: AAModel? {
        selectedModelID.flatMap { modelStore.catalog?.model(id: $0) } ?? baseline ?? rosterModels.first ?? catalogModels.first
    }
    private var primaryQuality: BenchmarkDescriptor {
        modelStore.preferences.visiblePrioritizedBenchmarks.first(where: { $0.category == .quality }) ?? .canonical(.intelligence)
    }

    var body: some View {
        let bridge = RoomiesModelBridge(readings: readings, now: Date())
        HSplitView {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .center, spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 8) {
                            Text("Model Intelligence").font(.title2.bold()).lineLimit(1)
                            if modelStore.isDemoCatalog {
                                Text("Test data").font(.caption.bold()).foregroundStyle(.orange)
                                    .padding(.horizontal, 7).padding(.vertical, 2)
                                    .background(Capsule().fill(Color.orange.opacity(0.16)))
                                    .fixedSize()
                            }
                        }
                        if let cat = modelStore.catalog {
                            Text("AA v\(cat.indexVersion.formatted()) · \(cat.fetchedAt.formatted(.relative(presentation: .named)))"
                                 + (modelStore.council.map { " · Council \($0.total_comparisons) comparisons" } ?? ""))
                                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                    Spacer(minLength: 8)
                    if MacModelIntelligenceStore.hasLocalCouncilCLI {
                        Button("Sync Council") { Task { await modelStore.syncLocalCouncilCLI() } }
                            .disabled(modelStore.councilSyncing)
                            .fixedSize()
                    }
                    Button("Providers & Tiers") { showProvidersSheet = true }.fixedSize()
                    Button("API Key") { showKeySheet = true }.fixedSize()
                    Button("Refresh") { Task { await modelStore.refresh() } }
                        .disabled(modelStore.refreshing || !modelStore.configured)
                        .fixedSize()
                }

                Picker("Scope", selection: $scope) {
                    ForEach(ModelWorkspaceScope.allCases) { s in Text(s.title).tag(s) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(maxWidth: 460)

                if let issue = modelStore.issue {
                    Text(issue).font(.caption).foregroundStyle(.orange)
                }

                if modelStore.catalog == nil {
                    Spacer()
                    VStack(spacing: 12) {
                        Image(systemName: "chart.xyaxis.line").font(.system(size: 44)).foregroundStyle(.secondary)
                        Text("Connect your free Artificial Analysis API key").font(.headline)
                        Text("Shares the exact local preferences, snapshots, and Council evidence with Roomies on iPhone, iPad, and Duo.")
                            .font(.subheadline).foregroundStyle(.secondary)
                        HStack {
                            Button("Add API Key") { showKeySheet = true }.buttonStyle(.borderedProminent)
                            #if DEBUG
                            Button("Preview Demo Catalog") { modelStore.activateDemoCatalog() }
                            #endif
                        }
                    }
                    .frame(maxWidth: .infinity)
                    Spacer()
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 14) {
                            if scope == .overview {
                                macChartCard
                                macRosterTable(bridge: bridge)
                            } else if scope == .releases {
                                macReleasesView
                            } else if scope == .value {
                                macValueView
                            } else {
                                macRosterTable(bridge: bridge, allModels: scope == .discover)
                            }
                        }
                    }
                }

                HStack {
                    Link("Data: Artificial Analysis", destination: URL(string: "https://artificialanalysis.ai")!)
                    Spacer()
                    Text("Personal use only · API list prices ≠ subscription fees")
                }
                .font(.caption2).foregroundStyle(.secondary)
            }
            .padding(18)
            .frame(minWidth: 540, maxWidth: .infinity, maxHeight: .infinity)

            // Pinned Right Inspector
            if let model = activeModel {
                macInspector(model, bridge: bridge)
                    .frame(minWidth: 260, idealWidth: 300, maxWidth: 340, maxHeight: .infinity)
            }
        }
        .sheet(isPresented: $showKeySheet) {
            VStack(alignment: .leading, spacing: 12) {
                Text("Artificial Analysis Free API Key").font(.headline)
                SecureField("Paste key (stored in macOS Keychain)", text: $keyEntry)
                HStack {
                    Spacer()
                    Button("Cancel") { keyEntry = ""; showKeySheet = false }
                    Button("Save") {
                        modelStore.assignKey(keyEntry); keyEntry = ""; showKeySheet = false
                    }.buttonStyle(.borderedProminent).disabled(keyEntry.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .padding(20)
            .frame(width: 400)
        }
        .sheet(isPresented: $showProvidersSheet) {
            MacProviderHierarchySheet(modelStore: modelStore, activeReadings: readings)
        }
    }

    private var macChartCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(chartMode.subtitle).font(.headline)
                Spacer()
                Picker("Chart", selection: $chartMode) {
                    ForEach([ModelChartMode.valueFrontier, .speedVsIntelligence, .reasoningReturns], id: \.self) { m in
                        Text(m.title).tag(m)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 260)
            }

            let pts = rosterModels.compactMap { m -> (AAModel, Double, Double)? in
                let x: Double? = (chartMode == .speedVsIntelligence)
                    ? m.value(.speed)
                    : WorkloadCostEstimator.estimate(for: m, workload: modelStore.preferences.activeWorkload)?.monthlyUSD
                guard let xv = x, let yv = m.value(for: primaryQuality.id) else { return nil }
                return (m, xv, yv)
            }
            let frontierIDs: Set<String> = chartMode == .speedVsIntelligence
                ? WorkloadCostEstimator.speedParetoFrontier(models: rosterModels, qualityMetricID: primaryQuality.id)
                : WorkloadCostEstimator.paretoFrontier(
                    models: rosterModels,
                    qualityMetricID: primaryQuality.id,
                    costEstimator: { WorkloadCostEstimator.estimate(for: $0, workload: modelStore.preferences.activeWorkload)?.monthlyUSD }
                )
            let frontierLine = pts.filter { frontierIDs.contains($0.0.id) }.sorted { $0.1 < $1.1 }
            let ys = pts.map(\.2)
            let xs = pts.map(\.1)
            Chart {
                ForEach(frontierLine, id: \.0.id) { item in
                    LineMark(
                        x: .value(chartMode == .speedVsIntelligence ? "tok/s" : "Monthly API $", item.1),
                        y: .value(primaryQuality.shortTitle, item.2),
                        series: .value("Series", "Frontier")
                    )
                    .foregroundStyle(Color.accentColor.opacity(0.55))
                    .lineStyle(StrokeStyle(lineWidth: 2, dash: [5, 3]))
                }
                ForEach(pts, id: \.0.id) { item in
                    let isBase = baseline?.id == item.0.id
                    let isSel = activeModel?.id == item.0.id
                    let isGemPro = item.0.name.contains("Gemini 4 Pro")
                    let pos: AnnotationPosition = isGemPro ? .bottomTrailing : (isBase ? .top : .topLeading)
                    PointMark(
                        x: .value(chartMode == .speedVsIntelligence ? "tok/s" : "Monthly API $", item.1),
                        y: .value(primaryQuality.shortTitle, item.2)
                    )
                    .symbol(isBase ? .diamond : .circle)
                    .symbolSize(isSel ? 180 : (isBase ? 140 : 100))
                    .foregroundStyle(macCreatorColor(item.0))
                    .annotation(position: pos, spacing: 5) {
                        Text(macShortName(item.0))
                            .font(.system(size: 10, weight: (isBase || isSel) ? .bold : .medium))
                            .foregroundStyle((isBase || isSel) ? Color.primary : Color.secondary)
                            .lineLimit(1)
                    }
                }
            }
            .chartXScale(domain: 0...max(1, (xs.max() ?? 100) * 1.24))
            .chartYScale(domain: ((ys.min() ?? 45) - 3)...((ys.max() ?? 70) + 3))
            .chartXAxisLabel(chartMode == .speedVsIntelligence ? "Output tok/s" : "Monthly workload API cost ($)")
            .chartYAxisLabel(primaryQuality.shortTitle)
            .frame(height: 235)
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color.primary.opacity(0.04)))
    }

    private func macShortName(_ model: AAModel) -> String {
        let info = model.reasoningVariant
        let fam = info.familyTitle
            .replacingOccurrences(of: "Claude ", with: "")
            .replacingOccurrences(of: "Gemini ", with: "Gem ")
        if let v = info.variantLabel {
            return "\(fam) · \(v.replacingOccurrences(of: "Medium", with: "Med"))"
        }
        return fam
    }

    private func macRosterTable(bridge: RoomiesModelBridge, allModels: Bool = false) -> some View {
        let rows = allModels ? catalogModels : rosterModels
        return VStack(alignment: .leading, spacing: 6) {
            Text(allModels ? "Catalog (\(rows.count))" : "Your Roster (\(rows.count))")
                .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            ForEach(rows) { m in
                let cost = WorkloadCostEstimator.estimate(for: m, workload: modelStore.preferences.activeWorkload)
                let ctx = bridge.context(for: m, preferences: modelStore.preferences)
                HStack(spacing: 12) {
                    Circle().fill(macCreatorColor(m)).frame(width: 8, height: 8)
                    Text(m.name).font(.subheadline.weight(baseline?.id == m.id ? .bold : .medium)).lineLimit(1)
                    if baseline?.id == m.id {
                        Text("BASE").font(.system(size: 9, weight: .bold)).foregroundStyle(Color.accentColor)
                    }
                    Spacer()
                    if let rem = ctx.bindingRemainingPercent {
                        Text("\(QuotaFormat.percent(rem)) left").font(.caption2.monospacedDigit()).foregroundStyle(.green)
                    }
                    Text(m.value(.speed).map { "\(Int($0)) tok/s" } ?? "—").font(.caption.monospacedDigit()).frame(width: 72, alignment: .trailing)
                    Text(cost.map { String(format: "$%.1f/mo", $0.monthlyUSD) } ?? "—").font(.caption.monospacedDigit()).frame(width: 74, alignment: .trailing)
                    Text(m.value(for: primaryQuality.id).map { $0.formatted(.number.precision(.fractionLength(0...1))) } ?? "—")
                        .font(.subheadline.monospacedDigit().bold()).frame(width: 44, alignment: .trailing)
                }
                .padding(.horizontal, 10).padding(.vertical, 7)
                .background(RoundedRectangle(cornerRadius: 8).fill(activeModel?.id == m.id ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.03)))
                .onTapGesture { selectedModelID = m.id }
            }
        }
    }

    @ViewBuilder
    private var macReleasesView: some View {
        if let diff = modelStore.diffReport {
            if let shift = diff.methodologyChanged {
                Text("AA methodology updated: v\(shift.fromVersion.formatted()) → v\(shift.toVersion.formatted()). Cross-version shifts are flagged.")
                    .font(.caption).foregroundStyle(.orange)
            }
            ForEach(diff.frontierUpgrades + diff.valueAlternatives + diff.familyVariants) { item in
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.model.name).font(.subheadline.weight(.bold))
                        Text("\(item.verdict.title) · \(item.headlineReason)").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Inspect") { selectedModelID = item.model.id }.controlSize(.small)
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.04)))
            }
        }
    }

    private var macValueView: some View {
        let w = modelStore.preferences.activeWorkload
        return VStack(alignment: .leading, spacing: 10) {
            Text("Workload: \(w.name) (\(w.summary))").font(.headline)
            let entries = rosterModels.compactMap { m -> (AAModel, WorkloadCostEstimate)? in
                guard let e = WorkloadCostEstimator.estimate(for: m, workload: w) else { return nil }
                return (m, e)
            }.sorted { $0.1.monthlyUSD < $1.1.monthlyUSD }
            Chart(entries, id: \.0.id) { item in
                BarMark(x: .value("$/mo", item.1.monthlyUSD), y: .value("Model", item.0.name))
                    .foregroundStyle(macCreatorColor(item.0))
                    .cornerRadius(4)
            }
            .frame(height: max(180, CGFloat(entries.count) * 32))
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color.primary.opacity(0.04)))
    }

    private func macInspector(_ model: AAModel, bridge: RoomiesModelBridge) -> some View {
        let cost = WorkloadCostEstimator.estimate(for: model, workload: modelStore.preferences.activeWorkload)
        let councilID = modelStore.preferences.councilLinks[model.id]
        let councilEntry = councilID.flatMap { id in modelStore.council?.global.first(where: { $0.id == id }) }

        return ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(model.name).font(.headline)
                    Text("\(model.model_creator.name) · \(model.release_date ?? "Unknown")").font(.caption).foregroundStyle(.secondary)
                    HStack {
                        Button(baseline?.id == model.id ? "Baseline" : "Set Baseline") {
                            modelStore.preferences.baselineModelID = model.id
                        }
                        .disabled(baseline?.id == model.id)
                        .controlSize(.small)
                    }
                }
                Divider()
                VStack(alignment: .leading, spacing: 6) {
                    Text("Benchmarks vs Baseline").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    ForEach(modelStore.preferences.visiblePrioritizedBenchmarks) { desc in
                        let v = model.value(for: desc.id)
                        let d = (baseline != nil && baseline?.id != model.id) ? AACatalog.directionalDelta(model: model, vs: baseline!, benchmarkID: desc.id) : nil
                        HStack {
                            Text(desc.title).font(.caption)
                            Spacer()
                            if let d, abs(d) > 0.05 {
                                Text("\(d > 0 ? "+" : "")\(d.formatted(.number.precision(.fractionLength(0...1))))")
                                    .font(.caption2.monospacedDigit()).foregroundStyle(d > 0 ? Color.green : Color.orange)
                            }
                            Text(v.map { $0.formatted(.number.precision(.fractionLength(0...1))) } ?? "—")
                                .font(.caption.monospacedDigit().bold())
                        }
                    }
                }
                Divider()
                VStack(alignment: .leading, spacing: 4) {
                    Text("Workload Cost").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    if let cost {
                        Text(String(format: "$%.2f / month est. API", cost.monthlyUSD)).font(.subheadline.monospacedDigit().bold())
                        Text(String(format: "$%.4f / run · $%.2f / day", cost.perRunUSD, cost.dailyUSD)).font(.caption2).foregroundStyle(.secondary)
                    } else {
                        Text("Unavailable — missing AA token pricing").font(.caption).foregroundStyle(.orange)
                    }
                }
                Divider()
                VStack(alignment: .leading, spacing: 4) {
                    Text("Council Personal Evidence").font(.caption.weight(.semibold)).foregroundStyle(.indigo)
                    if let entry = councilEntry {
                        if let obs = entry.observedIndex {
                            Text("\(obs.formatted(.number.precision(.fractionLength(0...1)))) · \(entry.gateTier.label) (n=\(entry.n_eff.formatted(.number.precision(.fractionLength(0...1)))))")
                                .font(.subheadline.bold()).foregroundStyle(.indigo)
                            Text("95% CI \(entry.index_ci_low.formatted(.number.precision(.fractionLength(0...1))))–\(entry.index_ci_high.formatted(.number.precision(.fractionLength(0...1))))")
                                .font(.caption2).foregroundStyle(.secondary)
                        } else {
                            Text("Linked · 0 comparisons yet").font(.caption).foregroundStyle(.secondary)
                        }
                    } else {
                        Text("Not linked").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .padding(16)
        }
        .background(Color.primary.opacity(0.03))
    }

    private func macCreatorColor(_ model: AAModel) -> Color {
        let k = model.model_creator.name.lowercased()
        if k.contains("anthropic") { return .claude }
        if k.contains("openai") { return .codex }
        if k.contains("google") { return Color(red: 0.28, green: 0.54, blue: 0.98) }
        if k.contains("deepseek") { return .teal }
        return .accentColor
    }
}

private struct MacProviderHierarchySheet: View {
    @ObservedObject var modelStore: MacModelIntelligenceStore
    let activeReadings: [ProviderReading]
    @Environment(\.dismiss) private var dismiss
    @State private var expandedProviders: Set<String> = []
    @State private var expandedFamilies: Set<String> = []

    private var tree: [RosterHierarchyBuilder.ProviderNode] {
        guard let catalog = modelStore.catalog else { return [] }
        return RosterHierarchyBuilder.buildTree(catalog: catalog, activeReadings: activeReadings, preferences: modelStore.preferences)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Providers, Models & Reasoning Levels").font(.headline)
                    Text("Auto-select your active Mac providers, then expand arrows to toggle individual families or tiers.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Auto-select") {
                    guard let catalog = modelStore.catalog else { return }
                    let auto = RosterHierarchyBuilder.autoSelectedRoster(
                        catalog: catalog,
                        activeReadings: activeReadings,
                        disabledTiers: modelStore.preferences.disabledReasoningTiers
                    )
                    modelStore.preferences.roster = auto.roster
                    modelStore.preferences.baselineModelID = auto.baselineID
                    modelStore.preferences.rosterInitializedFromProviders = true
                }
                .buttonStyle(.borderedProminent)
                Button("Done") { dismiss() }
            }

            if let catalog = modelStore.catalog {
                HStack(spacing: 6) {
                    Text("Tiers:").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    ForEach(RosterHierarchyBuilder.availableTiers(in: catalog)) { tier in
                        let on = !modelStore.preferences.disabledReasoningTiers.contains(tier)
                        Toggle(tier.title, isOn: Binding(
                            get: { on },
                            set: { _ in
                                var copy = modelStore.preferences
                                RosterHierarchyBuilder.toggleReasoningTier(tier, in: catalog, activeReadings: activeReadings, preferences: &copy)
                                modelStore.preferences = copy
                            }
                        ))
                        .toggleStyle(.button)
                        .controlSize(.small)
                    }
                }
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(tree) { provider in
                        let isExp = expandedProviders.contains(provider.id)
                        let selCount = provider.selectedCount(in: modelStore.preferences.roster)
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Toggle(isOn: Binding(
                                    get: { selCount > 0 },
                                    set: { _ in
                                        var copy = modelStore.preferences
                                        RosterHierarchyBuilder.toggleProvider(provider, preferences: &copy)
                                        modelStore.preferences = copy
                                    }
                                )) {
                                    HStack(spacing: 6) {
                                        Text(provider.displayName).font(.subheadline.bold())
                                        if provider.isUsedInRoomies {
                                            Text("Active").font(.system(size: 9, weight: .bold)).foregroundStyle(.green)
                                        }
                                        Text("\(selCount)/\(provider.allModelIDs.count)").font(.caption2).foregroundStyle(.secondary)
                                    }
                                }
                                .toggleStyle(.checkbox)
                                Spacer()
                                Button {
                                    if isExp { expandedProviders.remove(provider.id) }
                                    else { expandedProviders.insert(provider.id) }
                                } label: {
                                    Image(systemName: isExp ? "chevron.down" : "chevron.right")
                                }
                                .buttonStyle(.plain)
                            }
                            if isExp {
                                ForEach(provider.families) { family in
                                    let fExp = expandedFamilies.contains(family.id)
                                    let fSel = family.selectedCount(in: modelStore.preferences.roster)
                                    VStack(alignment: .leading, spacing: 2) {
                                        HStack {
                                            Toggle(isOn: Binding(
                                                get: { fSel > 0 },
                                                set: { _ in
                                                    var copy = modelStore.preferences
                                                    RosterHierarchyBuilder.toggleFamily(family, preferences: &copy)
                                                    modelStore.preferences = copy
                                                }
                                            )) {
                                                Text(family.title).font(.caption.weight(.semibold))
                                            }
                                            .toggleStyle(.checkbox)
                                            Spacer()
                                            if family.hasMultipleVariantsOrTier {
                                                Button {
                                                    if fExp { expandedFamilies.remove(family.id) }
                                                    else { expandedFamilies.insert(family.id) }
                                                } label: {
                                                    Image(systemName: fExp ? "chevron.down" : "chevron.right").font(.caption)
                                                }
                                                .buttonStyle(.plain)
                                            }
                                        }
                                        .padding(.leading, 20)
                                        if fExp {
                                            ForEach(family.variants) { v in
                                                Toggle(isOn: Binding(
                                                    get: { modelStore.preferences.roster.contains(v.id) },
                                                    set: { _ in
                                                        var copy = modelStore.preferences
                                                        RosterHierarchyBuilder.toggleVariant(v, preferences: &copy)
                                                        modelStore.preferences = copy
                                                    }
                                                )) {
                                                    Text(v.reasoningVariant.variantLabel ?? "Standard").font(.caption)
                                                }
                                                .toggleStyle(.checkbox)
                                                .padding(.leading, 40)
                                            }
                                        }
                                    }
                                }
                            }
                        }
                        .padding(10)
                        .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.04)))
                    }
                }
            }
        }
        .padding(18)
        .frame(width: 560, height: 520)
    }
}
#endif
