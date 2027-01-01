import Foundation
import LimitBarKit
#if os(macOS)
import Darwin
#endif

// MARK: - Injectable Adapter Protocols

public protocol OTPSourceProtocol: Sendable {
    var channel: OTPChannel { get }
    func captureBaseline() async -> (rowID: Int64?, messageIDs: Set<String>)
    func pollCandidates(
        afterRowID: Int64?,
        notBefore: Date,
        senderDomains: [String],
        brandKeywords: [String],
        salt: String,
        expectedAccountFallback: String?
    ) async -> [RawOTPCandidate]
}

public protocol SurfaceDriverProtocol: Sendable {
    func inspectActiveSurface(appBundleID: String?, destination: String) async -> SurfaceObservation
    func fillField(observation: SurfaceObservation, roleHint: String, value: String) async throws -> String
    func clickButton(observation: SurfaceObservation, labelKeywords: [String]) async throws
    func openBrowserTab(url: String, incognito: Bool) async throws -> TrackedSurface
    func closeTrackedSurface(_ surface: TrackedSurface) async
    func observeTrackedSurface(_ surface: TrackedSurface) async -> SurfaceObservation
    /// Reads the live value of a non-password identifier field strictly in memory for deterministic
    /// pre-submission verification. Never reads secure/password fields or browser address bars.
    func readIdentifierFieldValue(
        observation: SurfaceObservation,
        roleHint: String,
        fieldFingerprint: String?
    ) async -> String?
}

public extension SurfaceDriverProtocol {
    func openBrowserTab(url: String) async throws -> TrackedSurface {
        try await openBrowserTab(url: url, incognito: false)
    }

    func readIdentifierFieldValue(
        observation: SurfaceObservation,
        roleHint: String,
        fieldFingerprint: String?
    ) async -> String? {
        let isBrowser = observation.appName.localizedCaseInsensitiveContains("Chrome")
            || observation.appName.localizedCaseInsensitiveContains("Safari")
            || observation.appBundleID.localizedCaseInsensitiveContains("Chrome")
            || observation.appBundleID.localizedCaseInsensitiveContains("Safari")
        let hasWebFlag = isBrowser && observation.elements.contains(where: \.inWebContent)
        let scoped = hasWebFlag ? observation.elements.filter(\.inWebContent) : observation.elements
        let nonPasswordFields = scoped.filter { el in
            let isText = el.role == "AXTextField" || el.role == "AXTextArea"
            let isPassword = el.role == "AXSecureTextField"
                || el.inputType?.lowercased() == "password"
                || el.autocomplete?.lowercased().contains("password") == true
            let lbl = el.label.lowercased()
            let isOmnibox = lbl.contains("address and search") || lbl.contains("search or type")
            return isText && !isPassword && !isOmnibox && el.enabled
        }

        if let fp = fieldFingerprint, !fp.isEmpty {
            if let pid = observation.pid, let wid = observation.windowID,
               let exact = nonPasswordFields.first(where: { "\(pid):\(wid):\($0.role):\($0.label)" == fp }) {
                return exact.value
            }
            if let suffixMatch = nonPasswordFields.first(where: { !$0.label.isEmpty && fp.hasSuffix(":\($0.role):\($0.label)") }) {
                return suffixMatch.value
            }
        }

        let hint = roleHint.lowercased()
        let chosen: SurfaceElement?
        if hint == "email" || hint == "identifier" {
            chosen = nonPasswordFields.first(where: { el in
                let text = (el.label + " " + (el.placeholder ?? "")).lowercased()
                return ["email", "identifier", "username", "login"].contains(where: { text.contains($0) })
            }) ?? (nonPasswordFields.count == 1 ? nonPasswordFields[0] : nil)
        } else if hint == "phone" {
            chosen = nonPasswordFields.first(where: { el in
                let text = (el.label + " " + (el.placeholder ?? "")).lowercased()
                return ["phone", "mobile", "tel"].contains(where: { text.contains($0) })
            }) ?? (nonPasswordFields.count == 1 ? nonPasswordFields[0] : nil)
        } else if hint == "handle" || hint == "username" {
            chosen = nonPasswordFields.first(where: { el in
                let text = (el.label + " " + (el.placeholder ?? "")).lowercased()
                return ["username", "handle", "identifier", "email", "login"].contains(where: { text.contains($0) })
            }) ?? (nonPasswordFields.count == 1 ? nonPasswordFields[0] : nil)
        } else {
            chosen = nonPasswordFields.first(where: {
                ($0.label + " " + ($0.placeholder ?? "")).lowercased().contains(hint)
            }) ?? (nonPasswordFields.count == 1 ? nonPasswordFields[0] : nil)
        }
        return chosen?.value
    }
}

public struct TrackedSurface: Codable, Sendable, Equatable {
    public var kind: String // "chrome_tab" | "webkit_window" | "roomies_window" | "cua_session"
    public var identifier: String
    public var windowID: Int?
    public var tabID: Int?
    public var pid: Int?

    public init(kind: String, identifier: String, windowID: Int? = nil, tabID: Int? = nil, pid: Int? = nil) {
        self.kind = kind
        self.identifier = identifier
        self.windowID = windowID
        self.tabID = tabID
        self.pid = pid
    }
}

public struct DeviceAuthInitResponse: Codable, Sendable, Equatable {
    public var deviceCode: String
    public var userCode: String
    public var verificationURI: String
    public var interval: Int

    enum CodingKeys: String, CodingKey {
        case deviceCode = "device_code"
        case userCode = "user_code"
        case verificationURI = "verification_uri"
        case interval
    }

    public init(deviceCode: String, userCode: String, verificationURI: String, interval: Int = 5) {
        self.deviceCode = deviceCode
        self.userCode = userCode
        self.verificationURI = verificationURI
        self.interval = interval
    }
}

public enum DeviceTokenPollResult: Sendable, Equatable {
    case pending
    case slowDown
    case approved(token: String)
    case expiredOrDenied(String)
}

public protocol DeviceAuthClientProtocol: Sendable {
    func initiate(url: String) async throws -> DeviceAuthInitResponse
    func pollToken(url: String, deviceCode: String) async throws -> DeviceTokenPollResult
    func verifyAuthenticatedReadback(url: String, bearerToken: String, expectedField: String) async -> ReadbackProof
}

public struct RoomiesCacheReading: Sendable, Equatable {
    public var vendor: String
    public var state: String
    public var measuredAt: String?
}

public protocol RoomiesAdapterProtocol: Sendable {
    func readStatus(vendor: PorterWebVendor) async -> RoomiesCacheReading
    func triggerReconnect(vendor: PorterWebVendor) async throws
    func waitForFreshReadback(vendor: PorterWebVendor, previousMeasuredAt: String?, timeout: TimeInterval) async -> ReadbackProof
}

// MARK: - macOS Process & Socket Helpers

#if os(macOS)
public enum ShellHelper {
    public struct Output: Sendable {
        public var status: Int32
        public var stdout: String
        public var stderr: String
    }

    public static func run(
        _ executable: String,
        args: [String],
        stdin: String? = nil,
        timeout: TimeInterval = 20
    ) -> Output {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: executable)
        proc.arguments = args
        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = errPipe
        var inPipe: Pipe?
        if stdin != nil {
            let p = Pipe()
            proc.standardInput = p
            inPipe = p
        }
        do {
            try proc.run()
        } catch {
            return Output(status: -1, stdout: "", stderr: "launch_failed")
        }
        if let input = stdin, let p = inPipe {
            DispatchQueue.global(qos: .userInitiated).async {
                p.fileHandleForWriting.write(Data(input.utf8))
                try? p.fileHandleForWriting.close()
            }
        }

        // Drain stdout and stderr concurrently so large responses (>64KB) never deadlock the child.
        final class DataBox: @unchecked Sendable { var data = Data() }
        let outBox = DataBox()
        let errBox = DataBox()
        let group = DispatchGroup()
        group.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            outBox.data = outPipe.fileHandleForReading.readDataToEndOfFile()
            group.leave()
        }
        group.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            errBox.data = errPipe.fileHandleForReading.readDataToEndOfFile()
            group.leave()
        }

        let deadline = Date().addingTimeInterval(timeout)
        while proc.isRunning && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.03)
        }
        if proc.isRunning {
            proc.terminate()
            let killDeadline = Date().addingTimeInterval(1.0)
            while proc.isRunning && Date() < killDeadline {
                Thread.sleep(forTimeInterval: 0.05)
            }
            if proc.isRunning {
                kill(proc.processIdentifier, SIGKILL)
            }
            _ = group.wait(timeout: .now() + 1.0)
            return Output(status: -2, stdout: String(decoding: outBox.data, as: UTF8.self), stderr: "timeout")
        }
        _ = group.wait(timeout: .now() + 2.0)
        return Output(
            status: proc.terminationStatus,
            stdout: String(decoding: outBox.data, as: UTF8.self),
            stderr: String(decoding: errBox.data, as: UTF8.self)
        )
    }

    public static func findOnPATH(_ tool: String) -> String? {
        let envPath = ProcessInfo.processInfo.environment["PATH"] ?? ""
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let extra = ["\(home)/.local/bin", "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin"]
        let dirs = envPath.split(separator: ":").map(String.init) + extra
        for dir in dirs where !dir.isEmpty {
            let candidate = "\(dir)/\(tool)"
            if FileManager.default.isExecutableFile(atPath: candidate) {
                return candidate
            }
        }
        return nil
    }
}

public enum UnixSocketClient {
    public static func request(_ payload: [String: Any], socketPath: String) -> [String: Any]? {
        let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        defer { Darwin.close(fd) }

        var tv = timeval(tv_sec: 5, tv_usec: 0)
        _ = withUnsafePointer(to: &tv) {
            setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, $0, socklen_t(MemoryLayout<timeval>.size))
        }
        _ = withUnsafePointer(to: &tv) {
            setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, $0, socklen_t(MemoryLayout<timeval>.size))
        }

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let pathBytes = Array(socketPath.utf8CString)
        let maxLen = MemoryLayout.size(ofValue: addr.sun_path)
        guard pathBytes.count <= maxLen else { return nil }
        withUnsafeMutablePointer(to: &addr.sun_path) { ptr in
            ptr.withMemoryRebound(to: CChar.self, capacity: maxLen) { dest in
                for i in 0..<pathBytes.count { dest[i] = pathBytes[i] }
            }
        }
        let len = socklen_t(MemoryLayout<sockaddr_un>.size)
        let rc = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(fd, $0, len)
            }
        }
        guard rc == 0 else { return nil }
        guard var data = try? JSONSerialization.data(withJSONObject: payload) else { return nil }
        data.append(0x0A)
        _ = data.withUnsafeBytes { buf in
            Darwin.write(fd, buf.baseAddress, buf.count)
        }
        var response = Data()
        var chunk = [UInt8](repeating: 0, count: 8192)
        while true {
            let n = Darwin.read(fd, &chunk, chunk.count)
            if n <= 0 { break }
            response.append(contentsOf: chunk[0..<n])
            if chunk[0..<n].contains(0x0A) { break }
        }
        return (try? JSONSerialization.jsonObject(with: response)) as? [String: Any]
    }
}

// MARK: - Live Email OTP Source (Apple Mail + Authorized Gmail CLI)

public final class EmailOTPLiveSource: OTPSourceProtocol, @unchecked Sendable {
    public let channel: OTPChannel = .email

    public init() {}

    public func captureBaseline() async -> (rowID: Int64?, messageIDs: Set<String>) {
        var ids = Set<String>()
        if let gmailPath = ShellHelper.findOnPATH("gmail") {
            let res = ShellHelper.run(gmailPath, args: ["readonly", "search", "newer_than:2d", "--max", "25", "--json"], timeout: 15)
            if res.status == 0, let data = res.stdout.data(using: .utf8) {
                ids.formUnion(extractGmailIDs(from: data))
            }
        }
        return (nil, ids)
    }

    public func pollCandidates(
        afterRowID: Int64?,
        notBefore: Date,
        senderDomains: [String],
        brandKeywords: [String],
        salt: String,
        expectedAccountFallback: String?
    ) async -> [RawOTPCandidate] {
        var out: [RawOTPCandidate] = []
        // 1. Prefer Apple Mail if already configured with accounts (never launch Mail if unconfigured).
        out.append(contentsOf: pollAppleMailIfConfigured(notBefore: notBefore, senderDomains: senderDomains, salt: salt))

        // 2. Authorized Gmail CLI (in-memory pipe only; no temp files, no shell grep/awk, no logs).
        if let gmailPath = ShellHelper.findOnPATH("gmail") {
            let domainFilter: String
            if senderDomains.count > 1 {
                domainFilter = "from:(" + senderDomains.joined(separator: " OR ") + ")"
            } else if let first = senderDomains.first {
                domainFilter = "from:\(first)"
            } else {
                domainFilter = brandKeywords.first ?? "code"
            }
            let query = "\(domainFilter) newer_than:1d"
            let searchRes = ShellHelper.run(gmailPath, args: ["readonly", "search", query, "--max", "8", "--json"], timeout: 15)
            var ids: [String] = []
            if searchRes.status == 0, let data = searchRes.stdout.data(using: .utf8) {
                ids = extractGmailIDsOrdered(from: data)
            }
            if ids.isEmpty {
                // Fallback to non-JSON table ID column extraction in memory (newest-first order preserved).
                let plain = ShellHelper.run(gmailPath, args: ["readonly", "search", query, "--max", "8"], timeout: 15)
                if plain.status == 0 {
                    var seen = Set<String>()
                    for line in plain.stdout.split(separator: "\n") {
                        let firstToken = line.split(whereSeparator: \.isWhitespace).first.map(String.init) ?? ""
                        if firstToken.range(of: #"^[0-9a-f]{12,24}$"#, options: .regularExpression) != nil,
                           seen.insert(firstToken).inserted {
                            ids.append(firstToken)
                        }
                    }
                }
            }
            for id in ids.prefix(5) {
                let getRes = ShellHelper.run(gmailPath, args: ["readonly", "get", id], timeout: 15)
                guard getRes.status == 0, !getRes.stdout.isEmpty else { continue }
                if let cand = parseRawEmailMessage(
                    id: id,
                    rawText: getRes.stdout,
                    salt: salt
                ) {
                    out.append(cand)
                }
            }
        }
        return out
    }

    private func pollAppleMailIfConfigured(notBefore: Date, senderDomains: [String], salt: String) -> [RawOTPCandidate] {
        // Apple Mail parsing is not yet enabled; return empty without invoking osascript.
        _ = (notBefore, senderDomains, salt)
        return []
    }

    private func extractGmailIDs(from data: Data) -> Set<String> {
        Set(extractGmailIDsOrdered(from: data))
    }

    private func extractGmailIDsOrdered(from data: Data) -> [String] {
        var ids: [String] = []
        var seen = Set<String>()
        guard let obj = try? JSONSerialization.jsonObject(with: data) else { return ids }
        func scan(_ any: Any) {
            if let dict = any as? [String: Any] {
                for key in ["id", "messageId", "message_id", "ID"] {
                    if let s = dict[key] as? String,
                       s.range(of: #"^[0-9a-f]{12,24}$"#, options: .regularExpression) != nil,
                       seen.insert(s).inserted {
                        ids.append(s)
                    }
                }
                for v in dict.values { scan(v) }
            } else if let arr = any as? [Any] {
                for v in arr { scan(v) }
            }
        }
        scan(obj)
        return ids
    }

    public func parseRawEmailMessage(
        id: String,
        rawText: String,
        salt: String
    ) -> RawOTPCandidate? {
        var fromHeader = ""
        var toHeader = ""
        var dateHeader = ""
        var subjectHeader = ""
        for line in rawText.split(separator: "\n", omittingEmptySubsequences: false) {
            let str = String(line).trimmingCharacters(in: CharacterSet(charactersIn: "\r"))
            // Stop strictly at the first blank line so body lines can NEVER spoof RFC2822 headers.
            if str.isEmpty { break }
            let low = str.lowercased()
            if fromHeader.isEmpty, low.hasPrefix("from:") {
                fromHeader = String(str.dropFirst(5)).trimmingCharacters(in: .whitespaces)
            } else if toHeader.isEmpty, low.hasPrefix("to:") || low.hasPrefix("delivered-to:") || low.hasPrefix("x-original-to:") {
                toHeader = String(str.split(separator: ":", maxSplits: 1).last ?? "").trimmingCharacters(in: .whitespaces)
            } else if dateHeader.isEmpty, low.hasPrefix("date:") {
                dateHeader = String(str.dropFirst(5)).trimmingCharacters(in: .whitespaces)
            } else if subjectHeader.isEmpty, low.hasPrefix("subject:") {
                subjectHeader = String(str.dropFirst(8)).trimmingCharacters(in: .whitespaces)
            }
        }
        let senderDomain = extractDomain(from: fromHeader)
        // Strict recipient binding: never fabricate recipient from caller fallback.
        guard let recipientEmail = extractEmail(from: toHeader), !recipientEmail.isEmpty else { return nil }
        guard let receivedAt = parseRFC2822Date(dateHeader) else { return nil }
        let bodyPart: String = {
            if let r = rawText.range(of: "\r\n\r\n") { return String(rawText[r.upperBound...]) }
            if let r = rawText.range(of: "\n\n") { return String(rawText[r.upperBound...]) }
            return ""
        }()
        guard let code = OTPBroker.extractOTPCode(from: subjectHeader) ?? OTPBroker.extractOTPCode(from: bodyPart) else { return nil }
        return RawOTPCandidate(
            channel: .email,
            messageID: id,
            rowID: nil,
            receivedAt: receivedAt,
            senderDomain: senderDomain,
            senderBrand: senderDomain?.split(separator: ".").first.map(String.init),
            recipientCommitment: PorterRedactor.commitment(namespace: "acct", salt: salt, secret: recipientEmail.lowercased()),
            code: code
        )
    }

    private func extractEmail(from header: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: #"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}"#),
              let match = regex.firstMatch(in: header, range: NSRange(header.startIndex..., in: header)),
              let range = Range(match.range, in: header) else { return nil }
        return String(header[range]).lowercased()
    }

    private func extractDomain(from header: String) -> String? {
        guard let email = extractEmail(from: header), let at = email.firstIndex(of: "@") else { return nil }
        return String(email[email.index(after: at)...]).lowercased()
    }

    private func parseRFC2822Date(_ raw: String) -> Date? {
        let cleaned = raw.replacingOccurrences(of: #"\s*\([^)]*\)$"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let formats = [
            "EEE, d MMM yyyy HH:mm:ss Z",
            "EEE, dd MMM yyyy HH:mm:ss Z",
            "d MMM yyyy HH:mm:ss Z",
            "EEE, d MMM yyyy HH:mm:ss zzz",
            "yyyy-MM-dd'T'HH:mm:ssZ",
            "yyyy-MM-dd HH:mm:ss Z",
        ]
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        for fmt in formats {
            df.dateFormat = fmt
            if let date = df.date(from: cleaned) { return date }
        }
        return PorterDateFormat.parseISO8601(cleaned)
    }
}

// MARK: - Live Messages (SMS/iMessage) OTP Source via local.porter.broker + AX fallback

public final class MessagesOTPLiveSource: OTPSourceProtocol, @unchecked Sendable {
    public let channel: OTPChannel = .messages
    public let socketPath: String

    public init(socketPath: String? = nil) {
        self.socketPath = socketPath ?? PorterVault.defaultBaseDirectory().appendingPathComponent("porter.sock").path
    }

    public func captureBaseline() async -> (rowID: Int64?, messageIDs: Set<String>) {
        if let resp = UnixSocketClient.request(["op": "baseline"], socketPath: socketPath),
           resp["ok"] as? Bool == true,
           let maxRow = (resp["max_rowid"] as? NSNumber)?.int64Value {
            return (maxRow, [])
        }
        return (nil, [])
    }

    public static func normalizeRecipient(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.contains("@") {
            return trimmed.lowercased()
        }
        let hasPlus = trimmed.hasPrefix("+")
        let digits = trimmed.filter { $0.isNumber }
        guard !digits.isEmpty else { return trimmed.lowercased() }
        if hasPlus {
            return "+\(digits)"
        }
        if digits.count == 10 {
            return "+1\(digits)"
        }
        return "+\(digits)"
    }

    public func primaryRecipientCommitment(salt: String) -> String? {
        guard let resp = UnixSocketClient.request(["op": "primary_recipient"], socketPath: socketPath),
              resp["ok"] as? Bool == true,
              let raw = resp["recipient_raw"] as? String else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return PorterRedactor.commitment(namespace: "acct", salt: salt, secret: Self.normalizeRecipient(trimmed))
    }

    public func pollCandidates(
        afterRowID: Int64?,
        notBefore: Date,
        senderDomains: [String],
        brandKeywords: [String],
        salt: String,
        expectedAccountFallback: String?
    ) async -> [RawOTPCandidate] {
        let payload: [String: Any] = [
            "op": "poll_otp",
            "after_rowid": afterRowID ?? 0,
            "not_before_unix": notBefore.timeIntervalSince1970,
            "brand_keywords": brandKeywords,
            "allow_from_me": false,
        ]
        if let resp = UnixSocketClient.request(payload, socketPath: socketPath),
           resp["ok"] as? Bool == true,
           let items = resp["candidates"] as? [[String: Any]] {
            return items.compactMap { item in
                guard let code = item["code"] as? String,
                      let msgID = item["message_id"] as? String else { return nil }
                let rowID = (item["rowid"] as? NSNumber)?.int64Value
                let ts = (item["received_unix"] as? NSNumber)?.doubleValue ?? Date().timeIntervalSince1970
                let brand = item["sender_brand"] as? String
                let rawRecip = (item["recipient_raw"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                // Strict recipient binding: drop candidates without verifiable chat.db recipient attribution.
                guard !rawRecip.isEmpty else { return nil }
                let effectiveRecip = Self.normalizeRecipient(rawRecip)
                return RawOTPCandidate(
                    channel: .messages,
                    messageID: msgID,
                    rowID: rowID,
                    receivedAt: Date(timeIntervalSince1970: ts),
                    senderDomain: nil,
                    senderBrand: brand,
                    recipientCommitment: PorterRedactor.commitment(namespace: "acct", salt: salt, secret: effectiveRecip),
                    code: code
                )
            }
        }
        return []
    }

    public func queryPublicOTPBrands() -> [String: Any]? {
        UnixSocketClient.request(["op": "public_otp_brands", "limit": 600], socketPath: socketPath)
    }
}

// MARK: - Live Cua Accessibility + Chrome Tab Surface Driver

public final class CuaAccessibilityAdapter: SurfaceDriverProtocol, @unchecked Sendable {
    private let cuaBinary: String
    private let sessionLock = NSLock()
    private var sessionName: String

    public init(sessionName: String = "porter-\(PorterVault.randomHex(bytes: 4))") {
        self.cuaBinary = ShellHelper.findOnPATH("cua-driver")
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin/cua-driver").path
        self.sessionName = sessionName
    }

    public func endSession() {
        _ = callCua("end_session", args: [:])
        sessionLock.withLock {
            sessionName = "porter-\(PorterVault.randomHex(bytes: 4))"
        }
    }

    private func callCua(_ tool: String, args: [String: Any], timeout: TimeInterval = 15) -> [String: Any]? {
        var payload = args
        payload["session"] = sessionLock.withLock { sessionName }
        guard let data = try? JSONSerialization.data(withJSONObject: payload),
              let json = String(data: data, encoding: .utf8) else { return nil }
        let out = ShellHelper.run(cuaBinary, args: ["call", tool], stdin: json, timeout: timeout)
        guard out.status == 0, let respData = out.stdout.data(using: .utf8) else { return nil }
        return (try? JSONSerialization.jsonObject(with: respData)) as? [String: Any]
    }

    private func isCuaActionAccepted(_ resp: [String: Any]?) -> Bool {
        guard let resp else { return false }
        if resp["error"] != nil { return false }
        if let ok = resp["ok"] as? Bool, !ok { return false }
        if let effect = (resp["effect"] as? String)?.lowercased(),
           effect == "refused" || effect == "suspected_noop" {
            return false
        }
        return true
    }

    private func isBrowserSurface(_ obs: SurfaceObservation) -> Bool {
        obs.appName.localizedCaseInsensitiveContains("Chrome")
            || obs.appName.localizedCaseInsensitiveContains("Safari")
            || obs.appBundleID.localizedCaseInsensitiveContains("Chrome")
            || obs.appBundleID.localizedCaseInsensitiveContains("Safari")
    }

    public static func extractVisibleAccountIdentifier(from text: String) -> String? {
        // 1. Visible email address in page text (ignoring generic example/placeholder text)
        if let regex = try? NSRegularExpression(pattern: #"\b([A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,})\b"#),
           let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
           let r = Range(match.range(at: 1), in: text) {
            let candidate = String(text[r]).lowercased()
            if !candidate.hasSuffix("@example.com") { return candidate }
        }
        // 2. Visible handle markers (e.g. GitHub "Continue as <handle>" / "Signed in as <handle>")
        if let regex = try? NSRegularExpression(pattern: #"(?i)\b(?:continue as|signed in as|logged in as)\s+@?([A-Za-z0-9][A-Za-z0-9_-]{1,38})\b"#),
           let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
           let r = Range(match.range(at: 1), in: text) {
            return String(text[r]).lowercased()
        }
        return nil
    }

    public func inspectActiveSurface(appBundleID: String?, destination: String) async -> SurfaceObservation {
        await inspectActiveSurface(appBundleID: appBundleID, destination: destination, preferredTitle: nil)
    }

    private func inspectActiveSurface(appBundleID: String?, destination: String, preferredTitle: String?) async -> SurfaceObservation {
        var resolvedPID: Int?
        var resolvedAppName: String?
        if let bid = appBundleID, !bid.isEmpty {
            if let appsResp = callCua("list_apps", args: [:]),
               let apps = appsResp["apps"] as? [[String: Any]],
               let match = apps.first(where: { ($0["bundle_id"] as? String) == bid && (($0["running"] as? Bool) == true) }) {
                if let pid = (match["pid"] as? NSNumber)?.intValue, pid > 0 {
                    resolvedPID = pid
                }
                resolvedAppName = match["name"] as? String
            }
        }
        let allResp = callCua("list_windows", args: [:])
        let allWindows = (allResp?["windows"] as? [[String: Any]] ?? []).filter { w in
            let bounds = w["bounds"] as? [String: Any]
            let h = (bounds?["height"] as? NSNumber)?.doubleValue ?? 0
            return h > 100 && (w["pid"] as? NSNumber) != nil
        }
        let windows: [[String: Any]]
        if let bid = appBundleID, !bid.isEmpty {
            windows = allWindows.filter { w in
                let wPID = (w["pid"] as? NSNumber)?.intValue
                let wName = (w["app_name"] as? String) ?? ""
                if let pid = resolvedPID, wPID == pid { return true }
                if let name = resolvedAppName, wName.caseInsensitiveCompare(name) == .orderedSame { return true }
                return wName.caseInsensitiveCompare(bid) == .orderedSame
            }
        } else {
            windows = allWindows
        }
        let sortedWindows = windows.sorted { a, b in
            let za = (a["z_index"] as? NSNumber)?.intValue ?? -1
            let zb = (b["z_index"] as? NSNumber)?.intValue ?? -1
            return za > zb
        }
        let chosenWin: [String: Any]?
        if let pref = preferredTitle, !pref.isEmpty {
            chosenWin = sortedWindows.first(where: { (($0["title"] as? String) ?? "").localizedCaseInsensitiveContains(pref) })
                ?? sortedWindows.first(where: { ($0["is_on_screen"] as? Bool) == true })
                ?? sortedWindows.first
        } else {
            chosenWin = sortedWindows.first(where: { ($0["is_on_screen"] as? Bool) == true }) ?? sortedWindows.first
        }
        guard let win = chosenWin,
              let pid = (win["pid"] as? NSNumber)?.intValue,
              let wid = (win["window_id"] as? NSNumber)?.intValue else {
            return SurfaceObservation(
                appBundleID: appBundleID ?? "unknown",
                appName: appBundleID ?? "Unknown",
                windowTitle: "",
                urlOrigin: ProviderCapability.normalizeOrigin(destination),
                pageText: ""
            )
        }
        let appName = (win["app_name"] as? String) ?? (appBundleID ?? "Unknown")
        let title = (win["title"] as? String) ?? ""
        let readWindowState: () -> [[String: Any]] = {
            let state = self.callCua("get_window_state", args: [
                "pid": pid,
                "window_id": wid,
                "tree_format": "elements",
                "include_screenshot": false,
                "max_elements": 1000,
            ])
            return state?["elements"] as? [[String: Any]] ?? []
        }
        var rawEls = readWindowState()
        let isBrowser = appName.localizedCaseInsensitiveContains("Chrome") || appName.localizedCaseInsensitiveContains("Safari")
        if isBrowser {
            let hasWebContent = rawEls.contains { e in
                let r = (e["role"] as? String) ?? ""
                return r == "AXWebArea" || r == "AXHeading" || r == "AXSecureTextField"
            }
            if rawEls.count < 25 || !hasWebContent {
                try? await Task.sleep(nanoseconds: 500_000_000)
                rawEls = readWindowState()
            }
        }
        let elements: [SurfaceElement] = rawEls.map { e in
            let lbl = (e["label"] as? String) ?? (e["name"] as? String) ?? ""
            let isOmnibox = lbl.lowercased().contains("address and search") || lbl.lowercased().contains("search or type")
            return SurfaceElement(
                role: (e["role"] as? String) ?? "",
                label: lbl,
                value: isOmnibox ? nil : (e["value"] as? String),
                placeholder: e["placeholder"] as? String,
                elementToken: e["element_token"] as? String,
                enabled: (e["enabled"] as? Bool) ?? true,
                inWebContent: (e["in_web_content"] as? Bool) ?? false
            )
        }
        let webEls = elements.filter(\.inWebContent)
        let textSource = webEls.isEmpty ? elements : webEls
        let pageText = textSource
            .filter { $0.role == "AXStaticText" || $0.role == "AXHeading" || $0.role == "AXButton" || $0.role == "AXLink" }
            .map { [$0.label, $0.value ?? ""].joined(separator: " ") }
            .joined(separator: " ")
        let normOrigin = ProviderCapability.normalizeOrigin(destination)
        let detectedRaw = Self.extractVisibleAccountIdentifier(from: pageText)
        return SurfaceObservation(
            appBundleID: appBundleID ?? appName,
            appName: appName,
            pid: pid,
            windowID: wid,
            windowTitle: title,
            urlOrigin: normOrigin.isEmpty ? nil : normOrigin,
            urlPath: URL(string: destination)?.path,
            pageText: pageText,
            elements: elements,
            detectedAccountRaw: detectedRaw
        )
    }

    public func fillField(observation: SurfaceObservation, roleHint: String, value: String) async throws -> String {
        guard let pid = observation.pid, let wid = observation.windowID else {
            throw RefusalReason.missingCapabilityOrSource
        }
        let targetObj: [String: Any] = ["kind": "window", "pid": pid, "window_id": wid]
        let isBrowser = isBrowserSurface(observation)
        let hasWebFlag = isBrowser && observation.elements.contains(where: \.inWebContent)
        let scopedElements = hasWebFlag ? observation.elements.filter(\.inWebContent) : observation.elements
        let fields = scopedElements.filter {
            ($0.role == "AXTextField" || $0.role == "AXSecureTextField" || $0.role == "AXTextArea") && $0.enabled && $0.elementToken != nil
        }

        // Handle split-character device/OTP boxes (4-8 character boxes, e.g. GitHub /login/device 8 boxes or 6-digit OTP boxes).
        let stripped = value.replacingOccurrences(of: "-", with: "")
        if roleHint.lowercased() == "code", stripped.count >= 4 {
            let codeBoxes = fields.filter { f in
                let lbl = f.label.lowercased()
                return f.role != "AXSecureTextField"
                    && !lbl.contains("address and search") && !lbl.contains("search or type")
                    && !lbl.contains("email")
            }
            if codeBoxes.count >= stripped.count {
                let chars = Array(stripped)
                for i in 0..<chars.count {
                    guard let tok = codeBoxes[i].elementToken else {
                        throw RefusalReason.missingCapabilityOrSource
                    }
                    let ch = String(chars[i])
                    if isBrowser {
                        let resp = callCua("type_text", args: [
                            "target": targetObj, "element_token": tok, "text": ch, "delivery_mode": "foreground"
                        ])
                        guard isCuaActionAccepted(resp) else { throw RefusalReason.readbackFailed }
                    } else {
                        let sv = callCua("set_value", args: ["element_token": tok, "value": ch])
                        if !isCuaActionAccepted(sv) {
                            let resp = callCua("type_text", args: [
                                "target": targetObj, "element_token": tok, "text": ch, "delivery_mode": "foreground"
                            ])
                            guard isCuaActionAccepted(resp) else { throw RefusalReason.readbackFailed }
                        }
                    }
                }
                return "\(pid):\(wid):split_boxes:\(chars.count)"
            }
        }

        let nonOmnibox = fields.filter {
            let l = $0.label.lowercased()
            return !l.contains("address and search") && !l.contains("search or type")
        }
        let hint = roleHint.lowercased()
        let chosen: SurfaceElement?
        if hint == "code" {
            let nonPass = nonOmnibox.filter { $0.role != "AXSecureTextField" && !$0.label.lowercased().contains("email") }
            chosen = nonPass.first(where: { el in
                let text = (el.label + " " + (el.placeholder ?? "")).lowercased()
                return ["code", "otp", "token", "pin", "passcode", "digit", "verify", "character"].contains(where: { text.contains($0) })
            }) ?? (nonPass.count == 1 ? nonPass[0] : nil)
        } else if hint == "email" || hint == "identifier" {
            let nonPass = nonOmnibox.filter { $0.role != "AXSecureTextField" }
            chosen = nonPass.first(where: { el in
                let text = (el.label + " " + (el.placeholder ?? "")).lowercased()
                return ["email", "identifier", "username", "login"].contains(where: { text.contains($0) })
            }) ?? (nonPass.count == 1 ? nonPass[0] : nil)
        } else if hint == "phone" {
            let nonPass = nonOmnibox.filter { $0.role != "AXSecureTextField" }
            chosen = nonPass.first(where: { el in
                let text = (el.label + " " + (el.placeholder ?? "")).lowercased()
                return ["phone", "mobile", "tel"].contains(where: { text.contains($0) })
            }) ?? (nonPass.count == 1 ? nonPass[0] : nil)
        } else if hint == "handle" || hint == "username" {
            let nonPass = nonOmnibox.filter { $0.role != "AXSecureTextField" }
            chosen = nonPass.first(where: { el in
                let text = (el.label + " " + (el.placeholder ?? "")).lowercased()
                return ["username", "handle", "identifier", "email", "login"].contains(where: { text.contains($0) })
            }) ?? (nonPass.count == 1 ? nonPass[0] : nil)
        } else {
            chosen = nonOmnibox.first(where: {
                ($0.label + " " + ($0.placeholder ?? "")).lowercased().contains(hint)
            })
        }
        // Fail closed: NEVER fall back to Chrome's address bar or an unrelated input field.
        guard let target = chosen, let token = target.elementToken else {
            throw RefusalReason.missingCapabilityOrSource
        }
        if isBrowser {
            let existingTrimmed = (target.value ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let desiredTrimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            let alreadyMatches = hint != "code"
                && !existingTrimmed.isEmpty
                && existingTrimmed.caseInsensitiveCompare(desiredTrimmed) == .orderedSame
            if !alreadyMatches {
                if hint != "code" && !existingTrimmed.isEmpty {
                    _ = callCua("click", args: [
                        "target": targetObj, "element_token": token, "delivery_mode": "foreground"
                    ])
                    _ = callCua("hotkey", args: [
                        "target": targetObj, "keys": ["command", "a"], "delivery_mode": "foreground"
                    ])
                    _ = callCua("press_key", args: [
                        "target": targetObj, "key": "backspace", "delivery_mode": "foreground"
                    ])
                }
                let resp = callCua("type_text", args: [
                    "target": targetObj, "element_token": token, "text": value, "delivery_mode": "foreground"
                ])
                guard isCuaActionAccepted(resp) else {
                    throw RefusalReason.readbackFailed
                }
            }
            if roleHint.lowercased() != "code" {
                // Dismiss any floating OS/iCloud Passwords AutoFill popup that may cover the submit button below.
                _ = callCua("press_key", args: [
                    "target": targetObj, "key": "escape", "delivery_mode": "foreground"
                ])
            }
        } else {
            let sv = callCua("set_value", args: ["element_token": token, "value": value])
            if !isCuaActionAccepted(sv) {
                let resp = callCua("type_text", args: [
                    "target": targetObj, "element_token": token, "text": value, "delivery_mode": "foreground"
                ])
                guard isCuaActionAccepted(resp) else {
                    throw RefusalReason.readbackFailed
                }
            }
        }
        return "\(pid):\(wid):\(target.role):\(target.label)"
    }

    public func clickButton(observation: SurfaceObservation, labelKeywords: [String]) async throws {
        guard let pid = observation.pid, let wid = observation.windowID else {
            throw RefusalReason.missingCapabilityOrSource
        }
        let isBrowser = isBrowserSurface(observation)
        let hasWebFlag = isBrowser && observation.elements.contains(where: \.inWebContent)
        let candidates = hasWebFlag ? observation.elements.filter(\.inWebContent) : observation.elements
        let lowerKeys = labelKeywords.map { $0.lowercased() }
        let findMatching: ([SurfaceElement]) -> SurfaceElement? = { pool in
            pool.first(where: { el in
                el.role == "AXButton" && el.enabled && el.elementToken != nil
                    && lowerKeys.contains(where: { el.label.lowercased().contains($0) })
            }) ?? pool.first(where: { el in
                el.role == "AXLink" && el.enabled && el.elementToken != nil
                    && lowerKeys.contains(where: { el.label.lowercased().contains($0) })
            })
        }
        let btn = findMatching(candidates) ?? (hasWebFlag ? findMatching(observation.elements) : nil)
        guard let targetBtn = btn, let token = targetBtn.elementToken else {
            throw RefusalReason.missingCapabilityOrSource
        }
        let targetObj: [String: Any] = ["kind": "window", "pid": pid, "window_id": wid]
        if isBrowser {
            let fg = callCua("click", args: [
                "target": targetObj, "element_token": token, "delivery_mode": "foreground"
            ])
            guard isCuaActionAccepted(fg) else {
                throw RefusalReason.readbackFailed
            }
        } else {
            let bg = callCua("click", args: [
                "target": targetObj, "element_token": token, "delivery_mode": "background"
            ])
            if !isCuaActionAccepted(bg) {
                let fg = callCua("click", args: [
                    "target": targetObj, "element_token": token, "delivery_mode": "foreground"
                ])
                guard isCuaActionAccepted(fg) else {
                    throw RefusalReason.readbackFailed
                }
            }
        }
    }

    /// Opens a tracked disposable tab (or isolated incognito window) in Google Chrome without touching existing user tabs.
    /// Passes URL via osascript argv (never string interpolation) after strict HTTPS/local-HTTP validation.
    public func openBrowserTab(url: String, incognito: Bool = false) async throws -> TrackedSurface {
        let origin = ProviderCapability.normalizeOrigin(url)
        guard !origin.isEmpty,
              (origin.hasPrefix("https://") || ProviderCapability.isLocalHTTP(origin)),
              let cleanURL = URLComponents(string: url.trimmingCharacters(in: .whitespacesAndNewlines))?.url?.absoluteString else {
            throw RefusalReason.untrustedOrigin
        }
        let script: String
        if incognito {
            script = """
            on run argv
                set targetURL to item 1 of argv
                tell application "Google Chrome"
                    set w to make new window with properties {mode:"incognito"}
                    set t to active tab of w
                    set URL of t to targetURL
                    return ((id of w as text) & "," & (id of t as text))
                end tell
            end run
            """
        } else {
            script = """
            on run argv
                set targetURL to item 1 of argv
                tell application "Google Chrome"
                    if (count of windows) = 0 then
                        set w to make new window
                        set t to active tab of w
                        set URL of t to targetURL
                    else
                        set w to front window
                        set t to make new tab at end of tabs of w with properties {URL:targetURL}
                        set active tab index of w to (count of tabs of w)
                    end if
                    return ((id of w as text) & "," & (id of t as text))
                end tell
            end run
            """
        }
        let out = ShellHelper.run("/usr/bin/osascript", args: ["-", cleanURL], stdin: script, timeout: 15)
        let parts = out.stdout.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: ",").map(String.init)
        guard out.status == 0, parts.count == 2, let wid = Int(parts[0]), let tid = Int(parts[1]) else {
            throw RefusalReason.missingCapabilityOrSource
        }
        let kind = incognito ? "chrome_incognito_window" : "chrome_tab"
        let prefix = incognito ? "chrome-incognito" : "chrome"
        return TrackedSurface(kind: kind, identifier: "\(prefix):\(wid):\(tid)", windowID: wid, tabID: tid)
    }

    public func closeTrackedSurface(_ surface: TrackedSurface) async {
        guard (surface.kind == "chrome_tab" || surface.kind == "chrome_incognito_window"),
              let wid = surface.windowID else { return }
        let script: String
        if surface.kind == "chrome_incognito_window" {
            script = """
            tell application "Google Chrome"
                repeat with w in windows
                    if (id of w as text) is "\(wid)" then
                        close w
                        return "closed"
                    end if
                end repeat
            end tell
            """
        } else if let tid = surface.tabID {
            script = """
            tell application "Google Chrome"
                repeat with w in windows
                    if (id of w as text) is "\(wid)" then
                        repeat with t in tabs of w
                            if (id of t as text) is "\(tid)" then
                                close t
                                return "closed"
                            end if
                        end repeat
                    end if
                end repeat
            end tell
            """
        } else {
            return
        }
        _ = ShellHelper.run("/usr/bin/osascript", args: ["-"], stdin: script, timeout: 10)
        endSession()
    }

    public func observeTrackedSurface(_ surface: TrackedSurface) async -> SurfaceObservation {
        guard (surface.kind == "chrome_tab" || surface.kind == "chrome_incognito_window"),
              let wid = surface.windowID else {
            return await inspectActiveSurface(appBundleID: "com.google.Chrome", destination: "")
        }
        // Read ONLY stripped URL (scheme://host/path, never query/fragment signed params) + title + non-secret page structure.
        let urlScript: String
        if surface.kind == "chrome_incognito_window" {
            urlScript = """
            tell application "Google Chrome"
                repeat with w in windows
                    if (id of w as text) is "\(wid)" then
                        set t to active tab of w
                        set u to URL of t
                        set AppleScript's text item delimiters to "?"
                        set cleanU to text item 1 of u
                        set AppleScript's text item delimiters to "#"
                        set cleanU to text item 1 of cleanU
                        set AppleScript's text item delimiters to ""
                        return cleanU & "|||" & (title of t)
                    end if
                end repeat
                return ""
            end tell
            """
        } else if let tid = surface.tabID {
            urlScript = """
            tell application "Google Chrome"
                repeat with w in windows
                    if (id of w as text) is "\(wid)" then
                        repeat with t in tabs of w
                            if (id of t as text) is "\(tid)" then
                                set u to URL of t
                                set AppleScript's text item delimiters to "?"
                                set cleanU to text item 1 of u
                                set AppleScript's text item delimiters to "#"
                                set cleanU to text item 1 of cleanU
                                set AppleScript's text item delimiters to ""
                                return cleanU & "|||" & (title of t)
                            end if
                        end repeat
                    end if
                end repeat
                return ""
            end tell
            """
        } else {
            return await inspectActiveSurface(appBundleID: "com.google.Chrome", destination: "")
        }
        let res = ShellHelper.run("/usr/bin/osascript", args: ["-"], stdin: urlScript, timeout: 10)
        let pieces = res.stdout.trimmingCharacters(in: .whitespacesAndNewlines).components(separatedBy: "|||")
        let urlStr = pieces.first ?? ""
        let title = pieces.count > 1 ? pieces[1] : ""
        var obs = await inspectActiveSurface(appBundleID: "com.google.Chrome", destination: urlStr, preferredTitle: title)
        obs.windowTitle = title.isEmpty ? obs.windowTitle : title
        obs.urlOrigin = ProviderCapability.normalizeOrigin(urlStr)
        obs.urlPath = URL(string: urlStr)?.path
        // Parse OAuth consent scope cues conservatively from visible AX text (e.g. GitHub Authorize page).
        let low = obs.pageText.lowercased()
        var scopes: [String] = []
        if low.contains("public user data") || low.contains("read-only") || low.contains("verify your github identity") || low.contains("personal user data") {
            scopes.append("read:user")
        }
        if low.contains("email address") {
            scopes.append("user:email")
        }
        if low.contains("full control of private repositories") || low.contains("write access to repositories") || low.contains("commit statuses") || low.contains("delete repositories") {
            scopes.append("repo")
        }
        if low.contains("administer") || low.contains("manage organization") {
            scopes.append("admin:org")
        }
        if low.contains("update github action workflows") {
            scopes.append("workflow")
        }
        let elevatedOrOtherCues = [
            "gist", "ssh keys", "gpg keys", "public keys", "webhooks", "packages",
            "codespaces", "notifications", "write access", "read and write",
            "delete ", "organizations and teams", "act on your behalf"
        ]
        if elevatedOrOtherCues.contains(where: { low.contains($0) }) {
            scopes.append("unrecognized_scope")
        }
        obs.requestedScopes = scopes
        if let range = obs.pageText.range(of: #"Authorize\s+([A-Za-z0-9 _.-]{2,40})"#, options: .regularExpression) {
            obs.targetAppName = String(obs.pageText[range]).replacingOccurrences(of: "Authorize ", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return obs
    }
}

// MARK: - Live Device Authorization & HTTP Readback Client

public final class LiveDeviceAuthClient: DeviceAuthClientProtocol, @unchecked Sendable {
    public init() {}

    public func initiate(url: String) async throws -> DeviceAuthInitResponse {
        guard let target = URL(string: url), target.scheme == "https" else {
            throw RefusalReason.untrustedOrigin
        }
        var req = URLRequest(url: target)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.httpBody = Data("{}".utf8)
        let (data, resp) = try await URLSession.shared.data(for: req)
        guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw RefusalReason.readbackFailed
        }
        return try JSONDecoder().decode(DeviceAuthInitResponse.self, from: data)
    }

    public func pollToken(url: String, deviceCode: String) async throws -> DeviceTokenPollResult {
        guard let target = URL(string: url), target.scheme == "https" else {
            throw RefusalReason.untrustedOrigin
        }
        var req = URLRequest(url: target)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.httpBody = try JSONSerialization.data(withJSONObject: ["device_code": deviceCode])
        let (data, _) = try await URLSession.shared.data(for: req)
        guard let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return .pending
        }
        if let token = obj["token"] as? String ?? obj["access_token"] as? String, !token.isEmpty {
            return .approved(token: token)
        }
        let err = (obj["error"] as? String ?? "").lowercased()
        if err == "authorization_pending" || err.isEmpty {
            return .pending
        }
        if err == "slow_down" {
            return .slowDown
        }
        return .expiredOrDenied(err)
    }

    public func verifyAuthenticatedReadback(url: String, bearerToken: String, expectedField: String) async -> ReadbackProof {
        guard let target = URL(string: url), target.scheme == "https" else {
            return ReadbackProof(verified: false, surface: "http_readback", statusSummary: "untrusted_origin")
        }
        var req = URLRequest(url: target)
        req.httpMethod = "GET"
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("Bearer \(bearerToken)", forHTTPHeaderField: "Authorization")
        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            guard let http = resp as? HTTPURLResponse else {
                return ReadbackProof(verified: false, surface: "http_readback", statusSummary: "no_http_response")
            }
            guard (200..<300).contains(http.statusCode) else {
                return ReadbackProof(verified: false, surface: "http_readback", statusSummary: "http_\(http.statusCode)")
            }
            var meta: [String: String] = ["http_status": "\(http.statusCode)"]
            if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                if let list = obj[expectedField] as? [[String: Any]] {
                    meta["key_count"] = "\(list.count)"
                    if let current = list.first(where: { ($0["current"] as? Bool) == true }) ?? list.first {
                        if let id = current["id"] as? String { meta["active_token_id"] = id }
                        if let created = current["created_at"] as? String { meta["token_created_at"] = created }
                    }
                } else if let arr = obj[expectedField] as? [Any] {
                    meta["item_count"] = "\(arr.count)"
                }
            } else if let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] {
                meta["key_count"] = "\(arr.count)"
                if let current = arr.first(where: { ($0["current"] as? Bool) == true }) ?? arr.first {
                    if let id = current["id"] as? String { meta["active_token_id"] = id }
                    if let created = current["created_at"] as? String { meta["token_created_at"] = created }
                }
            }
            return ReadbackProof(
                verified: true,
                surface: "authenticated_http_readback",
                statusSummary: "HTTP \(http.statusCode) verified via Keychain credential",
                measuredAt: PorterDateFormat.iso8601(Date()),
                metadata: meta
            )
        } catch {
            return ReadbackProof(verified: false, surface: "http_readback", statusSummary: "network_error")
        }
    }
}

// MARK: - Live Roomies Adapter

public final class RoomiesLiveAdapter: RoomiesAdapterProtocol, @unchecked Sendable {
    private let cacheURL: URL
    private let outboxURL: URL

    public init(cacheURL: URL? = nil, outboxURL: URL? = nil) {
        let base = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Caches/LimitBar")
        self.cacheURL = cacheURL ?? base.appendingPathComponent("state-web.json")
        self.outboxURL = outboxURL ?? base.appendingPathComponent("companion/outbox.v1.json")
    }

    public func readStatus(vendor: PorterWebVendor) async -> RoomiesCacheReading {
        guard let data = try? Data(contentsOf: cacheURL),
              let dict = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let entry = dict[vendor.rawValue] as? [String: Any] else {
            return RoomiesCacheReading(vendor: vendor.rawValue, state: "signedOut", measuredAt: nil)
        }
        return RoomiesCacheReading(
            vendor: vendor.rawValue,
            state: (entry["state"] as? String) ?? "unknown",
            measuredAt: entry["measuredAt"] as? String
        )
    }

    public func triggerReconnect(vendor: PorterWebVendor) async throws {
        let route = "roomies-porter://reconnect/\(vendor.rawValue)"
        let out = ShellHelper.run("/usr/bin/open", args: ["-g", route], timeout: 10)
        guard out.status == 0 else { throw RefusalReason.missingCapabilityOrSource }
    }

    public func waitForFreshReadback(
        vendor: PorterWebVendor,
        previousMeasuredAt: String?,
        timeout: TimeInterval = 45
    ) async -> ReadbackProof {
        let prevDate = previousMeasuredAt.flatMap { PorterDateFormat.parseISO8601($0) }
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            let current = await readStatus(vendor: vendor)
            if current.state == "ok", let m = current.measuredAt {
                let isFresh: Bool = {
                    guard let prevDate else { return true }
                    guard let curDate = PorterDateFormat.parseISO8601(m) else { return false }
                    return curDate > prevDate
                }()
                if isFresh {
                    let outboxOK = FileManager.default.fileExists(atPath: outboxURL.path)
                    return ReadbackProof(
                        verified: true,
                        surface: "roomies_state_web",
                        statusSummary: "Roomies \(vendor.rawValue) state=ok with fresh measuredAt",
                        measuredAt: m,
                        previousMeasuredAt: previousMeasuredAt,
                        metadata: [
                            "vendor": vendor.rawValue,
                            "state": current.state,
                            "outbox_present": outboxOK ? "true" : "false",
                        ]
                    )
                }
            }
            try? await Task.sleep(nanoseconds: 1_000_000_000)
        }
        let last = await readStatus(vendor: vendor)
        return ReadbackProof(
            verified: false,
            surface: "roomies_state_web",
            statusSummary: "Roomies \(vendor.rawValue) did not reach fresh ok state (last=\(last.state))",
            measuredAt: last.measuredAt,
            previousMeasuredAt: previousMeasuredAt,
            metadata: ["vendor": vendor.rawValue, "state": last.state]
        )
    }
}
#endif
