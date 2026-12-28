import SwiftUI
#if DEBUG || ROOMIES_INTERNAL_TEST
import LimitBarKit
import Security
import UniformTypeIdentifiers

private final class PrivateModelFiles {
    let folder: URL
    init() {
        folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("PrivateModelIntelligence", isDirectory: true)
    }
    func load<T: Decodable>(_ name: String, as _: T.Type) -> T? {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent(name)) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }
    func save<T: Encodable>(_ value: T, _ name: String) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var url = folder
        var resources = URLResourceValues()
        resources.isExcludedFromBackup = true
        try url.setResourceValues(resources)
        try JSONEncoder().encode(value).write(to: folder.appendingPathComponent(name), options: [.atomic, .completeFileProtection])
    }
}

private enum AAKeychain {
    static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "Roomies.ArtificialAnalysis.personal",
         kSecAttrAccount as String: "api-key"]
    }
    static func read() -> String? {
        var q = query
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }
    static func set(_ value: String) throws {
        let data = Data(value.utf8)
        if value.isEmpty {
            let status = SecItemDelete(query as CFDictionary)
            guard status == errSecSuccess || status == errSecItemNotFound else { throw StoreError.keychain }
            return
        }
        let update = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if update == errSecSuccess { return }
        guard update == errSecItemNotFound else { throw StoreError.keychain }
        var q = query
        q[kSecValueData as String] = data
        q[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        guard SecItemAdd(q as CFDictionary, nil) == errSecSuccess else { throw StoreError.keychain }
    }
}

private enum StoreError: LocalizedError {
    case keychain, missingKey, invalidResponse, http(Int), inconsistent, incomplete
    var errorDescription: String? {
        switch self {
        case .keychain: "Could not update the device Keychain."
        case .missingKey: "Add your free Artificial Analysis API key first."
        case .invalidResponse: "Unexpected server response."
        case .http(401): "The key was rejected. Check your free API key."
        case .http(429): "Free API quota reached. Try again after the reset."
        case .http(let status): "Artificial Analysis returned HTTP \(status)."
        case .inconsistent: "Catalog changed during pagination. Previous data retained."
        case .incomplete: "Catalog pagination was incomplete. Previous data retained."
        }
    }
}

@MainActor private final class ModelIntelligenceStore: ObservableObject {
    static let shared = ModelIntelligenceStore()
    private let files = PrivateModelFiles()
    @Published var preferences = ModelIntelligencePreferences() {
        didSet { do { try files.save(preferences, "preferences.json") } catch { issue = "Could not save preferences: \(error.localizedDescription)" } }
    }
    @Published private(set) var catalog: AACatalog?
    @Published private(set) var council: CouncilBenchmarkReport?
    @Published private(set) var configured = false
    @Published private(set) var refreshing = false
    @Published private(set) var quotaRemaining: Int?
    @Published private(set) var quotaReset: Date?
    @Published var issue: String?
    private var lastAttempt: Date?
    private init() {
        preferences = files.load("preferences.json", as: ModelIntelligencePreferences.self) ?? .init()
        catalog = files.load("catalog.json", as: AACatalog.self)
        council = files.load("council.json", as: CouncilBenchmarkReport.self)
        configured = AAKeychain.read() != nil
    }
    func assignKey(_ key: String) {
        do {
            try AAKeychain.set(key.trimmingCharacters(in: .whitespacesAndNewlines))
            configured = AAKeychain.read() != nil
            quotaRemaining = nil; quotaReset = nil; issue = nil
        } catch { issue = error.localizedDescription }
    }
    func refresh() async {
        guard !refreshing else { return }
        issue = nil
        guard let key = AAKeychain.read() else { issue = StoreError.missingKey.localizedDescription; return }
        if quotaRemaining == 0, let reset = quotaReset, reset > .now {
            issue = "Daily quota resets \(reset.formatted())."; return
        }
        if let lastAttempt, Date().timeIntervalSince(lastAttempt) < 60 {
            issue = "Wait one minute between refreshes."; return
        }
        lastAttempt = .now
        refreshing = true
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
                guard let http = response as? HTTPURLResponse else { throw StoreError.invalidResponse }
                quotaRemaining = http.value(forHTTPHeaderField: "X-RateLimit-Remaining").flatMap(Int.init)
                quotaReset = http.value(forHTTPHeaderField: "X-RateLimit-Reset").flatMap(Double.init).map { Date(timeIntervalSince1970: $0) }
                guard http.statusCode == 200 else { throw StoreError.http(http.statusCode) }
                let result = try JSONDecoder().decode(AAFreePage.self, from: data)
                guard result.pagination.page == page, result.pagination.total_pages >= page,
                      version == nil || version == result.intelligence_index_version,
                      total == nil || total == result.pagination.total_pages else { throw StoreError.inconsistent }
                version = result.intelligence_index_version
                total = result.pagination.total_pages
                for model in result.data {
                    guard models[model.id] == nil else { throw StoreError.inconsistent }
                    models[model.id] = model
                }
                if !result.pagination.has_more {
                    guard page == total, !models.isEmpty else { throw StoreError.incomplete }
                    let snapshot = AACatalog(models: models.values.sorted { $0.id < $1.id }, fetchedAt: .now, indexVersion: result.intelligence_index_version)
                    try files.save(snapshot, "catalog.json")
                    catalog = snapshot
                    return
                }
                if quotaRemaining == 0 { throw StoreError.http(429) }
            }
            throw StoreError.incomplete
        } catch { issue = error.localizedDescription }
    }
    func importCouncil(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            let report = try JSONDecoder().decode(CouncilBenchmarkReport.self, from: Data(contentsOf: url))
            guard report.leaderboards["__global__"] != nil else { throw StoreError.invalidResponse }
            try files.save(report, "council.json")
            council = report
            issue = nil
        } catch { issue = "Council import: \(error.localizedDescription)" }
    }
    func toggleRoster(_ id: String) {
        if preferences.roster.contains(id) { preferences.roster.remove(id) } else { preferences.roster.insert(id) }
    }
    func toggleWatch(_ id: String) {
        if preferences.watchlist.contains(id) { preferences.watchlist.remove(id) } else { preferences.watchlist.insert(id) }
    }
}

struct ModelIntelligenceView: View {
    private enum Filter: String, CaseIterable { case roster = "Roster", watch = "Watchlist", all = "Discover", releases = "Releases", compare = "Compare" }
    @StateObject private var modelStore = ModelIntelligenceStore.shared
    @EnvironmentObject private var roomies: CompanionStore
    @State private var filter: Filter = .all
    @State private var metric: IntelligenceMetric = .intelligence
    @State private var query = ""
    @State private var selection: Set<String> = []
    @State private var keyEntry = ""
    @State private var showKey = false
    @State private var showCouncil = false
    @State private var showSave = false
    @State private var saveName = ""
    @State private var showSaved = false
    @State private var showRosters = false
    @State private var saveRoster = false
    @State private var rosterName = ""
    @State private var linkModel: AAModel?
    private var catalog: [AAModel] { modelStore.catalog?.models ?? [] }
    private var displayed: [AAModel] {
        var result = catalog.filter { model in
            switch filter {
            case .roster: modelStore.preferences.roster.contains(model.id)
            case .watch: modelStore.preferences.watchlist.contains(model.id)
            case .compare: selection.contains(model.id)
            case .releases: model.release_date != nil
            case .all: true
            }
        }
        if !query.isEmpty { result = result.filter { "\($0.name) \($0.model_creator.name) \($0.slug)".localizedCaseInsensitiveContains(query) } }
        if filter == .releases { return result.sorted { ($0.release_date ?? "") > ($1.release_date ?? "") } }
        return modelStore.catalog?.sorted(result, metric: metric) ?? []
    }
    private func formatted(_ value: Double?) -> String {
        guard let value else { return "—" }
        return value.formatted(.number.precision(.fractionLength(0...4)))
    }

    var body: some View {
        VStack(spacing: 10) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Model Intelligence").font(.title2.bold())
                    if let cache = modelStore.catalog {
                        Text("AA v\(cache.indexVersion.formatted()) · \(cache.fetchedAt.formatted(.relative(presentation: .named)))\(Date().timeIntervalSince(cache.fetchedAt) > 86400 ? " · Stale" : "")")
                            .font(.caption).foregroundStyle(.secondary)
                    } else { Text("Personal workspace").font(.caption).foregroundStyle(.secondary) }
                }
                Spacer()
                if modelStore.refreshing { ProgressView() }
                Button { Task { await modelStore.refresh() } } label: { Image(systemName: "arrow.clockwise").font(.title3) }
                    .disabled(modelStore.refreshing || !modelStore.configured).accessibilityLabel("Refresh catalog")
                Menu {
                    Button("API key", systemImage: "key") { showKey = true }
                    Button("Import Council report", systemImage: "square.and.arrow.down") { showCouncil = true }
                    Button("Saved comparisons", systemImage: "bookmark") { showSaved = true }
                    Button("Saved rosters", systemImage: "person.2") { showRosters = true }
                } label: { Image(systemName: "ellipsis.circle").font(.title3) }
                .accessibilityLabel("Model settings")
            }
            .padding(.horizontal, 16)
            if let issue = modelStore.issue {
                Text(issue).font(.caption).foregroundStyle(.orange).padding(.horizontal, 16)
            }
            if modelStore.catalog == nil {
                Spacer()
                VStack(spacing: 14) {
                    Image(systemName: "chart.bar.xaxis").font(.system(size: 42)).foregroundStyle(.secondary)
                    Text("Your models, side by side").font(.headline)
                    Text("Connect the free API to select exact model and reasoning variants, save a roster, and compare new releases.").font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    if !modelStore.configured { Button("Add free API key") { showKey = true }.buttonStyle(.borderedProminent) }
                    else { Button("Load catalog") { Task { await modelStore.refresh() } }.buttonStyle(.borderedProminent) }
                    Link("Get a free API key", destination: URL(string: "https://artificialanalysis.ai/data-api")!)
                }.padding(24)
                Spacer()
            } else {
                Picker("Collection", selection: $filter) {
                    ForEach(Filter.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.segmented).padding(.horizontal, 12)
                HStack {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("Search models", text: $query).textInputAutocapitalization(.never).autocorrectionDisabled()
                    Menu {
                        Picker("Sort metric", selection: $metric) {
                            ForEach(IntelligenceMetric.allCases, id: \.self) { Text($0.title).tag($0) }
                        }
                    } label: {
                        Label(metric.title, systemImage: "arrow.up.arrow.down").font(.caption.weight(.semibold))
                    }
                }.padding(10).phoneGlassCard(cornerRadius: 14).padding(.horizontal, 12)
                if filter == .compare {
                    HStack {
                        Button("Add roster") { selection.formUnion(modelStore.preferences.roster) }
                        Spacer()
                        Button("Save") { saveName = ""; showSave = true }.disabled(selection.isEmpty)
                        Button("Clear") { selection.removeAll() }.disabled(selection.isEmpty)
                    }.font(.caption.weight(.medium)).padding(.horizontal, 16)
                } else if !selection.isEmpty {
                    Button("Compare \(selection.count) selected", systemImage: "chart.bar.xaxis") { filter = .compare; query = "" }
                        .buttonStyle(.bordered).font(.caption)
                }
                if filter == .roster {
                    HStack {
                        Button("Saved rosters") { showRosters = true }
                        Spacer()
                        Button("Save roster") { rosterName = ""; saveRoster = true }.disabled(modelStore.preferences.roster.isEmpty)
                    }.font(.caption.weight(.medium)).padding(.horizontal, 16)
                }
                if filter == .roster && modelStore.preferences.roster.isEmpty {
                    Text("Choose the exact variants you have access to in Discover. Tracked providers: \(roomies.trackedReadings.map { $0.quota.name }.joined(separator: ", "))")
                        .font(.caption).foregroundStyle(.secondary).padding(.horizontal, 16)
                }
                if filter == .releases {
                    Text("Newest first · Δ vs best known roster model; positive is better").font(.caption2).foregroundStyle(.secondary)
                }
                ScrollView {
                    LazyVStack(spacing: 9) {
                        if filter == .compare && !displayed.isEmpty { comparisonMatrix }
                        if displayed.isEmpty { Text("No matching models").foregroundStyle(.secondary).padding(24) }
                        ForEach(displayed) { model in modelRow(model) }
                        if filter == .compare {
                            let missing = selection.subtracting(Set(catalog.map(\.id)))
                            if !missing.isEmpty { Text("\(missing.count) selected model IDs are absent from the current catalog.").font(.caption).foregroundStyle(.secondary) }
                        }
                    }.padding(.horizontal, 12).padding(.bottom, 60)
                }
            }
            HStack {
                Link("Data: Artificial Analysis", destination: URL(string: "https://artificialanalysis.ai")!)
                Spacer()
                if let remaining = modelStore.quotaRemaining { Text("\(remaining) requests left") }
            }.font(.caption2).padding(.horizontal, 16).padding(.bottom, 8)
        }
        .padding(.top, 10)
        .sheet(isPresented: $showKey) {
            NavigationStack {
                Form {
                    Section("Private device key") {
                        SecureField(modelStore.configured ? "Replace API key" : "Paste API key", text: $keyEntry)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                        Button("Save key") {
                            modelStore.assignKey(keyEntry); keyEntry = ""; showKey = false
                        }.disabled(keyEntry.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        if modelStore.configured { Button("Remove key", role: .destructive) { modelStore.assignKey(""); showKey = false } }
                    }
                    Section { Link("Create free key", destination: URL(string: "https://artificialanalysis.ai/data-api")!) }
                    footerText
                }.navigationTitle("Artificial Analysis").toolbar { ToolbarItem(placement: .cancellationAction) { Button("Done") { keyEntry = ""; showKey = false } } }
            }
        }
        .fileImporter(isPresented: $showCouncil, allowedContentTypes: [.json]) { result in
            switch result { case .success(let url): modelStore.importCouncil(url); case .failure(let error): modelStore.issue = error.localizedDescription }
        }
        .alert("Save comparison", isPresented: $showSave) {
            TextField("Name", text: $saveName)
            Button("Save") {
                let title = saveName.trimmingCharacters(in: .whitespacesAndNewlines)
                if !title.isEmpty { modelStore.preferences.comparisons.append(.init(name: title, modelIDs: selection, metric: metric)) }
            }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Save roster", isPresented: $saveRoster) {
            TextField("Name", text: $rosterName)
            Button("Save") {
                let title = rosterName.trimmingCharacters(in: .whitespacesAndNewlines)
                if !title.isEmpty {
                    var items = modelStore.preferences.savedRosters ?? []
                    items.append(.init(name: title, modelIDs: modelStore.preferences.roster))
                    modelStore.preferences.savedRosters = items
                }
            }
            Button("Cancel", role: .cancel) {}
        }
        .sheet(isPresented: $showRosters) {
            NavigationStack {
                List {
                    ForEach(modelStore.preferences.savedRosters ?? []) { saved in
                        Button {
                            modelStore.preferences.roster = saved.modelIDs
                            filter = .roster; query = ""; showRosters = false
                        } label: {
                            VStack(alignment: .leading) {
                                Text(saved.name)
                                Text("\(saved.modelIDs.count) variants").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }.onDelete { offsets in
                        var items = modelStore.preferences.savedRosters ?? []
                        items.remove(atOffsets: offsets)
                        modelStore.preferences.savedRosters = items
                    }
                }.navigationTitle("Saved rosters").toolbar { ToolbarItem(placement: .cancellationAction) { Button("Done") { showRosters = false } } }
            }
        }
        .sheet(isPresented: $showSaved) {
            NavigationStack {
                List {
                    ForEach(modelStore.preferences.comparisons) { saved in
                        Button {
                            selection = saved.modelIDs; metric = saved.metric; filter = .compare; query = ""; showSaved = false
                        } label: { VStack(alignment: .leading) { Text(saved.name); Text("\(saved.modelIDs.count) variants · \(saved.metric.title)").font(.caption).foregroundStyle(.secondary) } }
                    }.onDelete { modelStore.preferences.comparisons.remove(atOffsets: $0) }
                }.navigationTitle("Saved comparisons").toolbar { ToolbarItem(placement: .cancellationAction) { Button("Done") { showSaved = false } } }
            }
        }
        .sheet(item: $linkModel) { model in
            NavigationStack {
                List {
                    if let report = modelStore.council {
                        Section("Council report · \(report.total_comparisons) comparisons") {
                            Text(report.generated_at).font(.caption)
                            Button("Unlink", role: .destructive) { modelStore.preferences.councilLinks.removeValue(forKey: model.id); linkModel = nil }
                            ForEach(report.global) { entry in
                                Button {
                                    modelStore.preferences.councilLinks[model.id] = entry.id; linkModel = nil
                                } label: {
                                    VStack(alignment: .leading) {
                                        Text(entry.id).font(.subheadline)
                                        Text("\(entry.gate) · \(entry.n_raw) signals · \(formatted(entry.observedIndex))").font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                    } else { Text("Import a Council benchmark JSON report from Model settings first.") }
                }.navigationTitle("Link Council identity").toolbar { ToolbarItem(placement: .cancellationAction) { Button("Done") { linkModel = nil } } }
            }
        }
    }

    private var comparisonMatrix: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Side-by-side").font(.headline)
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Metric").font(.caption.bold()).frame(height: 46)
                    ForEach(IntelligenceMetric.allCases, id: \.self) { item in
                        Text(item.title).font(.caption2).frame(height: 30, alignment: .leading)
                    }
                }.frame(width: 86, alignment: .leading)
                ScrollView(.horizontal) {
                    HStack(alignment: .top, spacing: 8) {
                        ForEach(displayed) { model in
                            VStack(alignment: .leading, spacing: 0) {
                                Text(model.name).font(.caption.weight(.semibold)).lineLimit(3).frame(height: 46, alignment: .topLeading)
                                ForEach(IntelligenceMetric.allCases, id: \.self) { item in
                                    Text(formatted(model.value(item)))
                                        .font(.caption.monospacedDigit())
                                        .frame(height: 30, alignment: .leading)
                                }
                            }.frame(width: 105, alignment: .leading)
                        }
                    }
                }
            }
            Text("— means unavailable, not zero. Token prices are API prices, not subscription fees.").font(.caption2).foregroundStyle(.secondary)
        }.padding(12).phoneGlassCard(cornerRadius: 16)
    }
    private var footerText: some View {
        Text("Internal personal use only. The key stays in this device's Keychain; catalog and comparisons are local and excluded from backup. Free tier: up to 100 requests per 24-hour window. API token prices are not subscription fees.").font(.caption).foregroundStyle(.secondary)
    }
    private func modelRow(_ model: AAModel) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(model.name).font(.subheadline.weight(.semibold))
                    Text("\(model.model_creator.name) · \(model.release_date ?? "Release unknown")").font(.caption2).foregroundStyle(.secondary)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text(formatted(model.value(metric))).font(.title3.monospacedDigit().weight(.semibold))
                    Text(metric.title).font(.caption2).foregroundStyle(.secondary)
                }
            }
            if filter == .compare {
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], alignment: .leading) {
                    ForEach(IntelligenceMetric.allCases.filter { $0 != metric }, id: \.self) { item in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(formatted(model.value(item))).font(.subheadline.monospacedDigit())
                            Text(item.title).font(.caption2).foregroundStyle(.secondary)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            if filter == .releases, let delta = modelStore.catalog?.rosterDelta(for: model, roster: modelStore.preferences.roster, metric: metric) {
                Text("Δ \(delta > 0 ? "+" : "")\(formatted(delta)) vs roster best").font(.caption.weight(.medium)).foregroundStyle(delta > 0 ? Color.green : Color.secondary)
            }
            if let link = modelStore.preferences.councilLinks[model.id] {
                if let entry = modelStore.council?.global.first(where: { $0.id == link }) {
                    Text("Council preference: \(formatted(entry.observedIndex)) · \(entry.gate) · n=\(formatted(entry.n_eff)) effective")
                        .font(.caption).foregroundStyle(.secondary)
                    if entry.observedIndex != nil { Text("95% CI \(formatted(entry.index_ci_low))–\(formatted(entry.index_ci_high))").font(.caption2).foregroundStyle(.secondary) }
                } else { Text("Council: linked identity not in latest report").font(.caption).foregroundStyle(.secondary) }
            }
            HStack(spacing: 18) {
                Button { modelStore.toggleRoster(model.id) } label: {
                    Label("Roster", systemImage: modelStore.preferences.roster.contains(model.id) ? "checkmark.circle.fill" : "plus.circle")
                }.accessibilityLabel(modelStore.preferences.roster.contains(model.id) ? "Remove from roster" : "Add to roster")
                Button { modelStore.toggleWatch(model.id) } label: {
                    Image(systemName: modelStore.preferences.watchlist.contains(model.id) ? "star.fill" : "star")
                }.accessibilityLabel(modelStore.preferences.watchlist.contains(model.id) ? "Remove from watchlist" : "Add to watchlist")
                Button {
                    if selection.contains(model.id) { selection.remove(model.id) } else { selection.insert(model.id) }
                } label: { Image(systemName: selection.contains(model.id) ? "checkmark.square.fill" : "square") }
                .accessibilityLabel(selection.contains(model.id) ? "Remove from comparison" : "Add to comparison")
                Spacer()
                Button { linkModel = model } label: { Image(systemName: "link") }.accessibilityLabel("Link Council identity")
            }.font(.caption.weight(.medium)).buttonStyle(.plain)
        }.padding(13).phoneGlassCard(cornerRadius: 16)
    }
}
#else
struct ModelIntelligenceView: View { var body: some View { EmptyView() } }
#endif
