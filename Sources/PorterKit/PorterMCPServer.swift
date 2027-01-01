import Foundation

/// JSON-RPC 2.0 Model Context Protocol (MCP) server for Porter.
/// Exposes ONLY agent-safe challenge orchestration tools — never credentials, raw codes, or owner-only approvals.
public final class PorterMCPServer: @unchecked Sendable {
    public static let protocolVersion = "2024-11-05"
    public static let serverName = "porter-auth-broker"
    public static let serverVersion = "1.1.0"

    private let engine: PorterEngine

    public init(engine: PorterEngine) {
        self.engine = engine
    }

    /// Processes a single JSON-RPC 2.0 request line and returns a strictly redacted JSON-RPC response line (or nil for notifications).
    public func handleLine(_ line: String) async -> String? {
        guard let data = line.data(using: .utf8),
              let raw = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let method = raw["method"] as? String else {
            return encodeJSONRPCError(id: NSNull(), code: -32700, message: "Parse error")
        }
        let id: Any = raw["id"] ?? NSNull()
        let isNotification = raw["id"] == nil
        let params = raw["params"] as? [String: Any] ?? [:]

        switch method {
        case "initialize":
            let result: [String: Any] = [
                "protocolVersion": Self.protocolVersion,
                "capabilities": ["tools": ["listChanged": false]],
                "serverInfo": ["name": Self.serverName, "version": Self.serverVersion],
            ]
            return encodeJSONRPCResult(id: id, result: result)

        case "notifications/initialized":
            return isNotification ? nil : encodeJSONRPCResult(id: id, result: [:])

        case "ping":
            return encodeJSONRPCResult(id: id, result: [:])

        case "tools/list":
            return encodeJSONRPCResult(id: id, result: ["tools": Self.toolDefinitions()])

        case "tools/call":
            guard let name = params["name"] as? String else {
                return encodeJSONRPCError(id: id, code: -32602, message: "Missing tool name")
            }
            let args = params["arguments"] as? [String: Any] ?? [:]
            return await handleToolCall(id: id, name: name, args: args)

        default:
            return isNotification ? nil : encodeJSONRPCError(id: id, code: -32601, message: "Method not found: \(method)")
        }
    }

    private func handleToolCall(id: Any, name: String, args: [String: Any]) async -> String {
        switch name {
        case "porter_inspect":
            guard let destination = args["destination"] as? String, !destination.isEmpty else {
                return encodeJSONRPCError(id: id, code: -32602, message: "Missing required argument: destination")
            }
            let appBundleID = args["app_bundle_id"] as? String
            let accountAlias = args["account_alias"] as? String
            let ctx = await engine.inspect(destination: destination, appBundleID: appBundleID, accountAlias: accountAlias)
            return encodeToolPayload(id: id, encodable: ctx)

        case "porter_authenticate":
            guard let destination = args["destination"] as? String, !destination.isEmpty else {
                return encodeJSONRPCError(id: id, code: -32602, message: "Missing required argument: destination")
            }
            let intentRaw = (args["intent"] as? String) ?? "authenticate"
            let intent = AuthIntent(rawValue: intentRaw) ?? .authenticate
            let req = AuthenticateRequest(
                callerAgent: (args["caller_agent"] as? String) ?? "mcp-agent",
                destination: destination,
                appBundleID: args["app_bundle_id"] as? String,
                accountAlias: args["account_alias"] as? String,
                intent: intent,
                idempotencyKey: args["idempotency_key"] as? String,
                waitForHumanSeconds: (args["wait_for_human_seconds"] as? NSNumber)?.intValue ?? 0,
                otpTimeoutSeconds: (args["otp_timeout_seconds"] as? NSNumber)?.intValue ?? 90
            )
            let res = await engine.authenticate(req)
            return encodeToolPayload(id: id, encodable: res)

        case "porter_status":
            guard let sessionID = args["session_id"] as? String, !sessionID.isEmpty else {
                return encodeJSONRPCError(id: id, code: -32602, message: "Missing required argument: session_id")
            }
            if let st = await engine.status(sessionID: sessionID) {
                return encodeToolPayload(id: id, encodable: st)
            }
            return encodeJSONRPCError(id: id, code: -32004, message: "Session not found")

        case "porter_verify_resume":
            guard let token = args["resume_token"] as? String, !token.isEmpty else {
                return encodeJSONRPCError(id: id, code: -32602, message: "Missing required argument: resume_token")
            }
            let caller = (args["caller_agent"] as? String) ?? "mcp-agent"
            let dest = args["destination"] as? String
            let verified = await engine.verifyResume(token: token, callerAgent: caller, destination: dest)
            return encodeToolPayload(id: id, encodable: verified)

        case "porter_continue":
            guard let token = args["continuation_token"] as? String, !token.isEmpty else {
                return encodeJSONRPCError(id: id, code: -32602, message: "Missing required argument: continuation_token")
            }
            let res = await engine.continueSession(
                token: token,
                callerAgent: (args["caller_agent"] as? String) ?? "mcp-agent",
                destination: args["destination"] as? String,
                sessionID: args["session_id"] as? String,
                maxWaitSeconds: (args["wait_seconds"] as? NSNumber)?.intValue ?? 60
            )
            return encodeToolPayload(id: id, encodable: res)

        case "porter_cancel":
            guard let sessionID = args["session_id"] as? String, !sessionID.isEmpty else {
                return encodeJSONRPCError(id: id, code: -32602, message: "Missing required argument: session_id")
            }
            let cancelled = await engine.cancel(sessionID: sessionID)
            return encodeToolPayload(id: id, encodable: cancelled)

        case "porter_list_capabilities":
            let caps = await engine.listCapabilities()
            return encodeToolPayload(id: id, encodable: caps)

        default:
            return encodeJSONRPCError(id: id, code: -32601, message: "Unknown or unauthorized MCP tool: \(name)")
        }
    }

    private func encodeToolPayload<T: Encodable>(id: Any, encodable: T) -> String {
        let enc = JSONEncoder()
        enc.outputFormatting = [.sortedKeys]
        guard let jsonData = try? enc.encode(encodable) else {
            return encodeJSONRPCError(id: id, code: -32603, message: "Serialization failed")
        }
        let allowResume = encodable is ScopedAuthResult
        let text: String
        do {
            try PorterRedactor.assertRedacted(jsonData, allowScopedResumeToken: allowResume)
            text = String(decoding: jsonData, as: UTF8.self)
        } catch {
            // Hard safety net: scrub before ever emitting to an agent.
            text = PorterRedactor.redact(String(decoding: jsonData, as: UTF8.self))
        }
        let result: [String: Any] = [
            "content": [["type": "text", "text": text]],
            "isError": false,
        ]
        return encodeJSONRPCResult(id: id, result: result)
    }

    private func encodeJSONRPCResult(id: Any, result: [String: Any]) -> String {
        let env: [String: Any] = ["jsonrpc": "2.0", "id": id, "result": result]
        let data = (try? JSONSerialization.data(withJSONObject: env, options: [.sortedKeys])) ?? Data("{}".utf8)
        return String(decoding: data, as: UTF8.self)
    }

    private func encodeJSONRPCError(id: Any, code: Int, message: String) -> String {
        let env: [String: Any] = [
            "jsonrpc": "2.0",
            "id": id,
            "error": ["code": code, "message": PorterRedactor.redact(message)],
        ]
        let data = (try? JSONSerialization.data(withJSONObject: env, options: [.sortedKeys])) ?? Data("{}".utf8)
        return String(decoding: data, as: UTF8.self)
    }

    public static func toolDefinitions() -> [[String: Any]] {
        [
        [
            "name": "porter_inspect",
            "description": "Inspect the active application/destination and classify its authentication state and challenge kind without exposing credentials.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "destination": ["type": "string", "description": "Target canonical origin or capability ID (e.g. https://openrouter.ai, web.openrouter, https://muse.ai, https://publicpaper.org, roomies.muse)."],
                    "app_bundle_id": ["type": "string", "description": "Optional macOS bundle identifier (e.g. io.github.dancik.limitbar)."],
                    "account_alias": ["type": "string", "description": "Optional Keychain-enrolled account alias."],
                ],
                "required": ["destination"],
            ],
        ],
        [
            "name": "porter_authenticate",
            "description": "Run Porter's challenge-driven authentication broker. Returns ONLY a scoped result, resume_token, prepared_human_step (if human-only), redacted receipt_id, a `blocker` (class, stage, retry_safety, next_action, external_effect_possible) on every non-authenticated outcome, and a caller-bound continuation_token when the call can be continued — never credentials or codes.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "destination": ["type": "string"],
                    "app_bundle_id": ["type": "string"],
                    "account_alias": ["type": "string"],
                    "caller_agent": ["type": "string"],
                    "intent": ["type": "string", "enum": ["recover_session", "authenticate"]],
                    "idempotency_key": ["type": "string"],
                    "wait_for_human_seconds": ["type": "integer"],
                    "otp_timeout_seconds": ["type": "integer"],
                ],
                "required": ["destination"],
            ],
        ],
        [
            "name": "porter_status",
            "description": "Check the current redacted status, blocker (class, stage, retry safety, next action) and automatic resume progress of a Porter authentication session. Never returns continuation tokens.",
            "inputSchema": [
                "type": "object",
                "properties": ["session_id": ["type": "string"]],
                "required": ["session_id"],
            ],
        ],
        [
            "name": "porter_verify_resume",
            "description": "Verify a scoped resume_token against native/API readback without revealing underlying credentials.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "resume_token": ["type": "string"],
                    "caller_agent": ["type": "string"],
                    "destination": ["type": "string"],
                ],
                "required": ["resume_token"],
            ],
        ],
        [
            "name": "porter_continue",
            "description": "Continue exactly the call bound into continuation_token (same caller, session, canonical origin and enrolled account). Owner-presence/user-only pauses: watches the prepared task-owned surface and finishes after the person acts (never approves grants or performs human-only steps). Ambiguous results: readback only, never resubmits. Transient pre-effect failures: runs the next bounded attempt of the SAME call. Terminal outcomes: returns the recorded receipt. Overlapping callers get an observe-only in_progress blocker.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "continuation_token": ["type": "string", "description": "prt_cnt_ token returned to this caller by porter_authenticate/porter_continue."],
                    "caller_agent": ["type": "string", "description": "Must equal the caller_agent the token was issued to."],
                    "destination": ["type": "string", "description": "Optional. If given, must be ScopedAuthResult.destination verbatim (canonical origin, never an alias)."],
                    "session_id": ["type": "string", "description": "Optional consistency check against the token's session."],
                    "wait_seconds": ["type": "integer", "description": "Maximum seconds to watch/read back before returning (1-600, default 60)."],
                ],
                "required": ["continuation_token"],
            ],
        ],
        [
            "name": "porter_cancel",
            "description": "Cancel an active or paused authentication session, abort pending OTP claims, and clean up task-owned surfaces.",
            "inputSchema": [
                "type": "object",
                "properties": ["session_id": ["type": "string"]],
                "required": ["session_id"],
            ],
        ],
        [
            "name": "porter_list_capabilities",
            "description": "List Porter's declarative provider capabilities, including explicit generic web origin/account contracts (e.g. web.openrouter) separate from Roomies.",
            "inputSchema": ["type": "object", "properties": [:]],
        ],
    ]
    }
}
