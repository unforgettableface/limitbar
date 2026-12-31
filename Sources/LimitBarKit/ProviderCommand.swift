import Foundation

/// Non-secret user intent sent from a companion device (iPhone/iPad) to the user's Mac collector via private CloudKit.
/// Strictly metadata only: never contains tokens, cookies, credentials, emails, or account secrets.
public enum ProviderActionKind: String, Codable, Hashable, Sendable {
    case enable
    case disable
    case reconnect
}

/// One queued provider enablement or reconnect request.
/// Forward-compatible with multi-account workflows via optional `accountID`.
public struct ProviderActionRequest: Codable, Hashable, Sendable, Identifiable {
    public var id: UUID
    public var providerID: ProviderID
    public var accountID: String?
    public var action: ProviderActionKind
    public var requestedAt: Date
    public var deviceName: String

    public init(id: UUID = UUID(), providerID: ProviderID, accountID: String? = nil,
                action: ProviderActionKind, requestedAt: Date = Date(), deviceName: String = "iPhone") {
        self.id = id
        self.providerID = providerID
        self.accountID = accountID
        self.action = action
        self.requestedAt = requestedAt
        self.deviceName = String(deviceName.prefix(64))
    }
}

/// A companion device's pending command batch stored in the dedicated private CloudKit `LimitBarCommands` zone.
public struct ProviderCommandBatch: Codable, Hashable, Sendable {
    public var schema: String
    public var version: Int
    public var deviceID: String
    public var updatedAt: Date
    public var requests: [ProviderActionRequest]

    public static let schemaName = "limitbar.commands"
    public static let currentVersion = 1
    public static let maxRequests = 32
    public static let maxAge: TimeInterval = 7 * 86_400

    public init(deviceID: String, updatedAt: Date = Date(), requests: [ProviderActionRequest]) {
        self.schema = Self.schemaName
        self.version = Self.currentVersion
        self.deviceID = deviceID
        self.updatedAt = updatedAt
        self.requests = Array(requests.suffix(Self.maxRequests))
    }

    public func pruningExpired(now: Date = Date()) -> ProviderCommandBatch {
        var copy = self
        copy.requests = requests.filter { now.timeIntervalSince($0.requestedAt) <= Self.maxAge }
        return copy
    }
}

public enum ProviderCommandCodec {
    public static let maxPayloadBytes = 64 * 1024

    public static func encode(_ batch: ProviderCommandBatch) throws -> Data {
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        enc.outputFormatting = [.sortedKeys]
        let data = try enc.encode(batch)
        guard data.count <= maxPayloadBytes else { throw QuotaCodecError.tooLarge(data.count) }
        return data
    }

    public static func decode(_ data: Data) throws -> ProviderCommandBatch {
        guard data.count <= maxPayloadBytes else { throw QuotaCodecError.tooLarge(data.count) }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        let batch = try dec.decode(ProviderCommandBatch.self, from: data)
        guard batch.schema == ProviderCommandBatch.schemaName else { throw QuotaCodecError.wrongSchema(batch.schema) }
        guard batch.version == ProviderCommandBatch.currentVersion else {
            throw QuotaCodecError.unsupportedVersion(batch.version)
        }
        return batch
    }
}

/// Canonical display metadata for every provider Roomies knows how to collect on Mac,
/// so companion apps can surface and enable providers even before the Mac has ever exported them.
public struct ProviderCatalogEntry: Identifiable, Hashable, Sendable {
    public var id: ProviderID
    public var name: String
    public var product: String
    public var kind: ProviderKind
    public var setupHint: String

    public init(id: ProviderID, name: String, product: String, kind: ProviderKind, setupHint: String) {
        self.id = id
        self.name = name
        self.product = product
        self.kind = kind
        self.setupHint = setupHint
    }

    /// All user-facing providers in canonical order (excludes `.duet`, which merges into `.claude`).
    public static let all: [ProviderCatalogEntry] = [
        .init(id: .claude, name: "Claude", product: "Claude Code", kind: .cli, setupHint: "Sign in with Claude CLI on Mac"),
        .init(id: .gemini, name: "Antigravity", product: "Google Antigravity CLI", kind: .cli, setupHint: "Sign in with agy CLI on Mac"),
        .init(id: .codex, name: "Codex", product: "Codex CLI", kind: .cli, setupHint: "Sign in with codex login on Mac"),
        .init(id: .grok, name: "Grok", product: "Grok Build CLI", kind: .cli, setupHint: "Enable on Mac · run grok login if signed out"),
        .init(id: .grokBot, name: "Grok Bot", product: "Grok Bot (xAI billing)", kind: .web, setupHint: "Enable on Mac · sign in to grok.com under Providers"),
        .init(id: .copilot, name: "Copilot", product: "GitHub Copilot", kind: .cli, setupHint: "Enable on Mac · sign in with gh auth login"),
        .init(id: .kiro, name: "Kiro", product: "Kiro CLI", kind: .cli, setupHint: "Enable on Mac · sign in with kiro-cli login"),
        .init(id: .amp, name: "Amp", product: "Amp CLI", kind: .cli, setupHint: "Enable on Mac · sign in with amp login"),
        .init(id: .cursor, name: "Cursor", product: "Cursor", kind: .web, setupHint: "Enable on Mac · sign in to cursor.com under Providers"),
        .init(id: .openRouter, name: "OpenRouter", product: "OpenRouter multi-model", kind: .web, setupHint: "Enable on Mac · sign in to openrouter.ai under Providers"),
        .init(id: .muse, name: "Muse", product: "muse.ai", kind: .web, setupHint: "Enable on Mac · sign in to muse.ai under Providers"),
        .init(id: .devin, name: "Devin", product: "Devin", kind: .web, setupHint: "Enable on Mac · sign in to app.devin.ai under Providers"),
        .init(id: .geminiApp, name: "Gemini App", product: "Gemini app subscription", kind: .web, setupHint: "Enable on Mac · sign in to gemini.google.com under Providers"),
        .init(id: .hark, name: "Hark", product: "Hark assistant", kind: .accountFree, setupHint: "Usage unavailable · no verified source; Roomies does not sign in"),
    ]

    public static func entry(for id: ProviderID) -> ProviderCatalogEntry? {
        all.first { $0.id == id }
    }
}
