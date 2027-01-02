import CryptoKit
import Foundation

public enum PorterRedactionError: Error, Equatable, Sendable {
    case secretDetected(String)
}

/// Hard-invariant scrubber and commitment helper. Guarantees no raw codes, credentials,
/// tokens, emails, phone numbers, or personal home paths enter MCP responses, logs, or receipts.
public enum PorterRedactor {
    public static func commitment(namespace: String, salt: String, secret: String) -> String {
        let normalized = secret.trimmingCharacters(in: .whitespacesAndNewlines)
        let key = SymmetricKey(data: Data(salt.utf8))
        let payload = Data("porter.v1:\(namespace):\(normalized)".utf8)
        let mac = HMAC<SHA256>.authenticationCode(for: payload, using: key)
        let hex = mac.map { String(format: "%02x", $0) }.joined()
        return "sha256:\(hex)"
    }

    public static func maskAccount(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "<redacted>" }
        if let at = trimmed.firstIndex(of: "@") {
            let local = String(trimmed[..<at])
            let domain = String(trimmed[trimmed.index(after: at)...])
            let head = local.prefix(1)
            return "\(head)***@\(domain)"
        }
        let digits = trimmed.filter(\.isNumber)
        if digits.count >= 7 {
            return "***-\(digits.suffix(2))"
        }
        if trimmed.count <= 2 { return "***" }
        return "\(trimmed.prefix(1))***\(trimmed.suffix(1))"
    }

    public static func redact(_ text: String) -> String {
        var out = text
        let rules: [(String, String)] = [
            // Bearer / Authorization / Cookie headers
            (#"(?i)(authorization\s*[:=]\s*bearer\s+)[A-Za-z0-9._\-]+"#, "$1<redacted-token>"),
            (#"(?i)(cookie\s*[:=]\s*)[^\r\n;\"']+"#, "$1<redacted-cookie>"),
            // Signed download / cloud storage URLs and sensitive query parameters
            (#"https://(?:storage\.googleapis\.com|takeout-download\.usercontent\.google\.com|[A-Za-z0-9.-]*googleusercontent\.com)/[^\s\"'<>]+"#, "<redacted-signed-url>"),
            (#"(?i)([?&](?:Signature|GoogleAccessId|X-Goog-[A-Za-z0-9-]+|rapt|rart|TL|dsh|token|sig|auth)=)[^&\s\"'<>]+"#, "$1<redacted-param>"),
            // Signed resume tokens (never emit in logs/receipts)
            (#"\bprt_res_[A-Za-z0-9_]+\.[A-Za-z0-9_]+\b"#, "<redacted-resume-token>"),
            // Signed continuation tokens (returned only to the bound caller; never logged)
            (#"\bprt_cnt_[A-Za-z0-9_]+\.[A-Za-z0-9_]+\b"#, "<redacted-continuation-token>"),
            // Provider / API / JWT token shapes
            (#"\bpp_[A-Za-z0-9_\-]{8,}\b"#, "<redacted-token>"),
            (#"\bgh[pousr]_[A-Za-z0-9]{20,}\b"#, "<redacted-token>"),
            (#"\bsk-(?:ant-)?[A-Za-z0-9_\-]{12,}\b"#, "<redacted-token>"),
            (#"\bxai-[A-Za-z0-9]{16,}\b"#, "<redacted-token>"),
            (#"\bAIza[0-9A-Za-z_\-]{25,}\b"#, "<redacted-token>"),
            (#"\beyJ[A-Za-z0-9_\-]{12,}\.[A-Za-z0-9_\-]{12,}(?:\.[A-Za-z0-9_\-]*)?\b"#, "<redacted-jwt>"),
            // JSON device_code / user_code fields
            (#"(?i)(\"(?:device_code|user_code)\"\s*:\s*\")[^\"]{4,}(\")"#, "$1<redacted-device-secret>$2"),
            // Device user codes (XXXX-XXXX)
            (#"\b[A-Z0-9]{4}-[A-Z0-9]{4}\b"#, "<redacted-device-code>"),
            // Grouped 10-digit security codes (e.g. g.co/sc "12345 67890")
            (#"(?<!\d)\d{5}\s+\d{5}(?!\d)"#, "<redacted-security-code>"),
            // Email addresses (exempt ONLY exact maskAccount shape `[A-Za-z0-9]***@`)
            (#"(?<![A-Za-z0-9._%+-])(?![A-Za-z0-9]\*\*\*@)[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}\b"#, "<redacted-email>"),
            // Phone numbers (formatted or E.164 with leading +, never matching decimal Unix timestamps)
            (#"(?<!\w)(?:\+\d{1,3}[\s.-]?(?:\(\d{3}\)|\d{3})[\s.-]?\d{3}[\s.-]?\d{4}|(?:\(\d{3}\)[\s.-]?|\d{3}[\s.-])\d{3}[\s.-]\d{4})(?!\w|\.\d)"#, "<redacted-phone>"),
            // Personal macOS / Linux home paths
            (#"/Users/(?!(?:runner|you|USER|example|Shared)\b)[A-Za-z0-9._-]+"#, "/Users/<you>"),
            (#"/home/(?!(?:runner|user)\b)[a-z][a-z0-9._-]+"#, "/home/user"),
            // OTP / security codes in JSON or labeled contexts (4-10 digits)
            (#"(?i)(\"?(?:code|otp|passcode|pin|verification|security[_ ]?code)\"?\s*(?:[:=#]|\s)\s*\"?)(?:\d{4,10}|\d{4,5}\s+\d{4,5})(\"?)\b"#, "$1<redacted-otp>$2"),
        ]
        for (pattern, replacement) in rules {
            if let regex = try? NSRegularExpression(pattern: pattern) {
                let range = NSRange(out.startIndex..., in: out)
                out = regex.stringByReplacingMatches(in: out, range: range, withTemplate: replacement)
            }
        }
        return out
    }

    /// Asserts that serialized JSON or log bytes contain zero detectable secrets, raw OTPs,
    /// tokens, emails, phone numbers, or personal home paths.
    public static func assertRedacted(
        _ data: Data,
        knownSecrets: [String] = [],
        allowScopedResumeToken: Bool = false
    ) throws {
        guard let text = String(data: data, encoding: .utf8) else { return }
        for secret in knownSecrets where secret.count >= 4 {
            if text.contains(secret) {
                throw PorterRedactionError.secretDetected("known_secret_present")
            }
        }
        var checks: [(String, String)] = [
            ("authorization_bearer", #"(?i)authorization\s*[:=]\s*bearer\s+(?!\s*<redacted)[A-Za-z0-9._\-]+"#),
            ("cookie_header", #"(?i)cookie\s*[:=](?!\s*<redacted)\s*[^\r\n;\"']+"#),
            ("signed_storage_url", #"https://(?:storage\.googleapis\.com|takeout-download\.usercontent\.google\.com|[A-Za-z0-9.-]*googleusercontent\.com)/[^\s\"'<>]+"#),
            ("sensitive_url_param", #"(?i)[?&](?:Signature|GoogleAccessId|X-Goog-[A-Za-z0-9-]+|rapt|rart|TL|dsh|token|sig|auth)=(?!<redacted)[^&\s\"'<>]+"#),
            ("publicpaper_token", #"\bpp_[A-Za-z0-9_\-]{8,}\b"#),
            ("github_token", #"\bgh[pousr]_[A-Za-z0-9]{20,}\b"#),
            ("api_key", #"\b(?:sk-(?:ant-)?[A-Za-z0-9_\-]{12,}|xai-[A-Za-z0-9]{16,}|AIza[0-9A-Za-z_\-]{25,})\b"#),
            ("jwt", #"\beyJ[A-Za-z0-9_\-]{12,}\.[A-Za-z0-9_\-]{12,}"#),
            ("device_secret_field", #"(?i)\"(?:device_code|user_code)\"\s*:\s*\"(?!<redacted)[^\"]{4,}\""#),
            ("device_user_code", #"\b[A-Z0-9]{4}-[A-Z0-9]{4}\b"#),
            ("grouped_security_code", #"(?<!\d)\d{5}\s+\d{5}(?!\d)"#),
            ("raw_email", #"(?<![A-Za-z0-9._%+-])(?![A-Za-z0-9]\*\*\*@)[A-Za-z0-9._%+-]+@(?!example\.com\b|users\.noreply\.github\.com\b)[A-Za-z0-9.-]+\.[A-Za-z]{2,}\b"#),
            ("phone_number", #"(?<!\w)(?:\+\d{1,3}[\s.-]?(?:\(\d{3}\)|\d{3})[\s.-]?\d{3}[\s.-]?\d{4}|(?:\(\d{3}\)[\s.-]?|\d{3}[\s.-])\d{3}[\s.-]\d{4})(?!\w|\.\d)"#),
            ("personal_home_path", #"/Users/(?!(?:runner|you|USER|example|Shared)\b)[A-Za-z0-9._-]+"#),
            ("linux_home_path", #"/home/(?!(?:runner|user)\b)[a-z][a-z0-9._-]+"#),
            ("json_or_labeled_otp", #"(?i)\"?(?:code|otp|passcode|pin|verification|security[_ ]?code)\"?\s*(?:[:=#]|\s)\s*\"?(?:\d{4,10}|\d{4,5}\s+\d{4,5})\"?\b"#),
            ("private_key", #"-----BEGIN [A-Z ]*PRIVATE KEY-----"#),
        ]
        if !allowScopedResumeToken {
            checks.append(("signed_resume_token", #"\bprt_res_[A-Za-z0-9_]+\.[A-Za-z0-9_]+\b"#))
            checks.append(("signed_continuation_token", #"\bprt_cnt_[A-Za-z0-9_]+\.[A-Za-z0-9_]+\b"#))
        }
        for (name, pattern) in checks {
            if let regex = try? NSRegularExpression(pattern: pattern),
               regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil {
                throw PorterRedactionError.secretDetected(name)
            }
        }
    }
}
