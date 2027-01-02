import Compression
import Foundation

// MARK: - RFC 4180 CSV Parser (Multi-line Quoted Field Safe)

public enum StrictCSVParser {
    public struct Table: Equatable, Sendable {
        public let headers: [String]
        public let rows: [[String: String]]

        public init(headers: [String], rows: [[String: String]]) {
            self.headers = headers
            self.rows = rows
        }
    }

    public static func parse(_ text: String) -> Table {
        let records = parseRows(text)
        guard let headerRow = records.first, !headerRow.isEmpty else {
            return Table(headers: [], rows: [])
        }
        let headers = headerRow.map {
            $0.trimmingCharacters(in: .whitespacesAndNewlines)
                .trimmingCharacters(in: CharacterSet(charactersIn: "\u{FEFF}"))
        }
        var mapped: [[String: String]] = []
        mapped.reserveCapacity(max(0, records.count - 1))
        for row in records.dropFirst() {
            if row.allSatisfy({ $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) { continue }
            var dict: [String: String] = [:]
            for (idx, key) in headers.enumerated() where !key.isEmpty {
                dict[key] = idx < row.count ? row[idx] : ""
            }
            mapped.append(dict)
        }
        return Table(headers: headers, rows: mapped)
    }

    public static func parseRows(_ text: String) -> [[String]] {
        var rows: [[String]] = []
        var currentRow: [String] = []
        var currentField = ""
        var inQuotes = false
        let chars = Array(text)
        var i = 0
        while i < chars.count {
            let ch = chars[i]
            if inQuotes {
                if ch == "\"" {
                    if i + 1 < chars.count && chars[i + 1] == "\"" {
                        currentField.append("\"")
                        i += 2
                        continue
                    } else {
                        inQuotes = false
                    }
                } else {
                    currentField.append(ch)
                }
            } else {
                if ch == "\"" {
                    inQuotes = true
                } else if ch == "," {
                    currentRow.append(currentField)
                    currentField = ""
                } else if ch == "\r" {
                    currentRow.append(currentField)
                    currentField = ""
                    rows.append(currentRow)
                    currentRow = []
                    if i + 1 < chars.count && chars[i + 1] == "\n" { i += 1 }
                } else if ch == "\n" {
                    currentRow.append(currentField)
                    currentField = ""
                    rows.append(currentRow)
                    currentRow = []
                } else {
                    currentField.append(ch)
                }
            }
            i += 1
        }
        if !currentField.isEmpty || !currentRow.isEmpty {
            currentRow.append(currentField)
            rows.append(currentRow)
        }
        return rows
    }
}

// MARK: - Zero-Dependency ZIP Reader (Apple Compression Framework)

public enum MinimalZipReader {
    public enum ZipError: Error, Equatable, Sendable {
        case invalidArchive
        case unsupportedCompression(UInt16)
        case decompressionFailed(String)
        case entryTooLarge(String)
    }

    /// Extracts selected entries from an in-memory ZIP archive without external packages.
    /// Supports Stored (method 0) and Deflate (method 8 via `COMPRESSION_ZLIB`).
    public static func extract(
        from data: Data,
        maxEntryBytes: Int = 25 * 1024 * 1024,
        filter: (String) -> Bool = { _ in true }
    ) throws -> [String: Data] {
        let bytes = [UInt8](data)
        let count = bytes.count
        guard count >= 22 else { throw ZipError.invalidArchive }

        // Locate End of Central Directory (EOCD) signature 0x06054b50
        let searchStart = max(0, count - 65_557)
        var eocdOffset: Int? = nil
        var pos = count - 22
        while pos >= searchStart {
            if readUInt32(bytes, at: pos) == 0x0605_4b50 {
                eocdOffset = pos
                break
            }
            pos -= 1
        }
        guard let eocd = eocdOffset else { throw ZipError.invalidArchive }

        let totalEntries = Int(readUInt16(bytes, at: eocd + 10))
        let cdSize = Int(readUInt32(bytes, at: eocd + 12))
        let cdOffset = Int(readUInt32(bytes, at: eocd + 16))
        guard cdOffset >= 0, cdSize >= 0, cdOffset + cdSize <= count else {
            throw ZipError.invalidArchive
        }

        var results: [String: Data] = [:]
        var cursor = cdOffset
        for _ in 0..<totalEntries {
            guard cursor + 46 <= count, readUInt32(bytes, at: cursor) == 0x0201_4b50 else {
                throw ZipError.invalidArchive
            }
            let method = readUInt16(bytes, at: cursor + 10)
            let compressedSize = Int(readUInt32(bytes, at: cursor + 20))
            let uncompressedSize = Int(readUInt32(bytes, at: cursor + 24))
            let nameLen = Int(readUInt16(bytes, at: cursor + 28))
            let extraLen = Int(readUInt16(bytes, at: cursor + 30))
            let commentLen = Int(readUInt16(bytes, at: cursor + 32))
            let localHeaderOffset = Int(readUInt32(bytes, at: cursor + 42))
            let nameStart = cursor + 46
            let nextCursor = nameStart + nameLen + extraLen + commentLen
            guard nextCursor <= count else { throw ZipError.invalidArchive }

            let name = String(bytes: bytes[nameStart..<(nameStart + nameLen)], encoding: .utf8) ?? ""
            cursor = nextCursor

            // Reject directory entries and path traversal
            guard !name.isEmpty, !name.hasSuffix("/"), !name.contains(".."), filter(name) else {
                continue
            }
            guard uncompressedSize >= 0, uncompressedSize <= maxEntryBytes else {
                throw ZipError.entryTooLarge(name)
            }
            guard localHeaderOffset >= 0, localHeaderOffset + 30 <= count,
                  readUInt32(bytes, at: localHeaderOffset) == 0x0403_4b50 else {
                throw ZipError.invalidArchive
            }
            let localNameLen = Int(readUInt16(bytes, at: localHeaderOffset + 26))
            let localExtraLen = Int(readUInt16(bytes, at: localHeaderOffset + 28))
            let dataStart = localHeaderOffset + 30 + localNameLen + localExtraLen
            let dataEnd = dataStart + compressedSize
            guard dataEnd <= count else { throw ZipError.invalidArchive }

            if method == 0 {
                results[name] = Data(bytes[dataStart..<dataEnd])
            } else if method == 8 {
                if uncompressedSize == 0 {
                    results[name] = Data()
                } else {
                    let dstCapacity = max(uncompressedSize + 64, 1024)
                    var dst = [UInt8](repeating: 0, count: dstCapacity)
                    let decodedCount = bytes[dataStart..<dataEnd].withUnsafeBufferPointer { srcBuf -> Int in
                        guard let base = srcBuf.baseAddress else { return 0 }
                        return compression_decode_buffer(
                            &dst,
                            dstCapacity,
                            base,
                            compressedSize,
                            nil,
                            COMPRESSION_ZLIB
                        )
                    }
                    guard decodedCount > 0 else { throw ZipError.decompressionFailed(name) }
                    results[name] = Data(dst.prefix(decodedCount))
                }
            } else {
                throw ZipError.unsupportedCompression(method)
            }
        }
        return results
    }

    private static func readUInt16(_ bytes: [UInt8], at offset: Int) -> UInt16 {
        UInt16(bytes[offset]) | (UInt16(bytes[offset + 1]) << 8)
    }

    private static func readUInt32(_ bytes: [UInt8], at offset: Int) -> UInt32 {
        UInt32(bytes[offset])
            | (UInt32(bytes[offset + 1]) << 8)
            | (UInt32(bytes[offset + 2]) << 16)
            | (UInt32(bytes[offset + 3]) << 24)
    }
}
