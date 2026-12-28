import Foundation
import Testing
@testable import PorterKit

@Suite("MCP Contract & Zero-Secret Redaction")
struct MCPContractAndRedactionTests {
    @Test func redactorDetectsAndScrubsTokensOTPsEmailsPhonesAndHomePaths() throws {
        let fakePP = "pp_" + "LiveSecretToken" + "1234567890"
        let fakeGH = "gho_" + String(repeating: "a", count: 36)
        let fakeJWT = "eyJ" + String(repeating: "b", count: 24) + "." + String(repeating: "c", count: 24)
        let fakeUserPath = "/Users/" + "alice" + "/private"
        let fakeEmail = "alice" + "@" + "contoso.org"
        let sample = "Authorization: Bearer \(fakePP) token=\(fakeGH) jwt=\(fakeJWT) code: 482910 device=ABCD-9876 email=\(fakeEmail) phone=+1-555-867-5309 path=\(fakeUserPath)"

        #expect(throws: PorterRedactionError.self) {
            try PorterRedactor.assertRedacted(Data(sample.utf8), knownSecrets: ["482910", "ABCD-9876", fakePP])
        }

        let scrubbed = PorterRedactor.redact(sample)
        #expect(!scrubbed.contains(fakePP))
        #expect(!scrubbed.contains(fakeGH))
        #expect(!scrubbed.contains(fakeJWT))
        #expect(!scrubbed.contains("482910"))
        #expect(!scrubbed.contains("ABCD-9876"))
        #expect(!scrubbed.contains(fakeEmail))
        #expect(!scrubbed.contains("867-5309"))
        #expect(!scrubbed.contains("/Users/" + "alice"))
        try PorterRedactor.assertRedacted(Data(scrubbed.utf8), knownSecrets: ["482910", "ABCD-9876", fakePP])
    }

    @Test func mcpServerHandlesAllSixToolsRefusesOwnerApproveAndNeverExposesSecrets() async throws {
        let tmp = makeTempPorterDir()
        defer { try? FileManager.default.removeItem(at: tmp) }
        let vault = PorterVault(baseDirectory: tmp, keychain: InMemoryKeychainStore())
        let broker = OTPBroker(salt: await vault.salt)
        let roomies = FakeRoomiesAdapter(
            reading: RoomiesCacheReading(vendor: "muse", state: "expired", measuredAt: "2026-12-25T04:23:21Z"),
            readback: ReadbackProof(verified: true, surface: "roomies_state_web", statusSummary: "fresh ok", measuredAt: "2026-12-28T19:00:00Z")
        )
        let engine = PorterEngine(vault: vault, otpBroker: broker, roomiesAdapter: roomies)
        let server = PorterMCPServer(engine: engine)

        // 1. initialize
        let initResp = try #require(await server.handleLine(#"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{}}"#))
        #expect(initResp.contains("porter-auth-broker"))

        // 2. tools/list: must expose exact 6 agent tools and NEVER owner_approve
        let listResp = try #require(await server.handleLine(#"{"jsonrpc":"2.0","id":2,"method":"tools/list","params":{}}"#))
        for tool in ["porter_inspect", "porter_authenticate", "porter_status", "porter_verify_resume", "porter_cancel", "porter_list_capabilities"] {
            #expect(listResp.contains(tool))
        }
        #expect(!listResp.contains("owner_approve"))

        // 3. Calling unauthorized owner_approve over MCP must return JSON-RPC error
        let denied = try #require(await server.handleLine(#"{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"owner_approve","arguments":{}}}"#))
        #expect(denied.contains("\"error\""))

        // 4. porter_authenticate for Roomies Muse -> returns scoped resume_token and receipt_id
        let authResp = try #require(await server.handleLine(#"{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"porter_authenticate","arguments":{"destination":"https://muse.ai","app_bundle_id":"io.github.dancik.limitbar","intent":"recover_session","caller_agent":"test-agent"}}}"#))
        try PorterRedactor.assertRedacted(Data(authResp.utf8), allowScopedResumeToken: true)
        #expect(authResp.contains("prt_res_"))
        #expect(authResp.contains("prt_rcpt_"))

        // Extract resume_token from MCP response and verify via porter_verify_resume
        let env = try #require(try JSONSerialization.jsonObject(with: Data(authResp.utf8)) as? [String: Any])
        let content = try #require((env["result"] as? [String: Any])?["content"] as? [[String: Any]])
        let innerText = try #require(content.first?["text"] as? String)
        let innerObj = try #require(try JSONSerialization.jsonObject(with: Data(innerText.utf8)) as? [String: Any])
        let resumeToken = try #require(innerObj["resumeToken"] as? String)
        let sessionID = try #require(innerObj["sessionID"] as? String)

        // Update fake roomies reading to ok for readback verification
        roomies.reading = RoomiesCacheReading(vendor: "muse", state: "ok", measuredAt: "2026-12-28T19:00:00Z")
        let verifyReq = #"{"jsonrpc":"2.0","id":5,"method":"tools/call","params":{"name":"porter_verify_resume","arguments":{"resume_token":"\#(resumeToken)","caller_agent":"test-agent","destination":"https://muse.ai"}}}"#
        let verifyResp = try #require(await server.handleLine(verifyReq))
        let verifyEnv = try #require(try JSONSerialization.jsonObject(with: Data(verifyResp.utf8)) as? [String: Any])
        let verifyText = try #require(((verifyEnv["result"] as? [String: Any])?["content"] as? [[String: Any]])?.first?["text"] as? String)
        let verifyObj = try #require(try JSONSerialization.jsonObject(with: Data(verifyText.utf8)) as? [String: Any])
        #expect((verifyObj["valid"] as? Bool) == true)
        #expect(((verifyObj["readback"] as? [String: Any])?["surface"] as? String) == "roomies_state_web")

        // Cross-agent misuse of resume_token must fail!
        let wrongCallerReq = #"{"jsonrpc":"2.0","id":6,"method":"tools/call","params":{"name":"porter_verify_resume","arguments":{"resume_token":"\#(resumeToken)","caller_agent":"other-agent","destination":"https://muse.ai"}}}"#
        let wrongCallerResp = try #require(await server.handleLine(wrongCallerReq))
        let wrongEnv = try #require(try JSONSerialization.jsonObject(with: Data(wrongCallerResp.utf8)) as? [String: Any])
        let wrongText = try #require(((wrongEnv["result"] as? [String: Any])?["content"] as? [[String: Any]])?.first?["text"] as? String)
        let wrongObj = try #require(try JSONSerialization.jsonObject(with: Data(wrongText.utf8)) as? [String: Any])
        #expect((wrongObj["valid"] as? Bool) == false)

        // porter_status & porter_list_capabilities
        let statusResp = try #require(await server.handleLine(#"{"jsonrpc":"2.0","id":7,"method":"tools/call","params":{"name":"porter_status","arguments":{"session_id":"\#(sessionID)"}}}"#))
        #expect(statusResp.contains("authenticated"))
        let capsResp = try #require(await server.handleLine(#"{"jsonrpc":"2.0","id":8,"method":"tools/call","params":{"name":"porter_list_capabilities","arguments":{}}}"#))
        #expect(capsResp.contains("publicpaper"))
    }
}
