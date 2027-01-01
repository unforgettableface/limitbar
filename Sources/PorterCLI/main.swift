import Foundation
import PorterKit
#if os(macOS)
import AppKit
#endif

@main
struct PorterCLIMain {
    static func main() async {
        let args = Array(CommandLine.arguments.dropFirst())
        guard let cmd = args.first else {
            printUsage()
            exit(0)
        }

        #if os(macOS)
        let engine = await PorterEngine.makeLive()
        #else
        fputs("porter requires macOS\n", stderr)
        exit(1)
        #endif

        switch cmd {
        case "mcp":
            let server = PorterMCPServer(engine: engine)
            let stdoutLock = NSLock()
            let emitLine: @Sendable (String) -> Void = { line in
                stdoutLock.withLock {
                    print(line)
                    fflush(stdout)
                }
            }
            var inFlight: [Task<Void, Never>] = []
            do {
                for try await line in FileHandle.standardInput.bytes.lines {
                    let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
                    if trimmed.isEmpty { continue }
                    let task = Task.detached {
                        if let resp = await server.handleLine(trimmed) {
                            emitLine(resp)
                        }
                    }
                    inFlight.append(task)
                }
            } catch {}
            for task in inFlight {
                await task.value
            }

        case "inspect":
            guard let dest = flagValue("--destination", in: args) else {
                fputs("usage: porter inspect --destination <dest> [--app <bundle_id>] [--account-alias <alias>]\n", stderr)
                exit(2)
            }
            let ctx = await engine.inspect(
                destination: dest,
                appBundleID: flagValue("--app", in: args),
                accountAlias: flagValue("--account-alias", in: args)
            )
            emitRedactedJSON(ctx)

        case "authenticate":
            guard let dest = flagValue("--destination", in: args) else {
                fputs("usage: porter authenticate --destination <dest> [--app <bundle_id>] [--account-alias <alias>] [--intent recover_session|authenticate] [--caller <agent>] [--idempotency-key <key>] [--wait-human <sec>] [--otp-timeout <sec>]\n", stderr)
                exit(2)
            }
            let req = AuthenticateRequest(
                callerAgent: flagValue("--caller", in: args) ?? "cli-agent",
                destination: dest,
                appBundleID: flagValue("--app", in: args),
                accountAlias: flagValue("--account-alias", in: args),
                intent: AuthIntent(rawValue: flagValue("--intent", in: args) ?? "authenticate") ?? .authenticate,
                idempotencyKey: flagValue("--idempotency-key", in: args),
                waitForHumanSeconds: Int(flagValue("--wait-human", in: args) ?? "0") ?? 0,
                otpTimeoutSeconds: Int(flagValue("--otp-timeout", in: args) ?? "90") ?? 90
            )
            let res = await engine.authenticate(req)
            emitRedactedJSON(res)

        case "status":
            guard let sid = flagValue("--session", in: args) else {
                fputs("usage: porter status --session <session_id>\n", stderr); exit(2)
            }
            if let st = await engine.status(sessionID: sid) {
                emitRedactedJSON(st)
            } else {
                fputs("{\"error\":\"session_not_found\"}\n", stderr); exit(1)
            }

        case "verify-resume":
            guard let tok = flagValue("--token", in: args) else {
                fputs("usage: porter verify-resume --token <resume_token> [--destination <dest>] [--caller <agent>]\n", stderr); exit(2)
            }
            let res = await engine.verifyResume(
                token: tok,
                callerAgent: flagValue("--caller", in: args) ?? "cli-agent",
                destination: flagValue("--destination", in: args)
            )
            emitRedactedJSON(res)

        case "continue":
            guard let tok = flagValue("--token", in: args) else {
                fputs("usage: porter continue --token <continuation_token> [--caller <agent>] [--destination <canonical_origin>] [--session <session_id>] [--wait <sec>]\n", stderr); exit(2)
            }
            let res = await engine.continueSession(
                token: tok,
                callerAgent: flagValue("--caller", in: args) ?? "cli-agent",
                destination: flagValue("--destination", in: args),
                sessionID: flagValue("--session", in: args),
                maxWaitSeconds: Int(flagValue("--wait", in: args) ?? "60") ?? 60
            )
            emitRedactedJSON(res)

        case "cancel":
            guard let sid = flagValue("--session", in: args) else {
                fputs("usage: porter cancel --session <session_id>\n", stderr); exit(2)
            }
            let res = await engine.cancel(sessionID: sid)
            emitRedactedJSON(res)

        case "capabilities":
            let caps = await engine.listCapabilities()
            emitRedactedJSON(caps, allowScopedResumeToken: false)

        case "enroll-account":
            guard let alias = flagValue("--alias", in: args),
                  let kind = flagValue("--kind", in: args) else {
                fputs("usage: porter enroll-account --alias <alias> --kind <email|phone|handle> (reads value from stdin)\n", stderr)
                exit(2)
            }
            let rawData = FileHandle.standardInput.readDataToEndOfFile()
            let secret = String(decoding: rawData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !secret.isEmpty else {
                fputs("error: empty account identifier on stdin\n", stderr); exit(2)
            }
            do {
                let meta = try await engine.vault.enrollAccount(alias: alias, kind: kind, rawIdentifier: secret)
                emitRedactedJSON(meta)
            } catch {
                fputs("error: failed to enroll account in Keychain\n", stderr); exit(1)
            }

        case "owner-approve":
            guard let sid = flagValue("--session", in: args) else {
                fputs("usage: porter owner-approve --session <session_id> [--max-scopes read:user,user:email]\n", stderr); exit(2)
            }
            let scopes = (flagValue("--max-scopes", in: args) ?? "read:user,user:email")
                .split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            let res = await engine.ownerApprovePreparedStep(sessionID: sid, maxAllowedScopes: scopes)
            emitRedactedJSON(res)

        case "resume":
            guard let sid = flagValue("--session", in: args) else {
                fputs("usage: porter resume --session <session_id> [--wait <sec>]\n", stderr); exit(2)
            }
            let waitSec = Int(flagValue("--wait", in: args) ?? "120") ?? 120
            let res = await engine.resumePendingChallenge(sessionID: sid, maxWaitSeconds: waitSec)
            emitRedactedJSON(res)

        case "receipts":
            if let id = flagValue("--id", in: args) {
                if let r = await engine.vault.loadReceipt(id: id) {
                    emitRedactedJSON(r, allowScopedResumeToken: false)
                } else {
                    fputs("{\"error\":\"receipt_not_found\"}\n", stderr); exit(1)
                }
            } else {
                let all = await engine.vault.listReceipts()
                emitRedactedJSON(all, allowScopedResumeToken: false)
            }

        case "daemon-start":
            #if os(macOS)
            let helper = flagValue("--helper", in: args) ?? defaultHelperPath()
            startMessagesHelperLaunchAgent(helperPath: helper)
            #endif

        case "daemon-stop":
            #if os(macOS)
            stopMessagesHelperLaunchAgent()
            #endif

        case "daemon-status":
            #if os(macOS)
            let sock = PorterVault.defaultBaseDirectory().appendingPathComponent("porter.sock").path
            if let ping = UnixSocketClient.request(["op": "ping"], socketPath: sock),
               let base = UnixSocketClient.request(["op": "baseline"], socketPath: sock) {
                let out: [String: Any] = ["socket": sock, "ping": ping, "baseline": base]
                if let d = try? JSONSerialization.data(withJSONObject: out, options: [.prettyPrinted, .sortedKeys]) {
                    print(PorterRedactor.redact(String(decoding: d, as: UTF8.self)))
                }
            } else {
                print("{\"ok\":false,\"error\":\"daemon_not_running\"}")
                exit(1)
            }
            #endif

        case "daemon-brands":
            #if os(macOS)
            let src = MessagesOTPLiveSource()
            if let brands = src.queryPublicOTPBrands(),
               let d = try? JSONSerialization.data(withJSONObject: brands, options: [.prettyPrinted, .sortedKeys]) {
                print(PorterRedactor.redact(String(decoding: d, as: UTF8.self)))
            } else {
                print("{\"ok\":false,\"error\":\"daemon_not_running\"}")
                exit(1)
            }
            #endif

        default:
            printUsage()
            exit(2)
        }
    }

    private static func flagValue(_ flag: String, in args: [String]) -> String? {
        guard let i = args.firstIndex(of: flag), i + 1 < args.count else { return nil }
        return args[i + 1]
    }

    private static func emitRedactedJSON<T: Encodable>(_ value: T, allowScopedResumeToken: Bool = true) {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? enc.encode(value) else {
            print("{\"error\":\"encode_failed\"}")
            return
        }
        do {
            try PorterRedactor.assertRedacted(data, allowScopedResumeToken: allowScopedResumeToken)
            print(String(decoding: data, as: UTF8.self))
        } catch {
            print(PorterRedactor.redact(String(decoding: data, as: UTF8.self)))
        }
    }

    #if os(macOS)
    private static func defaultHelperPath() -> String {
        let appSupport = PorterVault.defaultBaseDirectory().appendingPathComponent("porter-messages-helper.py")
        return appSupport.path
    }

    private static func launchAgentPlistURL() -> URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents/local.porter.broker.plist")
    }

    private static func startMessagesHelperLaunchAgent(helperPath: String) {
        let baseDir = PorterVault.defaultBaseDirectory()
        try? FileManager.default.createDirectory(at: baseDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let destHelper = baseDir.appendingPathComponent("porter-messages-helper.py")
        if helperPath != destHelper.path && FileManager.default.fileExists(atPath: helperPath) {
            try? FileManager.default.removeItem(at: destHelper)
            try? FileManager.default.copyItem(atPath: helperPath, toPath: destHelper.path)
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: destHelper.path)
        }
        let pythonPath = FileManager.default.isExecutableFile(atPath: "/opt/homebrew/opt/python@3.14/bin/python3.14")
            ? "/opt/homebrew/opt/python@3.14/bin/python3.14"
            : "/opt/homebrew/bin/python3"
        let sockPath = baseDir.appendingPathComponent("porter.sock").path
        let plist = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
            <key>Label</key><string>local.porter.broker</string>
            <key>ProgramArguments</key>
            <array>
                <string>\(pythonPath)</string>
                <string>\(destHelper.path)</string>
                <string>\(sockPath)</string>
            </array>
            <key>RunAtLoad</key><true/>
            <key>KeepAlive</key><true/>
            <key>LimitLoadToSessionType</key><string>Aqua</string>
            <key>UMask</key><integer>63</integer>
            <key>StandardOutPath</key><string>/dev/null</string>
            <key>StandardErrorPath</key><string>/dev/null</string>
        </dict>
        </plist>
        """
        let plistURL = launchAgentPlistURL()
        try? FileManager.default.createDirectory(at: plistURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? plist.write(to: plistURL, atomically: true, encoding: .utf8)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: plistURL.path)
        let uid = getuid()
        _ = ShellHelper.run("/bin/launchctl", args: ["bootout", "gui/\(uid)/local.porter.broker"], timeout: 5)
        let boot = ShellHelper.run("/bin/launchctl", args: ["bootstrap", "gui/\(uid)", plistURL.path], timeout: 10)
        Thread.sleep(forTimeInterval: 1.0)
        if let base = UnixSocketClient.request(["op": "baseline"], socketPath: sockPath) {
            let out: [String: Any] = ["ok": true, "launchctl_status": boot.status, "baseline": base]
            if let d = try? JSONSerialization.data(withJSONObject: out, options: [.prettyPrinted, .sortedKeys]) {
                print(String(decoding: d, as: UTF8.self))
            }
        } else {
            print("{\"ok\":false,\"launchctl_status\":\(boot.status)}")
            exit(1)
        }
    }

    private static func stopMessagesHelperLaunchAgent() {
        let uid = getuid()
        _ = ShellHelper.run("/bin/launchctl", args: ["bootout", "gui/\(uid)/local.porter.broker"], timeout: 5)
        let sockPath = PorterVault.defaultBaseDirectory().appendingPathComponent("porter.sock")
        try? FileManager.default.removeItem(at: sockPath)
        print("{\"ok\":true,\"stopped\":true}")
    }
    #endif

    private static func printUsage() {
        print("""
        porter — Universal Authentication Broker V1
          porter mcp
          porter inspect --destination <dest> [--app <bundle_id>] [--account-alias <alias>]
          porter authenticate --destination <dest> [--app <bundle_id>] [--account-alias <alias>] [--intent recover_session|authenticate]
          porter status --session <session_id>
          porter verify-resume --token <resume_token> [--destination <dest>] [--caller <agent>]
          porter cancel --session <session_id>
          porter continue --token <continuation_token> [--caller <agent>] [--destination <canonical_origin>] [--wait <sec>]
          porter capabilities
          porter enroll-account --alias <alias> --kind <email|phone|handle>   (owner-only; reads value from stdin)
          porter owner-approve --session <session_id> [--max-scopes <csv>]    (owner-only; not exposed over MCP)
          porter resume --session <session_id> [--wait <sec>]                 (resumes paused human_required challenge)
          porter daemon-start [--helper <path>] | daemon-stop | daemon-status | daemon-brands
          porter receipts [--id <receipt_id>]
        """)
    }
}
