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
        case .unsupportedVersion(let v): return "made by a newer Room (format v\(v)) — update this app"
        }
    }
}

/// The one encoder/decoder for the contract: ISO-8601 dates (seconds), sorted keys, size and version checks.
public enum QuotaCodec {
    private static func isValidDate(_ date: Date) -> Bool {
        let epoch = date.timeIntervalSince1970
        return epoch.isFinite
            && epoch >= QuotaContract.minEpochSeconds
            && epoch < QuotaContract.maxEpochSecondsExclusive
    }

    private static func validateEnvelope(_ e: QuotaEnvelope) throws {
        guard e.schema == QuotaContract.schema else { throw QuotaCodecError.wrongSchema(e.schema) }
        guard e.version == QuotaContract.version else { throw QuotaCodecError.unsupportedVersion(e.version) }
        guard isValidDate(e.generatedAt) else { throw QuotaCodecError.malformed }
        for p in e.allAccounts {
            if let m = p.measuredAt, !isValidDate(m) { throw QuotaCodecError.malformed }
            if let r = p.subscriptionRenewalAt, !isValidDate(r) { throw QuotaCodecError.malformed }
            if let exp = p.promoExpiresAt, !isValidDate(exp) { throw QuotaCodecError.malformed }
            for b in p.bankedResets ?? [] where !isValidDate(b) { throw QuotaCodecError.malformed }
            for w in p.windows {
                if let r = w.resetsAt, !isValidDate(r) { throw QuotaCodecError.malformed }
            }
        }
    }

    public static func encode(_ e: QuotaEnvelope) throws -> Data {
        try validateEnvelope(e)
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        enc.outputFormatting = [.sortedKeys]
        let d: Data
        do {
            d = try enc.encode(e)
        } catch {
            throw QuotaCodecError.malformed
        }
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
        let decoded: QuotaEnvelope
        do {
            decoded = try dec.decode(QuotaEnvelope.self, from: data)
        } catch {
            throw QuotaCodecError.malformed
        }
        try validateEnvelope(decoded)
        return decoded
    }

    /// Strict RFC 3339 / ISO-8601 Internet Date-Time (`YYYY-MM-DDTHH:MM:SS[.f+](Z|±HH[:MM])`) within UTC years 0001…9999.
    /// Rejects trailing garbage and 5+ digit years that `ISO8601DateFormatter` would otherwise silently accept.
    static func parseDate(_ s: String) -> Date? {
        guard let normalized = normalizeStrictISO8601(s) else { return nil }
        let f = ISO8601DateFormatter()
        let parsed: Date?
        if let d = f.date(from: normalized) {
            parsed = d
        } else {
            f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            parsed = f.date(from: normalized)
        }
        guard let date = parsed, isValidDate(date) else { return nil }
        return date
    }

    private static func normalizeStrictISO8601(_ s: String) -> String? {
        let b = Array(s.utf8)
        // Minimum "YYYY-MM-DDTHH:MM:SSZ" is 20 bytes; maximum with 9 fractional digits + "+HH:MM" is 35 bytes.
        guard b.count >= 20, b.count <= 35 else { return nil }
        func isDigit(_ u: UInt8) -> Bool { u >= 0x30 && u <= 0x39 }
        func twoDigits(_ idx: Int) -> Int? {
            guard idx + 1 < b.count, isDigit(b[idx]), isDigit(b[idx + 1]) else { return nil }
            return Int(b[idx] - 0x30) * 10 + Int(b[idx + 1] - 0x30)
        }
        func fourDigits(_ idx: Int) -> Int? {
            guard let hi = twoDigits(idx), let lo = twoDigits(idx + 2) else { return nil }
            return hi * 100 + lo
        }
        func maxDayInMonth(year: Int, month: Int) -> Int {
            switch month {
            case 4, 6, 9, 11:
                return 30
            case 2:
                let isLeap = year < 1582
                    ? (year % 4 == 0)
                    : (year % 4 == 0 && (year % 100 != 0 || year % 400 == 0))
                return isLeap ? 29 : 28
            default:
                return 31
            }
        }
        guard let year = fourDigits(0), (1...9999).contains(year),
              b[4] == 0x2D,
              let month = twoDigits(5), (1...12).contains(month),
              b[7] == 0x2D,
              let day = twoDigits(8), (1...maxDayInMonth(year: year, month: month)).contains(day),
              (b[10] == 0x54 || b[10] == 0x74),
              let hour = twoDigits(11), hour <= 23,
              b[13] == 0x3A,
              let minute = twoDigits(14), minute <= 59,
              b[16] == 0x3A,
              let second = twoDigits(17), second <= 60 else {
            return nil
        }
        var out = b
        if out[10] == 0x74 { out[10] = 0x54 }
        var i = 19
        if i < out.count, out[i] == 0x2E {
            i += 1
            let fracStart = i
            while i < out.count, isDigit(out[i]) { i += 1 }
            let fracLen = i - fracStart
            guard fracLen >= 1, fracLen <= 9 else { return nil }
        }
        guard i < out.count else { return nil }
        if out[i] == 0x5A || out[i] == 0x7A {
            guard i + 1 == out.count else { return nil }
            out[i] = 0x5A
            return String(decoding: out, as: UTF8.self)
        }
        guard out[i] == 0x2B || out[i] == 0x2D, let tzHour = twoDigits(i + 1), tzHour <= 23 else {
            return nil
        }
        i += 3
        let hasColon: Bool
        if i < out.count, out[i] == 0x3A {
            hasColon = true
            i += 1
        } else {
            hasColon = false
        }
        guard let tzMin = twoDigits(i), tzMin <= 59, i + 2 == out.count else { return nil }
        if !hasColon {
            out.insert(0x3A, at: i)
        }
        return String(decoding: out, as: UTF8.self)
    }
}
