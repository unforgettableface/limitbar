import Foundation

/// One envelope as the phone keeps it, with when it arrived here.
public struct StoredEnvelope: Codable, Hashable, Sendable {
    public var envelope: QuotaEnvelope
    public var receivedAt: Date
    public init(envelope: QuotaEnvelope, receivedAt: Date) { self.envelope = envelope; self.receivedAt = receivedAt }
}

/// Everything the iPhone knows about quotas: the newest envelope per publishing Mac, plus sync bookkeeping.
/// The app writes it; the widget extension only reads it. Neither ever contacts an AI provider.
public struct CompanionSnapshot: Codable, Hashable, Sendable {
    public var envelopes: [StoredEnvelope]
    public var lastSyncAttempt: Date?
    public var lastSyncSuccess: Date?
    public var lastSyncError: String?

    public init(envelopes: [StoredEnvelope] = [], lastSyncAttempt: Date? = nil, lastSyncSuccess: Date? = nil,
                lastSyncError: String? = nil) {
        self.envelopes = envelopes; self.lastSyncAttempt = lastSyncAttempt; self.lastSyncSuccess = lastSyncSuccess
        self.lastSyncError = lastSyncError
    }
    public static let empty = CompanionSnapshot()

    public var isEmpty: Bool { envelopes.isEmpty }
    public var hasRealData: Bool { envelopes.contains { $0.envelope.origin.isReal } }
    /// Non-nil when what is shown is NOT a real Mac reading (sample or fixture data).
    public var nonRealOrigin: DataOrigin? {
        guard !envelopes.isEmpty, !hasRealData else { return nil }
        return envelopes.first?.envelope.origin
    }
    /// The newest moment any Mac published: the Mac-liveness signal.
    public var latestGeneratedAt: Date? { envelopes.map(\.envelope.generatedAt).max() }
    public var sources: [SourceDevice] { envelopes.map(\.envelope.source) }

    public var readings: [ProviderReading] { QuotaMerge.readings(self) }
    public func reading(_ id: ProviderID) -> ProviderReading? { readings.first { $0.id == id } }
}

/// One provider's quota with where and when it was published.
public struct ProviderReading: Identifiable, Hashable, Sendable {
    public var quota: ProviderQuota
    public var source: SourceDevice
    public var generatedAt: Date
    public var origin: DataOrigin
    public var id: ProviderID { quota.id }

    public init(quota: ProviderQuota, source: SourceDevice, generatedAt: Date, origin: DataOrigin) {
        self.quota = quota; self.source = source; self.generatedAt = generatedAt; self.origin = origin
    }
    public func freshness(now: Date, policy: FreshnessPolicy = .standard) -> Freshness {
        policy.evaluate(quota, generatedAt: generatedAt, now: now)
    }
}

public enum IngestResult: String, Equatable, Sendable {
    case accepted          // new or newer: stored
    case unchanged         // same Mac, same content, same or older time: nothing to do
    case olderIgnored      // arrived out of order: an older envelope than the one already kept
    case sampleIgnored     // sample/fixture data never overwrites real data
}

public enum QuotaMerge {
    /// Folds one received envelope into the state. Pure; the caller persists the result.
    @discardableResult
    public static func ingest(_ e: QuotaEnvelope, receivedAt: Date, into s: inout CompanionSnapshot,
                              policy: FreshnessPolicy = .standard) -> IngestResult {
        if !e.origin.isReal, s.hasRealData { return .sampleIgnored }
        if e.origin.isReal { s.envelopes.removeAll { !$0.envelope.origin.isReal } }   // real data replaces samples
        if let i = s.envelopes.firstIndex(where: { $0.envelope.source.id == e.source.id }) {
            let prior = s.envelopes[i]
            let old = prior.envelope
            // If the stored envelope was future-skewed when received and is still ahead of `receivedAt`,
            // let a newly arrived sane-clock (non-stale) envelope from the same Mac heal the clock jump.
            let oldWasFutureSkewed = policy.isFutureSkewed(old.generatedAt, now: prior.receivedAt)
                && policy.isFutureSkewed(old.generatedAt, now: receivedAt)
            let incomingIsSane = !policy.isFutureSkewed(e.generatedAt, now: receivedAt)
                && receivedAt.timeIntervalSince(e.generatedAt) <= policy.staleAfter
            let healsFutureSkew = oldWasFutureSkewed && incomingIsSane && receivedAt >= prior.receivedAt
            if e.generatedAt < old.generatedAt && !healsFutureSkew { return .olderIgnored }
            if e.generatedAt == old.generatedAt, e.sameContent(as: old) { return .unchanged }
            s.envelopes[i] = StoredEnvelope(envelope: e, receivedAt: receivedAt)
        } else {
            s.envelopes.append(StoredEnvelope(envelope: e, receivedAt: receivedAt))
        }
        s.envelopes.sort { $0.envelope.generatedAt > $1.envelope.generatedAt }
        return .accepted
    }

    /// Removes sample/fixture envelopes (the user turned sample data off).
    public static func removeNonReal(from s: inout CompanionSnapshot) {
        s.envelopes.removeAll { !$0.envelope.origin.isReal }
    }

    /// One reading per provider across all Macs: a reading with numbers beats one without; then the newest.
    public static func readings(_ s: CompanionSnapshot) -> [ProviderReading] {
        var best: [ProviderID: ProviderReading] = [:]
        for stored in s.envelopes {
            let e = stored.envelope
            for p in e.providers {
                let r = ProviderReading(quota: p, source: e.source, generatedAt: e.generatedAt, origin: e.origin)
                guard let cur = best[p.id] else { best[p.id] = r; continue }
                if better(r, than: cur) { best[p.id] = r }
            }
        }
        return best.values.sorted(by: displayOrder)
    }

    static func better(_ a: ProviderReading, than b: ProviderReading) -> Bool {
        if a.quota.hasReading != b.quota.hasReading { return a.quota.hasReading }
        let ta = a.quota.measuredAt ?? a.generatedAt, tb = b.quota.measuredAt ?? b.generatedAt
        if ta != tb { return ta > tb }
        return a.generatedAt > b.generatedAt
    }

    static func displayOrder(_ a: ProviderReading, _ b: ProviderReading) -> Bool {
        let order = ProviderID.knownOrder
        let ia = order.firstIndex(of: a.id) ?? Int.max, ib = order.firstIndex(of: b.id) ?? Int.max
        return ia != ib ? ia < ib : a.quota.name < b.quota.name
    }
}

// MARK: - Persistence (App Group directory on iOS; any directory in tests)

/// Reads and writes the companion state and settings as JSON files in one directory. Atomic writes; on iOS the
/// files stay readable after first unlock so widgets can draw while the phone is locked.
public struct CompanionFiles: Sendable {
    public let directory: URL
    public init(directory: URL) { self.directory = directory }

    var stateURL: URL { directory.appendingPathComponent("companion-state.v1.json") }
    var settingsURL: URL { directory.appendingPathComponent("companion-settings.v1.json") }

    public func loadState() -> CompanionSnapshot { load(stateURL) ?? .empty }
    public func saveState(_ s: CompanionSnapshot) throws { try save(s, to: stateURL) }
    public func loadSettings() -> CompanionSettings { load(settingsURL) ?? CompanionSettings() }
    public func saveSettings(_ s: CompanionSettings) throws { try save(s, to: settingsURL) }

    private func load<T: Decodable>(_ url: URL) -> T? {
        guard let d = try? Data(contentsOf: url) else { return nil }
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        return try? dec.decode(T.self, from: d)        // a corrupt file reads as empty, never crashes a widget
    }
    private func save<T: Encodable>(_ v: T, to url: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601; enc.outputFormatting = [.sortedKeys]
        var opts: Data.WritingOptions = [.atomic]
        #if os(iOS) || os(watchOS)
        opts.insert(.completeFileProtectionUntilFirstUserAuthentication)
        #endif
        try enc.encode(v).write(to: url, options: opts)
    }
}
