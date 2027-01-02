# Porter — Universal Authentication Broker V1

Porter is a reusable, challenge-driven authentication broker exposed over the **Model Context Protocol (MCP)** (`~/.local/bin/porter mcp`) for local AI agents and apps (including **Roomies** and **Council / Pigeon**). Instead of per-provider login scripts, Porter runs a single state-machine engine (`PorterEngine`) that inspects the active application, destination, account, and authentication state, classifies the live challenge, prefers OS-supported sign-in and Keychain mechanisms, binds routine verification codes strictly to the requesting session, preserves platform security boundaries, and verifies every sign-in via native readback.

---

## 1. Architecture & Security Invariants

| Component | Path | Responsibility |
| --- | --- | --- |
| **Models & Receipts** | `Sources/PorterKit/PorterModels.swift` | Typed `ChallengeKind`, `GrantClassification`, `AuthSessionStatus`, `RefusalReason` (including `account_binding_required`, `identifier_readback_mismatch`, `owner_presence_required`, `session_expired`), `ScopedAuthResult`, `ReadbackProof`, `PorterReceipt`, `SurfaceObservation`. |
| **Challenge Classifier** | `Sources/PorterKit/ChallengeClassifier.swift` | Deterministic classifier over normalized AX/WebKit/browser observations: `existing_session`, `password_keychain`, `email_otp`, `sms_imessage_otp`, `oauth_device_authorization`, `oauth_consent_grant`, `passkey_user_presence`, `mfa_owner_presence`, `captcha_or_account_protection`, `other_interactive`. |
| **Generic Web Contract & Adapters** | `Sources/PorterKit/WebAuthCapability.swift`, `Sources/PorterKit/Adapters/OpenRouterWebAdapter.swift` | Explicit non-wildcard canonical origin/account contracts (`WebAuthContract`, `WebAccountContract`), deterministic pre-submit complete-identifier readback proof (`WebIdentifierReadbackVerifier`), authenticated non-input origin+account readback (`WebAuthenticatedReadback`), and built-in `web.openrouter` adapter strictly separate from `roomies.openrouter`. |
| **OTP Broker** | `Sources/PorterKit/OTPBroker.swift` | Concurrency-safe `actor` enforcing strict recipient binding, sender domain/brand attribution, baseline `ROWID` / message-ID & timestamp freshness, TTL expiry, atomic single-claim CAS across competing requests, immediate cancellation checks, and single-submission arming backed by a SHA-256 commitment ledger (`consumed-codes.json`). |
| **Keychain Vault & Tokens** | `Sources/PorterKit/PorterKeychain.swift` | `MacOSKeychainStore` (Apple-signed `/usr/bin/security -i` stdin hex pipe with deterministic `porter-b64:` encoding & control-char rejection — zero secrets in `argv`, env, or disk; stable ACL across rebuilds), canonicalized enrolled account commitments, `GrantLedger`, and HMAC-SHA256 scoped `resume_token` (`prt_res_<id>.<sig>`) bound to `(caller_agent, destination, capability_id, account_commitment, session_id, expires_at)` with deterministic restart recovery from non-secret `resume-tokens.json`. |
| **Hard Redaction Gate** | `Sources/PorterKit/PorterRedactor.swift` | `assertRedacted` + `redact` blocks emails (including wrapped `*email*`), phone numbers, `Authorization: Bearer`, `Cookie:`, bearer/API tokens (`sk-`, `gh[pousr]_`, `pp_`, `eyJ...`), signed cloud storage URLs (`storage.googleapis.com`, `takeout-download.usercontent.google.com`, `*googleusercontent.com`), sensitive auth query params (`Signature`, `GoogleAccessId`, `X-Goog-*`, `rapt`, `rart`, `TL`, `dsh`, `token`, `sig`, `auth`), grouped 10-digit `g.co/sc` security codes, raw/JSON OTPs, `device_code`, `user_code`, full signed `prt_res_` tokens on disk, and `/Users/<realname>` / `/home/<user>` paths from entering receipts, pending state, logs, Warehouse, or Council. |
| **Minimal Capabilities** | `Sources/PorterKit/PorterCapabilities.swift` | Declarative origin allowlists, protocol endpoints, OTP sender domains/brands, and readback checks — no per-provider login scripts. Unknown HTTPS origins fall back to generic challenge-driven handling. |
| **Engine & Adapters** | `Sources/PorterKit/PorterEngine.swift`, `Sources/PorterKit/Adapters/` | Orchestrates Roomies URL reconnection (`RoomiesLiveAdapter`), RFC 8628 device authorization (`LiveDeviceAuthClient`), read-only Email (`EmailOTPLiveSource`) and Messages (`MessagesOTPLiveSource` via `local.porter.broker`), `cua-driver` native accessibility & tracked disposable browser tabs/incognito windows (`CuaAccessibilityAdapter`), and isolated WebKit surfaces (`PorterWebAuthWindow`). |
| **Local Messages Helper** | `scripts/porter-messages-helper.py` | Owner-only `launchd` LaunchAgent (`local.porter.broker`) listening on `0600` `~/Library/Application Support/Porter/porter.sock` with `LOCAL_PEERCRED` peer-UID verification; opens `~/Library/Messages/chat.db` in strict read-only URI mode (`?mode=ro`) and never logs or persists message bodies, handles, or codes. |
| **MCP Server & CLI** | `Sources/PorterKit/PorterMCPServer.swift`, `Sources/PorterCLI/main.swift` | Non-blocking async JSON-RPC 2.0 stdio MCP server (`porter mcp` via `FileHandle.standardInput.bytes.lines`) and owner-only CLI commands (`enroll-account`, `owner-approve`, `resume`, `daemon-start`). |

### Non-Negotiable Safety Boundaries
1. **Zero credential or code exposure:** Agents receive only `ScopedAuthResult` and an expiring HMAC-signed `resume_token` (`prt_res_...`), never passwords, session cookies, bearer tokens, `device_code`, `user_code`, raw OTPs, emails, or phone numbers. Signed `prt_res_...` tokens are never written to disk (`idempotency/` and `resume-tokens.json` store only non-secret commitments and payload metadata).
2. **Session recovery vs. new access grants:** `ChallengeClassifier` checks `GrantLedger` on every OAuth/consent screen. Unrecorded grants return `status: "human_required"` with `grantClassification: "new_access_grant"` and `refusalReason: "new_access_grant_requires_human"`. Enlarged scopes return `grantClassification: "scope_enlargement"` and `refusalReason: "scope_enlargement_refused"`.
3. **Human-only boundaries preserved:** Biometric/hardware Passkeys / Touch ID (`com.apple.CoreAuthUI` / phone notification prompts), authenticator-app/TOTP/backup-code MFA (`mfa_owner_presence`), CAPTCHA / anti-bot / account-lock / Account Recovery gates (`captcha_or_account_protection`), and un-autofilled passwords pause cleanly at `status: "human_required"` with `preparedHumanStep` and preserve the exact prepared surface for automatic resume. For generic web contracts (`requireOwnerForAllPasskeys = true`, including `web.openrouter`), **all** passkey prompts pause for owner presence. For Ring/Takeout, non-biometric macOS `AuthenticationServices` Passkey `Continue` sheets (without `CoreAuthUI`/Touch ID) remain `challenge_active` so authorized single-click continuation proceeds safely.
4. **Forbidden mutations & binding violations refused:** Password reset screens (`password_reset_forbidden`), account switches or mid-pause alias re-enrollment (`account_mismatch`), missing enrolled account binding (`account_binding_required`), incomplete/mismatched pre-submit identifier readback (`identifier_readback_mismatch`), and untrusted or secondary origins (`untrusted_origin`) fail closed with task-owned tab cleanup.
   - **Generic authenticated identity evidence:** Generic web success requires one complete signed-in account declaration in its own non-input, in-web element (`Signed in as`, `Logged in as`, `Signed-in account`, or `Current signed-in account`), or an explicitly labelled account/user/profile menu control. Arbitrary email text in a footer, billing/contact area, page aggregate, input, or legacy inferred account metadata is not identity proof. Multiple or incomplete authoritative declarations fail with `account_mismatch`, even if one matches the requested alias. An unsupported surface remains unverified until its account control is exposed; Porter never selects the expected email from competing candidates. Classification, initial authentication and paused resume use the same authoritative evidence.
5. **Restart, expiration, and cancellation finality:**
   - **Same-call recovery after restart:** `authenticate` with an `idempotency_key` persists a redacted `0600` scope-bound record (`idempotency/<hash>.json`, keyed by `caller_agent`, `capability_id`, canonical `destination`, `account_alias`, and `idempotency_key`). Across restarts, the same caller recovers the active `human_required` challenge or unexpired caller-bound `resume_token` without opening duplicate tabs or repeating sign-in. A complete private reservation is exclusively published **before** any provider action; failed persistence refuses the call. Pending/terminal evidence must match the reserved session and original receipt identity. An in-flight or crash-uncertain record returns a non-executing `failed / competing_request` observation with the original identifiers and `accountMatch: in_progress_or_uncertain`, never a fresh receipt or a second sign-in. Recovery requires definitive matching pending/terminal evidence or explicit cancellation; a missing/unreadable receipt or old lock timestamp is not proof that an external action did not happen. Corrupt reservations are never overwritten. The initial binding remains immutable. Destination lock removal checks its owner under a local file guard.
   - **Pending challenge expiration (`session_expired`):** Paused `PendingChallengeState` records carry an explicit `expiresAt` TTL (default 15 minutes, backward-compatible with legacy JSON). Expired sessions are rejected on `status`, `resume`, `owner-approve`, idempotent retry, and lock acquisition, cleaning up only task-owned surfaces and releasing stale locks.
   - **Cancellation finality:** `porter_cancel` / `cancel(sessionID:)` writes cross-process `cancelled/<sessionID>.cancel`, aborts in-flight/background work, closes only task-owned surfaces (deduplicated), and permanently blocks subsequent `status`, `resume`, `owner-approve`, `verify_resume`, `finalizeAuthenticated`, `porter_continue`, and idempotent retries from resurrecting the session or issuing a resume token. Cancelling any attempt also cancels its logical call (`callID`) and that call's latest live attempt.
6. **Uncertain effects are never "failed and safe to retry":** every effectful step (identifier/credential submit, passkey `Continue`, code submit, grant authorize, Roomies reconnect route) records its stage **before** acting. If a call then fails without authoritative readback, Porter returns `status: "verifying"`, `refusalReason: "ambiguous_result"` and a `readback_only` blocker, keeps the destination/account lock, and retains the task-owned tab when it still exists. Only readback can close it (see section 2A).

---

## 2A. Blockers, Stages & Bound Durable Continuation (source candidate — Dot validation pending)

Every non-authenticated `ScopedAuthResult` and every receipt carries a redacted `blocker`:

| Field | Meaning |
| --- | --- |
| `blockerClass` | `transient_provider_or_browser` (no auth effect; temporary provider, Roomies route or browser surface failure), `ambiguous_result` (effect possible, outcome unproven), `owner_presence` (Touch ID / passkey / password autofill by the enrolled owner), `user_only_challenge` (CAPTCHA/account protection, new access grant, larger scope), `policy_refusal` (wrong account/origin/caller/destination, reset, duplicate submission), `capability_unavailable`, `in_progress` (another execution owns the call), `resolved_not_authenticated`, `cancelled`, `expired`. |
| `stage` | Furthest point reached: `reserved`, `surface_opened`, `device_code_issued`, `reconnect_triggered`, `identifier_submitted`, `credential_submitted`, `passkey_continued`, `code_submitted`, `grant_authorized`, `completed`. |
| `retrySafety` | `safe_to_retry_same_call`, `continue_after_human_action`, `readback_only`, `observe_only`, `verify_before_new_call`, `new_call_allowed`, `do_not_retry`. |
| `nextAction` | `porter_continue`, `porter_status`, `owner_action_then_continue`, `user_decision_required`, `porter_inspect_then_decide`, `fix_binding_or_inputs`, `new_authenticate_call`, `none`. |
| `externalEffectPossible`, `underlyingReason`, `retryAfterSeconds`, `attempt`/`maxAttempts`, `detail` | Honest effect flag, original refusal, back-off hint, bounded attempt counters, and a redacted human-readable explanation. |

**Continuation token.** When a call can be continued (`human_required`, `verifying`, or a transient pre-effect failure), `porter_authenticate` returns `continuationToken` (`prt_cnt_<id>.<sig>`) and `continuationExpiresAt` to the calling agent only. The HMAC (Keychain-held salt) binds caller agent, session, original receipt, logical `callID`, canonical origin, capability, app bundle, enrolled alias **and** account commitment, intent, sanitized request destination, idempotency scope, attempt, and expiry. Only the token ID and binding metadata are stored (`continuations.json`, `0600`); signatures are never written to disk, receipts, pending state or logs, and `PorterRedactor` scrubs `prt_cnt_` tokens everywhere except the bound caller's MCP/CLI result. The same caller recovers the token after a restart by repeating the same `idempotency_key`.

**`porter_continue(continuation_token, caller_agent, [destination], [session_id], [wait_seconds])`** (agent-safe MCP tool; CLI `porter continue --token ...`):

| Session state | What continuation does | Never does |
| --- | --- | --- |
| `human_required` (`owner_presence` / `user_only_challenge`) | Watches the prepared task-owned surface; after the person acts it finishes OTP binding, single submission, readback and cleanup. Device flows poll the token endpoint. | Approve grants (owner-only `porter owner-approve`), solve CAPTCHAs, touch passkeys. |
| `verifying` (`ambiguous_result`) | Readback only: Roomies `state-web.json` fresh `ok`; device-flow authenticated HTTP readback; generic-web adapter proof of canonical authenticated origin **and** bound non-input account; tracked-browser authenticated origin with matching account commitment. Uses the retained tab, or a new task-owned tab only when the original flow shared the browser profile (never for isolated/incognito surfaces). | Fill, click, submit, or claim another code. |
| Terminal `failed` with `safe_to_retry_same_call` | Starts the next bounded attempt (max 3) of the SAME call: same caller, canonical origin, capability, alias and commitment; new session/receipt linked by `callID`, published by an exclusive `calls/<callID>/attempt-N.json` record. | Start an attempt when any external effect was possible. |
| Terminal `authenticated` / `failed` / `cancelled` | Returns the original receipt (authenticated: caller-bound resume token recovered from the Keychain salt). | Re-execute. |

Resolution of a `verifying` call: authenticated readback finalizes the same session and receipt (and mints the caller-bound `resume_token`); a different/ambiguous signed-in account ends as `policy_refusal` + `verify_before_new_call`; an authoritative signed-out/challenge surface ends as `resolved_not_authenticated` + `new_call_allowed`; no decisive evidence stays `verifying` until the 15-minute TTL, which ends as `expired` + `verify_before_new_call` (never "safe to retry").

**Overlapping callers, restarts, cancellation, TTL.** One continuation per session runs at a time (`leases/<sessionID>.lease`, guarded by a file lock, expiring at `wait_seconds + 90 s`); concurrent callers, including owner `porter resume`, receive an `in_progress` / `observe_only` observation. Wrong caller, wrong canonical origin (aliases such as `ring` are refused), tampered/unknown tokens, a session mismatch, or an alias re-enrolled to another account fail closed with a redacted `0600` refusal receipt; a different caller never learns the session or origin. Expired tokens finalize their own pending session (TTL cleanup of task-owned tabs) or return the recorded terminal receipt.

---

## 2. Reusable MCP Contract (`porter mcp`)

Launch the stdio JSON-RPC 2.0 MCP server (`protocolVersion: "2024-11-05"`, server `porter-auth-broker` v`1.1.0` in this source candidate; installed brokers built before it report `1.0.0`):

```json
{
  "mcpServers": {
    "porter": {
      "command": "~/.local/bin/porter",
      "args": ["mcp"]
    }
  }
}
```

### Exposed MCP Tools (Agent-Safe Only)

| Tool | Required Args | Optional Args | Returns |
| --- | --- | --- | --- |
| `porter_inspect` | `destination` | `app_bundle_id`, `account_alias` | `ActiveSurfaceContext` (redacted active app/window, origin, `authState`, `challengeKind`, `grantClassification`, `requestedScopes`). |
| `porter_authenticate` | `destination` | `app_bundle_id`, `account_alias`, `caller_agent`, `intent` (`recover_session` \| `authenticate`), `idempotency_key`, `wait_for_human_seconds`, `otp_timeout_seconds` | `ScopedAuthResult` (`sessionID`, `status`, `challengeKind`, `grantClassification`, `accountMatch`, `resumeToken`, `resumeExpiresAt`, `preparedHumanStep`, `readback`, `receiptID`, `refusalReason`, `blocker`, `continuationToken`, `continuationExpiresAt`, `callID`, `attempt`). |
| `porter_continue` | `continuation_token` | `caller_agent`, `destination` (canonical only), `session_id`, `wait_seconds` | `ScopedAuthResult` for the same bound call (section 2A). |
| `porter_status` | `session_id` | — | Current redacted `ScopedAuthResult` (with `blocker`, `callID`, `attempt`) for a pending or completed session. Never returns continuation tokens. |
| `porter_verify_resume` | `resume_token` | `caller_agent`, `destination` | `ResumeVerificationResult` (`valid`, `sessionID`, `destination`, `callerAgent`, live `readback`, `receiptID`, `reason`). Enforces strict canonical-origin validation (`destination` must match `ScopedAuthResult.destination`, NOT a capability alias like `roomies.muse` or `ring`). Fails closed on expired, tampered, cancelled, wrong-caller, or wrong-destination tokens and persists a redacted `0600` scoped resume receipt (linking `source_receipt_id` and preserving readiness metadata without ever writing the raw token). |
| `porter_cancel` | `session_id` | — | Aborts pending OTP claims, deletes ephemeral Keychain entries, closes tracked surfaces, writes cancelled receipt. |
| `porter_list_capabilities` | — | — | Minimal declarative `ProviderCapability` table. |

### Owner-Only CLI Commands (Deliberately Excluded from MCP)
Calling any owner-only operation over MCP returns JSON-RPC `-32601 Unknown or unauthorized MCP tool`:
- `porter enroll-account --alias <alias> --kind <email|phone|handle>` — reads identifier from `stdin` into macOS Keychain (`local.porter.account`), persists only SHA-256 commitment + mask in `accounts.json` (`0600`).
- `porter owner-approve --session <session_id> [--max-scopes read:user,user:email]` — verifies requested scopes are within `maxAllowedScopes`, records the grant, approves the prepared consent step, and auto-resumes polling/readback.
- `porter resume --session <session_id> [--wait <sec>]` — watches a paused `human_required` surface (e.g. Touch ID / Password Autofill) and automatically completes subsequent OTP retrieval, single-submission, native readback, and cleanup. Shares the per-session continuation lease with `porter_continue`; a `verifying` session is only reconciled by readback.
- `porter capabilities` — prints the declarative capability table (restored from original candidate `5a84f576`).
- `porter daemon-start | daemon-stop | daemon-status | daemon-brands` — manages the `local.porter.broker` read-only Messages LaunchAgent.

---

## 3. Minimal Declarative Capability Registry

`ProviderCapabilityRegistry` declares only origin boundaries, protocol URLs, OTP sender attribution hints, and readback checks — never hardcoded login scripts:

| Capability ID | Allowed Origins | Preferred Mechanism | OTP Attribution | Readback |
| --- | --- | --- | --- | --- |
| `roomies.<vendor>` (`muse`, `devin`, `cursor`, `openrouter`, `grokbot`, `geminiapp`, `duet`) | First-party vendor origin(s) | `roomiesReconnect(<vendor>)` via `roomies-porter://reconnect/<vendor>` | Vendor domain & brand | `roomies_state_web` (`state == "ok"`, fresh `measuredAt`) |
| `publicpaper` | `https://publicpaper.org`, `https://github.com` | `deviceAuthorization` (`POST /api/auth/device` -> `https://github.com/login/device` -> `POST /api/auth/device/token`) | `github.com` | `GET https://publicpaper.org/api/me/tokens` HTTP 200 via Keychain `local.porter.vault.publicpaper.org` |
| `vercel` | `https://vercel.com` | `webSurface` (clean disposable browser window) | `vercel.com` / `vercel` | Authenticated dashboard surface markers & non-`/login` readback |
| `ring` | `https://ring.com`, `https://account.ring.com`, `https://oauth.ring.com` | `webSurface` (prefers OS/browser Password Autofill) | `ring.com`, `amazon.com` / `ring` | Authenticated Control Center / Devices surface markers |
| `github` | `https://github.com` | `webSurface` | `github.com` / `github` | Authenticated GitHub dashboard markers |
| `google.takeout` | `https://takeout.google.com`, `https://accounts.google.com`, `https://g.co`, `https://myaccount.google.com` | `webSurface` (authorized live Chrome session; multi-origin primary-origin guard) | `accounts.google.com` / `google` (plus same-account `g.co/sc` when actually offered) | `takeout.google.com` archive summary (`archive_id`, `parts_ready`, `total_size`) |
| `web.openrouter` (alias `openrouter`; separate from `roomies.openrouter`) | `https://openrouter.ai`, `https://accounts.openrouter.ai`, `https://clerk.openrouter.ai` (authenticated origin: `https://openrouter.ai` only) | `genericWeb` (`OpenRouterWebAdapter`, explicit enrolled email alias, pre-submit complete-identifier readback, all passkeys owner-presence) | `openrouter.ai`, `clerk.openrouter.ai`, `accounts.openrouter.ai` / `openrouter` | `web_adapter_readback` proving canonical `https://openrouter.ai` non-auth route + bound non-input account commitment |
| `generic.<host>` / `generic.native` | Target exact HTTPS origin (or explicit local HTTP) / native app | Strict `genericWeb` contract (explicit alias, pre-submit & post-auth readback) or `cua-driver` native AX fallback | Derived host/brand | `web_adapter_readback` / surface markers |

---

## 4. Integration Paths

### 4A. Roomies Integration (Live in This Repository)
Roomies keeps strict process and cookie isolation: every web provider owns its own `WKWebsiteDataStore`, and Porter never extracts cookies or calls private APIs.

- **URL Route Contract (`Sources/LimitBarKit/PorterRoute.swift`):** `roomies-porter://reconnect/<vendor>` supports all 7 web vendors (`muse`, `devin`, `cursor`, `openrouter`, `grokbot`, `geminiapp`, `duet`) and preserves `.reconnectMuse` as a compatibility alias. Strict parser rejects CLI vendors, query strings, fragments, userinfo, ports, and percent-encoded paths.
- **Native Reconnection & Auto-Close (`Sources/LimitBar/AppDelegate.swift`, `Sources/LimitBar/Web.swift`):** Valid Porter routes open the provider's existing first-party `SignInWindow` only when the provider is enabled and currently expired/signed out. `SignInWindow(autoCloseOnVerify: true)` runs a debounced post-navigation probe and automatically closes the window once a fresh `ok` snapshot is written to `state-web.json` (and reflected in `companion/outbox.v1.json`) without restarting Roomies.
- **Verification (`RoomiesLiveAdapter`):** Porter triggers `open -g roomies-porter://reconnect/<vendor>` and proves success strictly by reading back `state == "ok"` with `measuredAt > previousMeasuredAt`. Native app readiness (e.g., native Muse app) is never treated as proof of Roomies readiness.

### 4B. Pigeon / Council Integration (`relay/pigeon_driver.py` & `relay/pigeon.py`)
Pigeon already enforces single-submission `armed()` ledgers, `fcntl.flock` turn locks, and read-only message database polling. Integrating Porter requires zero credential handling inside Council or Warehouse:

1. **Preflight before browser/app relay work:** Pigeon spawns `~/.local/bin/porter mcp` (or connects to a long-lived stdio MCP session) and calls:
   ```json
   {"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"porter_inspect","arguments":{"destination":"<origin>","app_bundle_id":"<bundle_id>","account_alias":"primary-email"}}}
   ```
2. **Automatic session recovery / routine verification:** If `authState != "authenticated"`, Pigeon calls:
   ```json
   {"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"porter_authenticate","arguments":{"caller_agent":"pigeon","destination":"<origin>","app_bundle_id":"<bundle_id>","account_alias":"primary-email","intent":"recover_session","idempotency_key":"<turn_id>"}}}
   ```
3. **Scoped handoff & readback verification:**
   - On `status == "authenticated"`: Pigeon stores `(sessionID, destination, resumeToken, receiptID)` in turn state and verifies readiness with `porter_verify_resume` before dispatching the task. **Always pass `ScopedAuthResult.destination` verbatim (the canonical primary origin, never a capability alias)** — Porter intentionally keeps canonical-origin validation strict on `porter_verify_resume`, so passing `"roomies.muse"`, `"ring"`, or `"google.takeout"` fails closed with `valid: false`, `reason: "invalid_expired_or_wrong_scope"` and writes a redacted `0600` refusal receipt. No credentials or OTP codes ever cross into Council logs, transcripts, or Warehouse.
   - On `status == "human_required"`: Pigeon surfaces ONLY `preparedHumanStep` and `blocker.detail` (already redacted by `PorterRedactor`) through Council's single-nudge arbitration, keeps `continuationToken` in turn state, and calls `porter_continue` (same `caller_agent`) until Porter completes after the owner acts. `user_only_challenge` blockers are never automated.
   - On `status == "verifying"` (`ambiguous_result`): Pigeon must not start a new sign-in; it calls `porter_continue` (readback only) after `blocker.retryAfterSeconds`.
   - On `status == "failed"`: follow `blocker.retrySafety` — `safe_to_retry_same_call` → `porter_continue` (or the same `idempotency_key`); `new_call_allowed` → a new call; `verify_before_new_call` → `porter_inspect` and owner review first; `do_not_retry` → fix binding/inputs.
   - On turn abort/timeout: Pigeon calls `porter_cancel(session_id)` to immediately revoke in-flight OTP claims and close tracked surfaces.

#### Pigeon Capability-to-Canonical-Origin Mapping

`porter_inspect` and `porter_authenticate` accept either a capability ID or an allowed origin/URL. `porter_authenticate` always mints the scoped `resume_token` bound to `allowedOrigins[0]` (returned in `ScopedAuthResult.destination`). Pigeon must pass that canonical origin verbatim to `porter_verify_resume`:

| Capability ID (Input Alias) | Canonical Origin (`ScopedAuthResult.destination`) |
| --- | --- |
| `roomies.muse` | `https://muse.ai` |
| `roomies.devin` | `https://app.devin.ai` |
| `roomies.cursor` | `https://cursor.com` |
| `roomies.openrouter` | `https://openrouter.ai` |
| `roomies.grokbot` | `https://grok.com` |
| `roomies.geminiapp` | `https://gemini.google.com` |
| `roomies.duet` | `https://claude.ai` |
| `publicpaper` | `https://publicpaper.org` |
| `vercel` | `https://vercel.com` |
| `ring` | `https://ring.com` |
| `github` | `https://github.com` |
| `google.takeout` | `https://takeout.google.com` |
| `web.openrouter` (`openrouter`) | `https://openrouter.ai` (separate from `roomies.openrouter`; resume token binds `capabilityID` + `accountCommitment`) |
| `generic.<host>` | `https://<host>` |

---

## 5. Verification Receipts (Sanitized)

All receipts below are stored privately outside Git with `0600` permissions and passed `PorterRedactor.assertRedacted` with zero leaked secrets.

### Flow 1 — Existing Muse Session Recovery (Roomies) — PASSED
- **Live window reconnect & auto-close (`prt_rcpt_99379a64b20609ca`, session `prt_ses_506e255c70845291`):**
  - Triggered from `expired` (`previousMeasuredAt: 2026-12-25T04:23:21Z`) via `porter mcp` -> `roomies-porter://reconnect/muse`.
  - Native readback: `surface: "roomies_state_web"`, `state: "ok"`, `measuredAt: "2026-12-28T19:54:10Z"`, `outbox_present: "true"`.
  - Cleanup: `Sign in to muse.ai` auto-closed (`signin_windows_after_autoclose: []`).
  - Resume verification: `porter_verify_resume` returned `valid: true`.
- **Healthy session reuse (`prt_rcpt_0d4d5b02d012f289`, session `prt_ses_3c66f903e75fc03f`):**
  - Confirmed `intent: "recover_session"` reuses a healthy Roomies session immediately (`reused_existing: "true"`) and distinguishes native Muse (`com.meta.endo`) from Roomies (`io.github.dancik.limitbar`).

### Flow 2 — Email OTP (Vercel + Connected Gmail) — PASSED
- **MCP end-to-end authentication (`prt_rcpt_9372734238f3f96a`, session `prt_ses_704cb93dc986069d`):**
  - `callerAgent: "pigeon"`, `destination: "https://vercel.com"`, `challengesObserved: ["password_keychain", "email_otp"]`, `otpChannel: "email"`.
  - `OTPBroker` bound fresh Gmail security code (`messageCommitment: sha256:2054867b...`, `codeCommitment: sha256:1027a8e0...`), armed single submission (`singleSubmissionArmed: true`), and submitted once.
  - Native readback: `surface: "browser_native_readback"`, `verified: true` (authenticated Vercel workspace off `/login`).
  - Scoped resume token check: `porter_verify_resume` returned `valid: true` for `pigeon` and `valid: false` (`invalid_expired_or_wrong_scope`) for `other-agent`.
  - Cleanup: disposable incognito Chrome window closed (`cleanedUpSurfaces: ["chrome-incognito:440255531:440255532"]`, `0` remaining).

### Flow 4 — GitHub Device Authorization (Public Paper) — PASSED
- **Proof 1 — MCP New-Access-Grant Boundary (`prt_rcpt_a699e3d6bf6f2878`, session `prt_ses_8faf0ab4901d98cc`):**
  - Initiated `POST https://publicpaper.org/api/auth/device`, opened tracked Chrome tab to `https://github.com/login/device`, filled 8-box `user_code`, reached `Authorize PublicPaper Auth` (`requestedScopes: ["read:user"]`), and **halted cleanly** with `status: "human_required"`, `challengeKind: "oauth_consent_grant"`, `grantClassification: "new_access_grant"`, `refusalReason: "new_access_grant_requires_human"`.
- **Proof 2 — Owner Approval, Automatic Resume, Keychain Vaulting & HTTP 200 Readback (`prt_rcpt_a699e3d6bf6f2878`):**
  - Owner-only CLI `porter owner-approve --session prt_ses_8faf0ab4901d98cc --max-scopes "read:user,user:email"` approved consent, polled `/api/auth/device/token`, stored the bearer token solely in macOS Keychain (`local.porter.vault.publicpaper.org`), deleted ephemeral `device_code`, verified live `GET https://publicpaper.org/api/me/tokens` (`HTTP 200`, `active_token_id: "4218a44b-2429-41df-8bd0-186d5076384e"`, `key_count: "1"`), and closed the disposable Chrome tab automatically.
- **Proof 3 — Scoped Resume & Existing Session Recovery (`prt_rcpt_baad90d74d654ecf`, session `prt_ses_abe9f153f24ec1e5`):**
  - `porter_verify_resume` confirmed live `HTTP 200` readback (`valid: true`).
  - Follow-up `porter_authenticate(..., intent: "recover_session")` returned immediate `status: "authenticated"`, `challengeKind: "existing_session"`, `grantClassification: "existing_session_recovery"` from Keychain without opening a browser tab.

### Flow 3 — iMessage / SMS OTP (`Messages` via `local.porter.broker` + Ring) — PASSED
- **Read-only Messages daemon (`local.porter.broker`):** Verified live `chat.db?mode=ro` read access over `0600` UID-checked socket (`max_rowid: 312012`, `ok: true`). Fixed a macOS schema bug in `scripts/porter-messages-helper.py` where `primary_recipient` and `poll_otp` referenced a non-existent `message.account_login` column (now uses `coalesce(nullif(m.destination_caller_id, ''), nullif(m.account, ''), '')`).
- **Live non-biometric Passkey + SMS 2SV + MCP Readback (`prt_rcpt_3a1fd62f97a76e47`, session `prt_ses_bae00e9b5bdb1ac8`, 2026-12-30 UTC):**
  - Reused the existing `primary-email` Keychain enrollment (zero re-enrollment, no duplicate sign-in). Selected **Apple Passwords** on Chrome's `"Use a saved passkey for ring.com"` sheet, verified macOS presented a non-biometric `AuthenticationServices` `AXSheet` (`CredentialPickerContinueButton` `"Continue"`, zero `CoreAuthUI`/Touch ID), clicked `"Continue"`, retrieved the fresh 6-digit Ring SMS OTP (`rowid 312011`, `service: SMS`, `brand: ring`) strictly in-memory via `local.porter.broker`, verified on Ring's 2SV screen, and landed on the live authenticated Ring Account Dashboard (`https://account.ring.com/account/dashboard`, `Owner`, `Active Cameras: 2`).
  - Live `porter mcp` `porter_authenticate(..., destination: "https://ring.com", intent: "recover_session")` returned `status: "authenticated"`, `challengeKind: "existing_session"`, `receiptID: "prt_rcpt_3a1fd62f97a76e47"` (`0600`).
  - Strict canonical-origin `porter_verify_resume` returned `valid: true` (`prt_rcpt_f9f933f6031f6ccf`, `0600`) for `"https://ring.com"` and `valid: false` (`invalid_expired_or_wrong_scope`, `prt_rcpt_87bd26a23b6a72d6`, `0600`) for alias `"ring"`.
  - Backward-compatible `PendingChallengeState` decoding verified live against legacy Dec 28 `prt_ses_2650e0ffe486423a.json` (`porter status` + `porter resume` cleanly honor its prior cancellation without decoding errors).
  - Regression coverage added in `GoogleTakeoutAndRedactionTests`: `ringNonBiometricPasskeyAndDashboardReadback` (Apple Passwords picker, non-biometric `Continue` sheet, `account.ring.com/account/dashboard` with Chrome `"Manage your passwords"` toolbar button, `oauth.ring.com` rejection) and `legacyPendingChallengeStateDecodesBackwardCompatibly`.

### Flow 5 — Google Takeout Reauthentication & Multi-Part Readiness (`google.takeout`) — PASSED
- **Live Dec 27 Milo archive (`04c5b246-9a29-4092-9a46-da0680a3cd69`, `8.34 GiB`, 5 parts):**
  - Sanitized receipts: `prt_rcpt_2ae679838a062ed7` (5-part readiness), `prt_rcpt_bf60828ae7b7cfdb` (download-reauth boundary), and `prt_rcpt_90d12a3de92268e1` (post-download verified; `porter_verify_resume` accepted `pigeon` and rejected `other-agent`).
  - Explored Google-offered methods without entering `Account recovery`; authenticated via macOS non-biometric `AuthenticationServices` Passkey `Continue` sheet (no `CoreAuthUI`/Touch ID prompt on host). No duplicate export started; all 5 parts verified sequentially on private Seagate storage outside Git.

### Focused Adversarial & Contract Test Suites (`swift test --filter PorterKitTests`: 34/34 Passed across 10 Suites; Total `swift test`: 177/177 Passed)
1. **Wrong Recipient (`WrongRecipientTests`):** Rejects mismatched email recipient, phished sender domain, mismatched SMS destination phone number, and unrelated SMS brand (`wrong_recipient`).
2. **Stale Code (`StaleCodeTests`):** Rejects pre-baseline `ROWID`, pre-baseline message ID, pre-challenge timestamp, and expired TTL before accepting a fresh code (`stale_code`).
3. **Competing Requests (`CompetingRequestsTests`):** Blocks second concurrent auth for the same `(destination, account)` (`competing_request`), blocks overlapping same-channel sender challenges (`ambiguous_challenge`), and enforces atomic single-claim CAS across sessions (plus cross-process lock files).
4. **Cancellation (`CancellationTests`):** Immediately blocks late OTP claims and submissions after `cancel()`, closes tracked surfaces, records a cancelled receipt (`cancelled`), and supports concurrent MCP `porter_cancel` dispatch and cross-process cancel markers.
5. **Duplicate Submission (`DuplicateSubmissionTests`):** Enforces idempotency keys, arms single-submission *before* UI fill/typing, and blocks double-submit or mirrored SMS/email code replay via the reloaded SHA-256 consumed-code ledger (`duplicate_submission`).
6. **Boundaries, MCP Redaction & Security Hardening (`ClassifierAndBoundaryTests`, `MCPContractAndRedactionTests`, `EndToEndOTPFlowTests`, `SecurityHardeningTests`):** Verifies `new_access_grant` vs `existing_session_recovery` vs `scope_enlargement`, empty/unrecognized OAuth scope fail-closed, exact `requestedSet`-only grant persistence, fail-closed `verifyResume` on revoked Keychain credentials, non-HTTPS/AppleScript-injection refusal (`untrusted_origin`), deterministic `porter-b64:` Keychain encoding, email header blank-line spoofing rejection, CAPTCHA/passkey/account-mismatch/password-reset refusals, rejection of `owner_approve` over MCP, and strict zero-secret redaction.

---

## 6. Remaining Gaps & Honest Limits

1. **Human-only steps stay human-only by design:** Cold password logins where OS/iCloud Passwords AutoFill requires Touch ID unlock, hardware WebAuthn passkeys, CAPTCHAs/anti-bot gates, and first-time OAuth access grants intentionally pause at `human_required` and resume automatically after owner action.
2. **Messages helper packaging:** `local.porter.broker` currently runs `scripts/porter-messages-helper.py` under the owner's FDA-authorized Homebrew Python 3.14 LaunchAgent. Packaging a Developer-ID-signed native Swift helper binary (once Apple Developer provisioning is in place) will remove the Python dependency.
3. **Apple Mail fallback:** `EmailOTPLiveSource` executes live retrieval via the authorized `gmail` CLI on hosts where Apple Mail has no configured accounts; native Apple Mail mailbox parsing remains a future enhancement.
4. **Cross-app `WKWebView` CLI rendering:** Standalone CLI `WKWebView` windows without an active AppKit runloop do not satisfy modern client-side anti-bot/React hydration (e.g. Vercel `botid`); Porter handles these cleanly via tracked disposable incognito Chrome windows that close automatically after readback.
5. **Continuation layer is an unvalidated source candidate:** section 2A (blockers, `porter_continue`, readback-only reconciliation, bounded same-call attempts, leases) has not been compiled, tested or exercised live in this source session; Dot owns build, tests and live acceptance, and the installed `~/.local/bin/porter` is unchanged until the release owner decides.
6. **Readback authority limits:** an ambiguous call whose only surface was an isolated WebKit window or incognito/clean browser window cannot be reconciled once that surface is gone; it stays `verifying` until TTL and then requires inspection (`verify_before_new_call`). Device-flow reconciliation proves a working capability credential, not a specific account. Retained task-owned tabs close on resolution, `porter_cancel`, or the first status/continue/authenticate touch after TTL; an untouched expired session keeps its tab until then.
7. **Background device watcher:** the `wait_for_human_seconds` device-authorization watcher is not yet behind the continuation lease; concurrent continuation on the same device session relies on the existing token-poll/finalize path.
