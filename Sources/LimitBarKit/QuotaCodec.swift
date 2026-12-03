import Foundation

public enum QuotaCodecError: Error, Equatable, CustomStringConvertible {
    case tooLarge(Int)
    case malformed
    case wrongSchema(String)
    case unsupportedVersion(Int)

    public var description: String {
        switch self {
        case .tooLarge(let n): return "payload too large (\(n) bytes)"
        case .malformed: return "payload is not a quota envelope"
        case .wrongSchema(let s): return "unknown schema \(s)"
        case .unsupportedVersion(let v): return "made by a newer LimitBar (format v\(v)) — update this app"
        }
    }
}

/// The one encoder/decoder for the contract: ISO-8601 dates (seconds), sorted keys, size and version checks.
public enum QuotaCodec {
    public static func encode(_ e: QuotaEnvelope) throws -> Data {
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        enc.outputFormatting = [.sortedKeys]
        let d = try enc.encode(e)
        guard d.count <= QuotaContract.maxPayloadBytes else { throw QuotaCodecError.tooLarge(d.count) }
        return d
    }

    public static func decode(_ data: Data) throws -> QuotaEnvelope {
        guard data.count <= QuotaContract.maxPayloadBytes else { throw QuotaCodecError.tooLarge(data.count) }
        // Check the header first so a future major version is reported as such, not as "malformed".
        struct Header: Decodable { var schema: String?; var version: Int? }
        guard let h = try? JSONDecoder().decode(Header.self, from: data), let schema = h.schema, let v = h.version
        else { throw QuotaCodecError.malformed }
        guard schema == QuotaContract.schema else { throw QuotaCodecError.wrongSchema(schema) }
        guard v == QuotaContract.version else { throw QuotaCodecError.unsupportedVersion(v) }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .custom { d in
            let s = try d.singleValueContainer().decode(String.self)
            if let date = QuotaCodec.parseDate(s) { return date }
            throw DecodingError.dataCorrupted(.init(codingPath: d.codingPath, debugDescription: "bad date \(s)"))
        }
        do { return try dec.decode(QuotaEnvelope.self, from: data) } catch { throw QuotaCodecError.malformed }
    }

    /// ISO-8601 with or without fractional seconds.
    static func parseDate(_ s: String) -> Date? {
        let f = ISO8601DateFormatter()
        if let d = f.date(from: s) { return d }
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.date(from: s)
    }
}
