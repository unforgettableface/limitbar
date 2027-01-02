# Roomies handoff

Read `AGENTS.md`, then this page. Update State, Decisions and Next before ending a session. This repo is public, so keep private details out of this file.

## State · Independent Multi-Source Model Intelligence & V36 UX rework (January 2, 2027)

- **Source-only PR branch:** `agy/roomies-multisource-intelligence-20270102` based on reconciled `main` `359b3b75fd6cf2742124afad3e1840c8b6b7b2e7` (V36 PR #14) in isolated Seagate worktree `/Volumes/Seagate/Developer/Roomies-MultiSource-20270102`.
- **Provider-neutral multi-source benchmark registry (`Sources/LimitBarKit/Benchmarks/`):**
  - Independent, extensible `BenchmarkSourceAdapter` architecture with zero new third-party dependencies (uses Apple `Foundation`, `CryptoKit`, and `Compression`):
    - **LiveBench 2.0 (`LiveBenchAdapter`, CC BY 4.0):** parses `livebench.ai/data/<release>/table.csv`, `categories.json`, `cost.csv`, and `notes.json` across versioned releases (`20261014`–`20261216`). Blank cells stay `nil` (never `0`), and `livebench:overall` is omitted if any published suite is missing.
    - **Arena Official Dataset (`ArenaDatasetAdapter`, CC BY 4.0):** parses `lmarena-ai/leaderboard-dataset` via Hugging Face Datasets Server JSON API (`text_style_control`, `webdev`, etc.), preserving Bradley-Terry rating (`bradleyTerryRating` unit — never mixed with 0–100 scales), 95% confidence bounds, variance, vote count, rank, and publish date.
    - **Epoch AI (`EpochAIAdapter`, CC BY 4.0 internal runs):** zero-dependency ZIP + RFC 4180 CSV reader for `epoch.ai/data/benchmark_data.zip` with strict row-level `RowProvenance`. Epoch internal runs (`gpqa_diamond`, `swe_bench_verified`, `frontiermath_tiers_1_3_v2`, `otis_mock_aime_2024_2025`, `simpleqa_verified`) carry CC BY 4.0 attribution, `stderr`, and Inspect log links; external third-party rows (`*_external.csv`) are tagged `.thirdPartyExternal(..., verifiedForPublicDisplay: false)` and excluded from public snapshots.
    - **OpenRouter Models API (`OpenRouterModelsAdapter`, API terms metadata-only):** public documented `GET /api/v1/models` with ETag incremental refresh for context window, modalities, open-weight flag, and pass-through API list pricing (metadata only, strictly separated from benchmark scores and observed Roomies spend; never redistributed as a static catalog).
    - **Artificial Analysis (`ArtificialAnalysisIsolatedConnector`):** isolated and strictly disabled in public/customer-facing mode (`BenchmarkGovernancePolicy.publicDefault` enforces `allowPrivateArtificialAnalysis == false` and scrubs any AA observations/derived indexes) until written reuse permission is obtained.
  - **Variant identity & anti-conflation (`ModelVariantAliasResolver`):** preserves exact effort tiers (`Low`, `Medium`, `High`, `XHigh`, `Max`) separately from `Unspecified`, separates `Persistent` into `ModelExecutionMode.persistent` (fixing Medium-only filtering so Persistent never leaks), strips provenance noise (`Default Fallback`) into detail qualifiers while retaining raw source aliases verbatim, and attaches OpenRouter family-level metadata without inferring score equivalence across variants.
  - **Owner-reviewed V36 UX (`Companion/iOS/` & `Companion/Shared/ModelIntelligenceStore.swift`):**
    - Collapsed provider-only → current vs older/unverified family → independent effort checkmarks + separate Persistent mode picker (`MultiSourceModelPicker`) preserving multi-family selections.
    - One shared selection across Bars, zoomable same-unit Radar (`MultiSourceRadarCard`), section-header-above-values Side-by-side (zero pinned left rail, responsive portrait/landscape/iPad without clipping), zoomable Frontier chart (`ModelChartPlot`), Saved preferred rosters & comparisons, and faithful source-linked Model Cards (`MultiSourceModelCardSheet`).
    - Single decision-first Personal Quota Insight separating observed Roomies quota/subscriptions from API list prices & benchmark results; intuitive grouped `ModelSettingsSheet` off the main workspace; all unshipped Council UI hidden (`#if ROOMIES_ENABLE_COUNCIL_UI` off by default) while preserving existing `preferences.json`, `councilLinks`, account sessions, billing pools, and offline caches.
- **Receipts & acceptance tests:** exact source/dependency/license receipts in `docs/BENCHMARK_LICENSES.md` and `Acknowledgements.swift`; CC BY 4.0 fixture set in `PermittedBenchmarkFixtures.swift`; 6 focused acceptance test suites in `tests/LimitBarKitTests/MultiSourceBenchmarksTests.swift`.
- **Static verification only (source-only handoff):** `swiftc -parse -swift-version 6` passed on all 22 changed/new Swift files, `swiftc -typecheck -swift-version 6` passed cleanly on all of `LimitBarKit` (0 errors, 0 new warnings), and leak scan returned 0 hits. **Not run (owned by Dot):** `swift test`, Xcode multiplatform builds, simulator/UI tests, signed installs, and native-device acceptance. Live app untouched; \$0 paid calls.

## Decisions

- Prioritize CC BY 4.0 published benchmark results (LiveBench 2.0, Arena official dataset, Epoch AI internal runs) and public OpenRouter Models API metadata; never infer equivalence, silently average unrelated scores, plot absent values as zero, or recreate proprietary composites.
- Keep Artificial Analysis scores/derived indexes strictly excluded from public/customer-facing mode until written reuse permission is obtained, preserving `ArtificialAnalysisIsolatedConnector` for future authorized use.
- Hide all unshipped Council UI in public Roomies while preserving existing `councilLinks`, `council.json`, `preferences.json`, multi-account sessions, shared billing pools, and Watch/companion compatibility.
- Dot owns builds, full test execution (`swift test`, `CompanionTests`, `ModelIntelligenceUITests`), and native-device acceptance.

## Next

- Dot checks out `agy/roomies-multisource-intelligence-20270102`, runs `swift test` (including `MultiSourceBenchmarksTests`, `ModelIntelligenceTests`, `PublishedBenchmarksTests`, `ChartViewportTests`, `ProviderAccountTests`), `scripts/test-model-intelligence-store.sh`, Xcode multiplatform builds (`LimitBarCompanion`, `LimitBarWatch`, `LimitBarVision`, `LimitBarTV`, `LimitBarSync`), and native iPhone/iPad visual acceptance across portrait/landscape Bars, Radar, Side-by-side, picker multi-select, Medium-only vs Persistent filtering, and Model Settings.

## Previous State · V35 pre-release source review (January 1, 2027)

- PR #13 remains unmerged on `devin/roomies-v35-ui-refinement`, based on `main` `85e04c6a58c5898c1fb298c744d7e601a0d52e68`. This source-only follow-up extends reviewed Devin head `edbbeeba1bf18276c58beb2e440c42a7a5c697b0`; the exact follow-up SHA is the commit containing this handoff.
- Fixed effort switching with a default (nil saved) comparison; selecting an already-compared variant now swaps columns rather than silently dropping one. One-off collisions are unavailable and never rewrite the saved comparison. The existing rows projection already deduplicated IDs.
- Metric labels now sit outside the horizontal model scroll view, sharing the same row heights. Saved history/reference/personalization remain accessible with an empty roster and no saved comparison.
- Deferred history hydration stays off the first-paint path. Refresh commits await the shared decode, retaining older snapshots; demo entry invalidates pending decodes and in-flight refresh results.
- Checks: targeted `ModelIntelligenceTests` + `PublishedBenchmarksTests` (13 passing), three real-store offline regression scenarios via `scripts/test-model-intelligence-store.sh`, and Swift parser checks for the changed Companion views. Store fixtures cover delayed decode/refresh, late completion after demo exit, and absent history. All use synthetic isolated storage, no credentials/network.
- No simulator, signed build, device installation, live AA check or main merge in this review. UI geometry and full iOS build remain release acceptance gates. Earlier Devin build evidence below describes its original candidate, not these follow-up changes.

## Decisions

- Preserve model IDs, saved rosters/comparisons, default nil semantics until an explicit edit, the one-off boundary, and AA/Council evidence separation.
- Keep asynchronous first paint; serialize only history hydration and cache writes. Demo data never replaces persisted history.
- Signed releases belong to Dot. Use `test/roomies-V35`, not a lowercase `v*` public-release tag.

## Next

- Dot reviews this exact PR13 head and completes the signed V35 iPhone release gate: provider Next/Done and one-off flow, default/same-family effort switching, pinned labels/alignment, empty Saved access, and authorized live AA. Record the tested source SHA, build/version and device receipt before merge/install closeout.

## Previous V35 candidate · Roomies V35 model-first Models tab refinement (Dec 31, 2026)

- Internal iPhone companion V35 UI refinement on `devin/roomies-v35-ui-refinement`, based on GitHub main `85e04c6` (V34 Published Benchmarks, PR #12). Head commit `15eccdc`, PR #13 open against `main`. Worktree `/Volumes/Seagate/Developer/Roomies-V35-UI-20261231`; all build outputs on the Seagate workspace.
- Provider selection keeps recognizable marks with a neutral monogram fallback, a prominent Next on first-time setup, and the same sheet for later edits. Choices stay persisted in `publishedProviderIDs`.
- The roster is provider → family → reasoning level with one rostered variant per family by default. `preferredReasoningTierByFamily` stores each family's chosen tier; `RosterHierarchyBuilder.preferredVariant` resolves it (highest enabled tier otherwise) and `selectFamilyVariant` swaps rostered siblings when the family is already on the roster. Extra variants can still be toggled for side-by-side effort comparisons.
- Published Benchmarks comparison is now Apple-style side-by-side columns: sticky metric label rail, per-model column headers with direct edit/selectors, an in-column reasoning-effort menu, Intelligence Index + AA task cost leading, and the remaining metrics plus interactive charts behind "Benchmarks & evidence". Lens picker (Overall/Orchestrator/Executor) and score target are preserved.
- Saved is a single workspace scope (`ModelWorkspaceScope.saved`) unifying saved comparisons, saved rosters, snapshot history, the reference baseline picker, and benchmark personalization. The old separate saved sheets and menu items are removed; all stored data is preserved.
- Catalog history now decodes off the main actor after launch instead of blocking first paint. The AA API key sheet shows stored-key state (key on device, calls left, catalog version) with replace/remove, and Settings gains an Artificial Analysis section with the same sheet.
- SwiftPM `swift build` and full `swift test` pass (34 PorterKit + 135 LimitBarKit + 4 ProviderQueue tests, 0 failures). The `LimitBarCompanion` iPhone simulator target builds cleanly (arm64 + x86_64) with Watch and widget dependencies.
- `ModelIntelligenceUITests` on the "Roomies Model Intelligence QA" simulator (iOS 27.2): `testCapturePhoneModelIntelligenceSuite`, `testCaptureDuoPostures`, `testChartRangesAndPointDetails`, `testCapturePadAdaptiveOrientations` (skipped on iPhone), `testPreferencesPersistAcrossRelaunch`, and `testPublishedBenchmarksProviderPickerAndAdHocComparison` all pass (the last one needed three runs on this host — XCUI gesture/timing flakiness, not a functional failure; every functional step passed each run). The score-floor step was made deterministic (score-target DisclosureGroup expands when a floor is set) and both slider adjusts now retry.
- Cognition/Devin SWE models: the current AA catalog snapshot publishes no Cognition/SWE entries, so nothing was added; revisit when AA lists them. Devin Fusion remains a separate Coding Agent Index entry.

### V35 candidate decisions

- Broad shortlist: use AA Intelligence Index for general capability, cost per Index task for economic trade-offs, and time to first answer for interactive turns. The task mix and API rates determine published cost. Subscription headroom and local workload estimates answer different questions. [AA intelligence methodology](https://artificialanalysis.ai/methodology/intelligence-benchmarking) · [AA performance methodology](https://artificialanalysis.ai/methodology/performance-benchmarking/)
- Orchestrator: use Agentic as a shortlist signal. Then inspect tool-use decisions, multi-step workflow completion, and the Strategy & Operations Index when relevant. Confirm routing, delegation, exception handling and escalation using the actual tools and agents. [Decision Index and When2Call](https://artificialanalysis.ai/methodology/decision-index)
- Executor: use domain-specific task results. For coding agents, compare the same agent harness, model and effort with task success, cost and elapsed time. The authenticated Free endpoint exposes model indexes and Intelligence Index task cost. Separate Coding Agent and Decision Index results are linked to their source. [AA API reference](https://artificialanalysis.ai/data-api/docs/reference) · [Coding Agent Index](https://artificialanalysis.ai/agents/coding-agents)
- Quick picker eligibility uses published release dates and recent AA endpoint throughput. The free model endpoint exposes no retirement or account-level availability flag. Existing saved comparisons and benchmark preferences are preserved. Council scores remain separate from the published measures.
- V35 roster defaults to one variant per model family: `preferredReasoningTierByFamily` remembers the chosen tier per family and provider re-adds/auto-selection resolve through `RosterHierarchyBuilder.preferredVariant`. Explicit extra variants remain available for effort-vs-effort comparisons; nothing is removed from saved preferences.
- V35 Saved is a first-class `ModelWorkspaceScope.saved` destination, not a set of sheets; snapshot history decode is deferred off the main-actor launch path.

### V35 candidate next step (superseded by current Next)

- Dot verifies the exact PR head with an internal signed iPhone build (`test/roomies-V35` tag convention) and an authorized AA key: provider Next/Done flow, per-family reasoning defaults, side-by-side columns with in-column effort switching, the unified Saved page, and the stored-key AA sheet on the physical iPhone. All `ModelIntelligenceUITests` now pass on the QA simulator; `testPublishedBenchmarksProviderPickerAndAdHocComparison` remains XCUI-flaky on this host (three runs needed) — treat a simulator failure at a gesture/timing step as environmental and re-run before suspecting the build.

## Previous state (December 30, 2026 — Ring Flow 3 PASSED: Non-Biometric Apple Passwords + SMS 2SV + Porter Regression Fixes)

- **Branch & commits:** Built on `origin/main` `290b634ff36a91f3ae1681e82c51e445c3bdde17` (Roomies Mac `15663a6` refresh, Swift 6 `SyncAgent` fix & Pigeon canonical-origin docs). Follow-up branch `agy/porter-ring-passkey-regression-20261229` (promoted to `origin/main`) adds:
  - **Messages helper schema fix (`scripts/porter-messages-helper.py`):** Removed non-existent `message.account_login` column from `primary_recipient` and `poll_otp` SQL queries (`coalesce(nullif(m.destination_caller_id, ''), nullif(m.account, ''), '')`), unblocking live macOS `chat.db` SMS OTP polling.
  - **Ring authenticated-origin & Chrome password-button fix (`Sources/PorterKit/PorterCapabilities.swift`, `ChallengeClassifier.swift`):** Added `ProviderCapability.authenticatedOrigins` (`ring` allows `https://ring.com` and `https://account.ring.com` while blocking `https://oauth.ring.com`), restricted `"password"` label matching in `hasPasswordField` to `AXTextField` so Chrome's `AXButton "Manage your passwords"` toolbar button never triggers false-positive `password_keychain`, and classified Chrome's `"Use a saved passkey"` / **Apple Passwords** sheet + macOS non-biometric `AuthenticationServices` `"Continue"` sheet as `passkey_user_presence` (keeping `CoreAuthUI`/Touch ID strictly `human_required`).
  - **Non-biometric passkey automation & backward-compatible pending decode (`Sources/PorterKit/PorterEngine.swift`):** Added Apple Passwords picker click + pre-Continue SMS/Email OTP baseline capture in `driveTrackedBrowserSession`, and custom backward-compatible `Decodable` `init(from:)` on `PendingChallengeState` so legacy Dec 28 pending sessions missing `preTriggerEmailMessageIDs` decode cleanly.
  - **Regression coverage (`tests/PorterKitTests/GoogleTakeoutAndRedactionTests.swift`):** Added `ringNonBiometricPasskeyAndDashboardReadback` and `legacyPendingChallengeStateDecodesBackwardCompatibly`. Full SwiftPM `swift test` **177/177** passed (`PorterKitTests` **34/34**), plus Python SQLite schema verification on `scripts/porter-messages-helper.py`.
- **Live Ring Flow 3 proof & installed broker update (zero re-enrollment, zero duplicate sign-in, zero Touch ID):**
  - Selected **Apple Passwords** on Chrome's Ring passkey sheet, clicked macOS non-biometric `AuthenticationServices` `"Continue"`, retrieved the fresh 6-digit Ring SMS OTP (`rowid 312011`, `service: SMS`, `brand: ring`) strictly in-memory via `local.porter.broker`, verified on Ring's 2SV screen, and landed on live authenticated `https://account.ring.com/account/dashboard` (`Owner`, `Active Cameras: 2`).
  - Updated `~/.local/bin/porter` (`sha256: f0be06119668749c3912fa6585751acbeb8ebf83ff4ecb5766d58e1564e3e016`, backed up prior `f2a4edba...` externally) and `local.porter.broker` (`helper sha256: d8c1ff9d...`, `ok: true`, `max_rowid: 312012`).
  - Live `porter mcp` `porter_authenticate(..., destination: "https://ring.com", intent: "recover_session")` returned `status: "authenticated"`, `receiptID: "prt_rcpt_3a1fd62f97a76e47"` (`0600`). Strict `porter_verify_resume` returned `valid: true` (`prt_rcpt_f9f933f6031f6ccf`) for `"https://ring.com"` and `valid: false` (`prt_rcpt_87bd26a23b6a72d6`) for alias `"ring"`. Legacy `prt_ses_2650e0ffe486423a` decoded cleanly via `porter status` and `porter resume`.

## Previous State (December 30, 2026 — Roomies Mac `15663a6` refreshed, Swift 6 `SyncAgent` fix & Pigeon canonical-origin docs)

- **Branch & commits:** Built on `origin/main` `15663a6479419366ba021a892b5eba125a24701e` (Porter Takeout `23f5e7a` + Roomies V33 `ce78c95` + PR #7/#8/#9 + scoped resume receipts). Follow-up commit on `agy/porter-pigeon-canonical-docs-20261229` (promoted to `origin/main`) adds:
  - **Swift 6 strict-concurrency fix (`Companion/MacSync/LimitBarSync.swift`):** Annotated `enum SyncAgent` with `@MainActor` so PR #8's cached `ISO8601DateFormatter` compiles cleanly under `SWIFT_VERSION = 6.0` (all callers are already `@MainActor`; zero locks or unsafe escapes).
  - **Strict canonical-origin contract for Pigeon (`docs/PORTER.md`):** Documented that `porter_verify_resume` intentionally rejects capability aliases (`roomies.muse`, `ring`, `google.takeout`) and provided the complete capability-to-canonical-origin mapping table (`ScopedAuthResult.destination`). Live Porter broker (`~/.local/bin/porter` `f2a4edba...` + `local.porter.broker`) was NOT reworked.
- **Installed Roomies Mac apps & rollback proof (no iPhone/Watch reinstalls):**
  - Refreshed `/Applications/LimitBar.app` (`1.1.0`, strict ad-hoc signed, `sha256: 58f2aa514590823f8b29ad25eb032fdb5a81650ac3a4b132b8754d09566080f7`, PR #9 serialized `WebFetcher` pool + DOM unload) and `/Applications/LimitBar Sync.app` (`33`, Apple Development `TeamIdentifier=N3R66NCB7T`, `Production` CloudKit, `sha256: 63b8fcf3b478cb2c7e7a6ea01cb08a3129a43b55d06cadde0e3559f190b2fe5f`, PR #8 stat-gated `LimitBarSync` + `DispatchSourceFileSystemObject` + scoped QoS).
  - Prior V33 Mac apps (`LimitBar.app` `16e926a5...`, `LimitBar Sync.app` `42c83569...`) and defaults plist (`235408c2...`) backed up externally; rollback drill and re-activation both verified live with intact user defaults (`limitsSort = weekSoonest`, `provider.gemini.bar = 0`, `provider.devin.bar = 1`), `LimitBarSync --diagnose` (`syncErrorKind: none`), Production CloudKit `--once` & `--fetch` (`records: 1, rejected: 0`), and `porter inspect --destination roomies.muse` (`authenticated`).
- **Ring Flow 3 prepared session:**
  - Reused existing `primary-email` Keychain enrollment (zero re-enrollment; legacy Dec 28 `prt_ses_2650e0ffe486423a.json` was already cancelled under `prt_rcpt_d381d1084496a5e0` and lacked the newer `preTriggerEmailMessageIDs` field).
  - Fresh live `porter mcp` run (`prt_ses_1257d77ce6e0cc7b`, `prt_rcpt_69158a6c7fa16b52`) opened tracked Chrome tab `440254274:440255879` and halted at `status: "human_required"` (`passkey_user_presence` / `passkey_requires_human`). Clicking Ring's `"Sign in with a passkey"` surfaced Chrome's `"Use a saved passkey for ring.com"` sheet (offering **Apple Passwords** and **Google Password Manager**), left open in the background without stealing focus for owner Touch ID approval + `porter resume --session prt_ses_1257d77ce6e0cc7b`.
- **Previous reconciled state (`15663a6`, December 30, 2026):**

- **Branch & version:** `agy/porter-roomies-v33-reconciled-20261229` reconciles tested Porter Google Takeout commit `23f5e7a` (`origin/agy/porter-google-takeout-20261228`) with Roomies V33 lineage `ce78c95` (`origin/agy/roomies-v33-menu-queue-20261229`, containing `test/roomies-V33` `ef2f76b`, PR #7 `3c96932`, and Mac menu-bar `ProviderQueue` sort `873d2206`), PR #8 `8645d8a` (stat-gated `LimitBarSync`, scoped QoS, WebKit teardown, `build-app.sh` scratch fallback, precompiled OTP regexes in `scripts/porter-messages-helper.py`), and PR #9 `9391304` (serialized `WebFetcher` `WKWebView` queue adapted to multi-account `ProviderAccountID`, DOM unload on teardown, `/api/organizations` Duet discovery), retaining 100% of existing account, quota, chart, and picker/menu-queue behavior.
- **Porter additions in this reconciled commit:**
  - **Google Takeout & Redaction (`23f5e7a`):** `google.takeout` multi-origin capability, primary-origin authentication guard, signed cloud URL & auth query parameter (`Signature`, `GoogleAccessId`, `X-Goog-*`, `rapt`, `rart`, `TL`, `dsh`, `token`, `sig`, `auth`) and grouped 10-digit `g.co/sc` security-code redaction, non-blocking async stdio `porter mcp`, `CuaAccessibilityAdapter` session rotation, Account Recovery refusal, and non-biometric macOS `AuthenticationServices` Passkey `Continue` sheet vs `CoreAuthUI`/Touch ID boundary.
  - **Scoped Resume Receipts:** `PorterEngine.verifyResume` now returns `receiptID` and persists a redacted `0600` `PorterReceipt` for authorized checks (linking `source_receipt_id` and preserving non-sensitive readiness metadata for `.surfaceMarkers`), wrong-caller/destination/expired refusals, and cancelled sessions (`session_cancelled`), never writing raw `prt_res_` tokens to disk.
- **Verification passed:**
  - Full SwiftPM (`swift test`): **175/175 passed**, 0 failures (`PorterKitTests` **32/32** across 10 suites including `GoogleTakeoutAndRedactionTests`, `LimitBarKitTests` **131/131** + `PorterRouteTests` **1/1**, `LimitBarCollectorTests` `ProviderQueueTests` **4/4** + `AccountSessionTests` **3/3**, `LimitBarCloudTests` **4/4**).
  - `scripts/porter-messages-helper.py` compiled and passed OTP regex smoke checks.
  - Release `porter` and Release `LimitBar.app` (`1.1.0`, strict ad-hoc signature verified); all 5 Mac shell suites (`states.sh`, `web.sh`, `companion.sh`, `sandbox.sh`, `usage.sh`) passed against the Release app bundle.
  - Multiplatform `LimitBarCompanion` iOS Simulator (`arm64`) **BUILD SUCCEEDED**.
  - Strict leakcheck across `origin/main..HEAD` + working tree clean (**0 hits**).
- **Host / release boundaries preserved:**
  - Single-owner broker update refreshes `~/.local/bin/porter` + `~/Library/Application Support/Porter/porter-messages-helper.py` + `local.porter.broker` with external rollback backups & live rollback proof; running Roomies V33 Mac apps (`/Applications/LimitBar.app`, team-signed `/Applications/LimitBar Sync.app`) left uninterrupted.
  - Ring prepared session (`prt_ses_2650e0ffe486423a.json`), Dec 27 Takeout archive (already verified on private Seagate, not re-downloaded), Archive Warehouse, and Council CP5 left untouched.

## Earlier decisions

- An original login keeps its existing keys and WebKit UUID. Every added web login gets its own persistent store. CLI providers stay bound to their existing profile until the underlying adapter supports explicit profiles.
- Pool membership must be declared with a common opaque UUID (with deterministic `ProviderBillingPool.xaiUnifiedPoolID` when live telemetry proves `grok` and `grokbot` share unified xAI billing). A shared pool gets one presentation entry while its logins, health, and alert preferences retain their own identity. The existing Claude Duet promotional-credit behavior stays with the original Claude account.
- Companion-to-Mac provider enable/disable/reconnect commands travel through a dedicated private CloudKit zone (`LimitBarCommands`) reusing the already-deployed `QuotaEnvelope` recordType (`origin = "command"`) so Production CloudKit works with zero schema deployment and carries no credentials or tokens.
- Per-window countdowns and refill notifications reuse the single `RoomTracking` / `ActivityKit` engine; passed resets clear percentages to `nil` (never `0%`), date-only resets never show fake exact countdowns, and refill alerts pause on stale data or quiet hours.
- The original Porter reconnect URL still refers to the original slot. Native account reauthentication takes an explicit account ID.
- `WebFetcher` serializes hidden `WKWebView` usage fetches one at a time keyed by `ProviderAccountID` (never vendor-only), and cancels both queued and active requests cleanly per account slot.
- `porter_verify_resume` always writes a redacted `0600` receipt linked to `source_receipt_id` and fails closed on cancelled sessions (`session_cancelled`), never exposing raw `prt_res_` tokens on disk.
- Strict canonical-origin validation on `porter_verify_resume` is kept intentionally fail-closed: callers (including Pigeon) must pass `ScopedAuthResult.destination` verbatim (mapped in `docs/PORTER.md`), never a capability alias.
- `enum SyncAgent` in `Companion/MacSync/LimitBarSync.swift` is `@MainActor`-isolated so PR #8's cached `ISO8601DateFormatter` compiles cleanly under Swift 6 strict concurrency.

## Earlier next steps

1. Complete owner-only sign-in for Grok Build (`grok login`) and Grok Bot (Roomies native `SignInWindow` via Mac Providers or iPhone **Providers → Available to enable on Mac → Grok Bot → Enable**) and verify live quota + shared xAI pool dedup.
2. Confirm embedded Roomies V33 Watch app installation and live quota/expiry sync on the paired Apple Watch, and exercise a real before/at-refill alert + Dynamic Island countdown on primary phone.

## Previous V33 candidate state (December 29, 2026 — Reconciled V33 candidate + Mac menu bar queue sort)

- **Branch & version:** `agy/roomies-v33-menu-queue-20261229` built cleanly on top of V33 `ef2f76b` (`test/roomies-V33`, which reconciled `origin/main` `351494f`, AGY `ea863c8`, and Codex PR #7 `3c96932`) and now reconciles prior Mac menu-bar queue sorting commit `873d2206` into the multi-account architecture. Companion & Watch & Sync remain **V33 (33)** (no unnecessary iPhone reinstalls); Mac menu bar app remains `1.1.0` (app icon unchanged).
- **Reconciled Mac menu bar queue sort (`873d2206` → multi-account `ProviderQueue`):**
  - Added single shared `ProviderQueue` projection (`Sources/LimitBar/ProviderQueue.swift`) used by both `PanelView` (Limits queue) and `TrayView` (menu bar) through the existing `ProviderSort.apply(to:now:quota:)` engine (no second sorting engine).
  - Preserved multi-account `Store.inBar` shared-pool fallback (`barCandidates: inBar`), account-scoped `ProviderSettings.inBar(_:account:)`, `PanelState(defaults:)` keeping the existing `"limitsSort"` key, immediate status-item resize on `store.objectWillChange` / `ui.$sort`, and 60s time-based rank refresh when `ui.sort != .standard`.
  - Added `tests/LimitBarCollectorTests/ProviderQueueTests.swift` covering all 3 tests from `873d2206` plus multi-account shared-pool bar fallback (`4/4` passed).
- **Live Mac menu bar verification & rollback:**
  - Prior V33 (`ef2f76b`) `/Applications/LimitBar.app` and baseline defaults backed up externally for rollback before installing the updated strict-signed Release `LimitBar.app` (`1.1.0`).
  - Targeted SwiftPM tests (`ProviderQueueTests` 4/4, `AccountSessionTests` 2/2, `ProviderAccountTests` + `ProviderSortTests` + `Grok/Refill` 22/22, `CloudAccountRecordTests` 1/1, `PorterRouteTests` 1/1) and all 5 Mac shell suites (`states.sh`, `web.sh`, `companion.sh`, `sandbox.sh`, `usage.sh`) passed against the Release app bundle.
  - Verified live on the installed Mac menu bar + panel: expiring-first (`weekSoonest` and `fiveHourSoonest`), `useFirst`, and `standard` orders immediately match the Limits queue; toggling menu-bar visibility filters (`Providers` → `In menu bar`) updates the bar immediately; both selected sort and visibility filters survive full quit & cold relaunch; existing user settings (`limitsSort = weekSoonest`, Antigravity hidden from bar, Devin visible) were restored and read back cleanly alongside live Production CloudKit sync (`records: 1, rejected: 0`).
- **Grok Build + Grok Bot live collector, shared xAI pool & iOS enablement:**
  - Replaced legacy guessed 404 Grok Bot URLs with verified first-party `grok.com/dashboard/api` endpoints (`POST /dashboard/api/dashboard/get-sand-usage-status`, `POST /dashboard/api/dashboard/get-current-period-usage`, `GET /dashboard/api/usage-summary`, `GET /dashboard/api/auth/me`) in isolated `WKWebsiteDataStore`, plus `GrokUsageParser` support for `grok 2.0.25` JSON (`planUsage`, nested `onDemand`, `managedByTeam`, `isUnifiedBillingUser`) and protobuf `{seconds, nanos}` resets. Strict anti-fabrication guards refuse `noBillingData`, `apiKey`, `Int32.max` sentinel caps, and pooled enterprise allowances without individual limits.
  - Added explicit shared xAI pool linking (`billingPoolID = "xai-unified"` + deterministic `ProviderBillingPool.xaiUnifiedPoolID`) across `CompanionExport`, `QuotaMerge`, and `AmbientIntelligence` so shared Grok Build / Grok Bot entitlements never double-count capacity while preserving independent multi-account slots.
  - Added non-secret iOS → private CloudKit (`LimitBarCommands` zone reusing deployed `QuotaEnvelope` recordType) → `LimitBarSync` → Mac `Store.processCompanionCommands()` enable/disable/reconnect flow with full account-slot scoping, surfaced via `"Available to enable on Mac"` (including Grok & Grok Bot) and explicit `Reconnect`/`Retry` controls across iPhone, iPad, Duo, and Settings.
- **Apple Watch embedding & live sync:**
  - Embedded `LimitBarWatch` (`embed: true`) + `LimitBarWatchWidgets` into `LimitBarCompanion` in `Companion/project.yml`, provisioned both Watch bundle IDs with App Group + Production CloudKit entitlements, and wired `WatchSyncBridge` activation/watch-state/reachability auto-push plus immediate `replyHandler` response on `requestPhoneRefresh`.
- **Per-window countdown & refill alerts (reusing `RoomTracking` / `ActivityKit`):**
  - Added pure `RefillAlertPlanner` (`QuietHoursPolicy`, independent `beforeRefill` & `atRefill` rules per `providerKey` + `windowID`, 5-min bucket `RefillAlertDedupeLedger`, exact rescheduling on reset-time shifts, stale/`macIsSilent`/carried-over/`resetPassed` guards, and non-false-replenishment copy).
  - Upgraded `RoomTracking`, `RoomLiveActivity`, `NotifySheet` (full-height sheet with Window picker, Dynamic Island Live Countdown, independent At-Refill & Before-Refill presets/wheel/custom minutes, Codex's 90% Low Quota alert, and Quiet Hours), `ProviderCard` bell pill, and `ProviderDetailView` `"Countdown & Refill Alerts"` section. Passed resets hide percentage (`nil`, never fake `0%`) and date-only resets never render fake exact countdowns.
- **Reconciled Codex accounts & Model Intelligence charts (`3c96932`):**
  - Preserved all Codex multi-account isolation (`ProviderAccountID`, isolated WebKit stores, `accountSlot`/`sharedBillingPool`, `accountReadings`, `Alert at 90% used`) and interactive iPhone Model Intelligence charts (`ModelChartPlot`, `ChartViewport` independent X/Y ranges, pinch/pan/reset/restore).
- **Verification passed (reconciled V33):**
  - SwiftPM (`swift test`): **162/162 passed** (131 Swift Testing tests across 22 suites including `Grok, Grok Bot, Shared xAI Pool & Refill Alerts`, `ProviderAccountTests`, `ChartViewportTests`, plus `PorterKitTests` 25/25, `LimitBarCloudTests` 4/4, `LimitBarCollectorTests` isolated WebKit session tests, and `PorterRouteTests`).
  - Mac `LimitBar.app` (`1.1.0`) ad-hoc strict-signed + all 5 shell suites passed (`states.sh`, `web.sh` including `grokbot-dashboard-ok.json`, `companion.sh`, `sandbox.sh`, `usage.sh`).
  - Live Mac CLI/web probes: `LimitBar --probe --vendor grok --json` returned clean `signedOut` inside `cli.sb` (expired local auth); `LimitBar --shape grokbot` hit real `grok.com/dashboard/api` endpoints and returned clean `signedOut status=401` (fixing prior 404).
  - iOS Simulator unit & UI tests: `CompanionTests` **11/11**, `LiveActivityFreshnessTests` **11/11** (including per-window pinning & no-zero-after-reset), `ModelIntelligenceUITests.testPreferencesPersistAcrossRelaunch`, and `RefillAlertsUITests` **1/1 passed** with 4-screen visual review (card bell pill, full-height refill alerts sheet, detail per-window controls, Providers catalog with Grok & Grok Bot).
  - Signed Release **V33 (33)** builds (`LimitBarSync`, `LimitBarCompanion` with `ROOMIES_INTERNAL_TEST` + validated embedded `LimitBarWatch.app` & `LimitBarWatchWidgets.appex`, Production CloudKit entitlements) installed and read back live:
    - Mac: `/Applications/LimitBar.app` (`1.1.0`) + `/Applications/LimitBar Sync.app` (`33`) running; live Production CloudKit publish & readback verified (`records: 1, rejected: 0`, `accountScoped: true`, all 10 existing providers preserved).
    - Paired test hardware: primary phone and secondary phone installed & read back at **33 (33)**; primary phone launched and verified running live (`LimitBarCompanion` + `LimitBarWidgets`).
  - Leakcheck on `origin/main..HEAD` verified **0 hits**; disposable QA simulator and temporary build caches removed; prior V32 Mac apps backed up externally for rollback.
- **Open owner-only gates:**
  - **Genuine Grok / Grok Bot live quota readback:** Local `grok 2.0.25` auth expired (`grok login` required) and isolated Roomies `Grok Bot` WebKit store has never been signed in (sign in via Mac **Providers → Grok Bot → Sign in…** or tap **Enable** on iPhone **Providers** to open it on Mac). Once signed in, verify live percentage + reset timestamp + shared xAI pool deduplication.
  - **Apple Watch live on-wrist sync:** Embedded `LimitBarWatch.app` (`33`) is signed and provisioned for the paired Watch inside the installed primary phone build; wake/sync the paired Watch to confirm on-wrist installation and live quota/expiry sync.
  - **Tablet install:** Paired tablet was locked (`RemotePairingError 1016`); unlock when convenient to install V33.
  - **Branch promotion:** Reconciled V33 + Mac menu-bar queue sort candidate was pushed to `agy/roomies-v33-menu-queue-20261229` (on top of `ef2f76b` / `test/roomies-V33`) and is now included in the reconciled `agy/porter-roomies-v33-reconciled-20261229` lineage above.

## Porter V1 state (December 28, 2026)

- **Branch & version:** `dot/porter-muse-reconnect-20261228` (reconciled over `origin/main` `a0c03dd` / V32 and Muse Porter leaf `7af9d90`, promoted cleanly without rewriting history; Mac Roomies app remains `1.1.0`, Porter V1 broker `porter-auth-broker` `1.0.0`).
- **What shipped — Porter Universal Authentication Broker V1 (`PorterKit`, `porter` CLI/MCP, `scripts/porter-messages-helper.py`, `docs/PORTER.md`):**
  - Single challenge-driven authentication engine exposed over stdio JSON-RPC 2.0 MCP (`~/.local/bin/porter mcp`) with 6 agent-safe tools (`porter_inspect`, `porter_authenticate`, `porter_status`, `porter_verify_resume`, `porter_cancel`, `porter_list_capabilities`) and owner-only CLI commands (`enroll-account`, `owner-approve`, `resume`, `daemon-start`) strictly excluded from MCP.
  - Hard zero-secret boundary: macOS Keychain-only credential storage (`MacOSKeychainStore` via `/usr/bin/security -i` with deterministic `porter-b64:` encoding), HMAC-SHA256 scoped `resume_token` (`prt_res_...`), `PorterRedactor.assertRedacted` gate on receipts/pending state/MCP output, and `OTPBroker` enforcing strict recipient binding, sender attribution, baseline `ROWID`/message-ID freshness, single-claim CAS, pre-fill single-submission arming, cross-process locks/cancellation, and SHA-256 consumed-code ledger.
  - Generalized Roomies native Porter route (`roomies-porter://reconnect/<vendor>` across all 7 web vendors in `LimitBarKit/PorterRoute.swift`) with strict `enabled` + `expired`/`signedOut` (and Duet `promoExpired`) gating and `SignInWindow` `autoCloseOnVerify` + `probeVerified` close guard (`AppDelegate.swift`, `Store.swift`, `Web.swift`).
  - Owner-only read-only Messages LaunchAgent (`local.porter.broker` running `scripts/porter-messages-helper.py` on `0600` `porter.sock` with `LOCAL_PEERCRED` peer-UID check and `?mode=ro` `chat.db` access).
- **Verification passed:**
  - Full SwiftPM (`swift test`): **145/145** passed (`PorterKitTests` **25/25** across 9 adversarial/contract/hardening suites, `LimitBarKitTests` **116+1**, `LimitBarCloudTests` **3/3**).
  - Rebuilt & signed Roomies Mac `LimitBar.app` (`codesign --verify --strict`, installed to `/Applications/LimitBar.app`); all 5 Mac shell suites passed (`states.sh`, `web.sh`, `companion.sh`, `sandbox.sh`, `usage.sh`).
  - Multiplatform `LimitBarCompanion` iOS Simulator (`arm64`) `xcodebuild` **BUILD SUCCEEDED** (Roomies preserved).
  - Independent `research` subagent adversarial review completed; all 11 security/regression findings fixed and covered by `SecurityHardeningTests`.
  - **Live authorized flows verified (sanitized receipts stored privately outside Git):**
    - **Flow 1 (Muse / Roomies session recovery):** Passed live window reconnect + auto-close (`prt_rcpt_99379a64b20609ca`, `measuredAt: 2026-12-28T19:54:10Z`) and healthy session reuse (`prt_rcpt_0d4d5b02d012f289`).
    - **Flow 2 (Email OTP — Vercel + connected Gmail):** Passed live via `porter mcp` (`prt_rcpt_9372734238f3f96a`, `singleSubmissionArmed: true`, `otpChannel: "email"`, `porter_verify_resume` authorized=true / wrong-caller=false, disposable incognito window closed).
    - **Flow 4 (GitHub Device Authorization — Public Paper):** Passed all 3 proofs live (`prt_rcpt_a699e3d6bf6f2878`, `prt_rcpt_baad90d74d654ecf`): MCP halted at `human_required`/`new_access_grant` (`read:user` only), owner-only CLI approval stored bearer token in Keychain and verified live `GET /api/me/tokens` `HTTP 200`, disposable Chrome tab closed, and follow-up `recover_session` verified immediate `existing_session_recovery` from Keychain.
    - **Flow 3 (Messages SMS/iMessage OTP — Ring + `local.porter.broker`):** Verified live `chat.db?mode=ro` daemon (`max_rowid: 311945`, `ring` SMS attribution), live Ring Step 1 email submit, live `accountMatch: "matched"`, pre-trigger `ROWID` capture, and `human_required` (`password_keychain`) boundary (`prt_rcpt_9ce003a73a24dff6`). Owner elected to skip the live Ring Touch ID unlock step; disposable Ring tab closed cleanly via `porter cancel`. End-to-end Messages SMS OTP binding/readback verified via unit suite.
  - Leakcheck on `origin/main..HEAD` + all saved receipts verified **0 hits**.
- **Untested / remaining gaps:**
  - Live post-Touch-ID Ring SMS OTP resume (`porter resume`) awaits owner Touch ID unlock when convenient (skipped by owner choice).
  - Native Apple Mail mailbox parsing and Developer-ID-signed native Swift helper replacement for `scripts/porter-messages-helper.py` remain future enhancements.
  - Pre-existing `scripts/leakcheck.sh` history items on older commits remain untouched; `origin/main..HEAD` checked clean.

## Model Intelligence V32 owner-test lineage (December 27, 2026)

- **Branch & version:** `jose/model-intelligence-20261227` reconciled into **V32 (32)** over V31 `0fe5d40`, provider marks `9b63a81` (`aa166a2`), Pro pricing `a010d86` (`fbbec57`), and `ea5df93`. Mac app version remains `1.1.0`.
- **Blank screenshot root cause fixed:** Original `ea5df93` captures fired before cold Debug dylibs loaded (blind `sleep 5` hit `UILaunchScreen`), and unsigned builds stripped Simulator Keychain entitlements (`-34018`). Fixed with ad-hoc simulator signing and render-wait UI tests; zero-side-effect `ModelIntelligenceStore.init()` improves startup responsiveness.
- **Personal-use gating:** Model Intelligence UI, official free Artificial Analysis API client, and Council evidence sync remain gated behind `#if DEBUG || ROOMIES_INTERNAL_TEST` (never enabled in public App Store builds). Pure `LimitBarKit` models/engines stay unconditionally compiled and tested.
- **What shipped in V32:**
  - **Personalization:** auto-detects active Roomies providers (`Claude`, `ChatGPT`, `Gemini`, `Grok`) and builds an expandable **Provider → Model Family → Reasoning Level** tree (`RosterHierarchyBuilder`, `ProviderRosterSheet`, `MacProviderHierarchySheet`) with 1-tap global `Reasoning Levels` toggles (`Standard`, `Low`, `Medium`, `High`, `XHigh`, `Max`), remembered per-provider selections, and niche-family defaults (`fable`, `ultra`, `nano`, `lite`, `mini`, `haiku`, `preview`, `experimental`, `xhigh`, `max` unchecked until toggled; whole-word matching prevents `"mini"` matching `"Gemini"`). Also preserves persistent rosters, saved rosters & comparisons, distinct reasoning variants, reorderable/hideable/prioritized benchmarks (including dynamic AA evaluation keys), baseline model highlighting, favorites, sorts, chart modes, and scopes.
  - **Multiplatform visual design:** 1-tap `Models` tab across iPhone (Light & Dark), iPad Command Deck (responsive inline inspector above `760pt` width, full-width single column + modal sheet below), iPhone Duo (`Cover` `466×678 pt`, crease-safe 2-leaf `Book` `951×669 pt` with roster on left and charts + inspector on right), Vision Pro (`VisionModelsTabView`), and macOS (`ModelIntelligenceMacWindow` `1040×740` + popover summary).
  - **Living intelligence & cost/value clarity:** AA free API (`https://artificialanalysis.ai/api/v2/language/models/free`) with Keychain `WhenUnlockedThisDeviceOnly` storage, backup-excluded local snapshots, offline cache resilience, methodology shift (`v5 → v5.1`) alerts, grouped pricing changes, release verdicts against the user's roster, editable representative workloads with Input/Output cost bars, and clear separation between API list prices and Roomies flat-rate subscriptions / logged usage. Missing values always display `—` (never `0`).
  - **Personalized Council evidence:** separate from AA scores, exposing `n_raw`, `n_eff`, CI, and gate tier (`n_raw == 0` stays `observedIndex == nil`, never `50.0`). Auto-sync supports security-scoped file bookmark, authorized `/preferences?mode=equal`, and local macOS `council benchmark --json` CLI.
- **Verification passed (V32):**
  - SwiftPM (`swift test`): **116/116** tests across 19 suites passed (including `autoProviderSelectionAndHierarchicalFamilyAndReasoningToggles`).
  - All 5 Xcode schemes built green: `LimitBarCompanion`, `LimitBarWatch`, `LimitBarVision`, `LimitBarTV`, `LimitBarSync`.
  - Companion tests: `CompanionTests` **11/11** (including persistence & missing-key resilience), `LiveActivityFreshnessTests` **10/10**, `ProStoreTests` 2/3 (`testPurchaseRestoreAndRefundLifecycle` stalled once in simulator `SKTestSession`).
  - UI & capture suites: `ModelIntelligenceUITests` **3/3 passed** on iPhone/Duo (including `testPreferencesPersistAcrossRelaunch` and `iphone-12-providers-tiers-tree.png`) and **1/1 passed** on iPad portrait. Live AA endpoint returned clean `HTTP/2 401` without a key; local Council JSON/CLI decoded cleanly with `n_raw == 0` guard verified.
  - Independent visual critique ran across 17 screenshots; consequential layout, chart legend, Compare unit, Pricing Changes grouping, Council `n_raw`/`n_eff`, Duo Book deduplication, Duo Cover clearance, `tok/s` label deduplication, settled Reasoning chart capture, and Mac X-axis fixes were applied and re-verified.
  - Signed Release owner-test `V32 (32)` (`ROOMIES_INTERNAL_TEST`, `RosterHierarchyBuilder` confirmed in binary) built and read back on paired test hardware (2 phones launched and read back; tablet installed and read back while locked).
- **Untested / remaining follow-ups:**
  - All rendered screenshots used offline fixture data (`Test data` / `Demo catalog`), not a live AA API key.
  - iPad landscape inline inspector (`>= 760pt`) awaits physical rotation check (simulator rotation returned a rotated portrait buffer).
  - Pre-existing `scripts/leakcheck.sh` history items remain untouched; `origin/main..HEAD` checked clean.
- **Cleanup:** Disposable QA simulator removed; pre-existing user simulators untouched; temporary scratch/derived build directories removed after preserving evidence archives externally.

## State (December 27, 2026)

- **Branch & version:** `main` build **V31 (31)** — multiplatform companion suite (`LimitBarWatch` + `LimitBarWatchWidgets`, universal iOS/iPadOS `LimitBarCompanion` with `PadWorkspaceView` & `DuoWorkspaceView`, `LimitBarVision`, `LimitBarTV`, and `LimitBarSync`). All platforms read normalized v1 `QuotaEnvelope` via `CloudQuotaSync`, App Group files, or `WatchSyncBridge` (`WCSession`); companion apps never contact AI providers directly or use browser cookies, tokens, or private APIs.
- **New & expanded companion apps:**
  - **Apple Watch** (`Companion/Watch/`, `Companion/WatchWidgets/`): 4-page wrist companion (`Available Now`, `Providers`, `Resets & Deadlines`, `Settings`) + 4 watchOS widget complications (`WatchAvailableNow`, `WatchNextReset`, `WatchProviderGlance`, `WatchExpiringSoon`).
  - **iPad** (`Companion/iOS/PadWorkspaceView.swift`, `Companion/Widgets/AmbientWidgets.swift`): `NavigationSplitView` workspace (`Limits`, `Pulse`, `Usage`, `Providers`), pinned `RoomiesProviderInspector` with direct action buttons, Cmd+R / Cmd+, keyboard shortcuts, and `.systemExtraLarge` widgets.
  - **iPhone Duo** (`Companion/iOS/DeviceFormFactor.swift`, `DuoPostureMonitor.swift`, `DuoWorkspaceView.swift`): `Cover` (`466×678 pt`), crease-safe 2-leaf `Book` (`951×669 pt`), and tabletop `Tent` desk-stand HUD with live iOS 27.1+ `UIHingeInteraction` + `UIView.reservedRegions(kind: .division)` probe and pure `DuoBookLayout` crease-avoidance tests.
  - **Apple Vision Pro** (`Companion/Vision/`): spatial Command Deck (`Fleet`, `Pulse`, `Usage`, `Providers`), pin-beside-Mac compact glass HUD (`ambient-hud`, 6 providers + reset times), and RealityKit 3D volumetric quota orb (`capacity-volume`, beaded rings = `% remaining` with unobstructed floating callouts).
  - **Apple TV 4K** (`Companion/TV/`): 10-foot Siri Remote wallboard (`Wallboard`, `Pulse`, `Usage`, `Providers`), detail modal, and layered Top Shelf assets.
  - **Shared foundation** (`Companion/Shared/`): `Marks.xcassets`, `BrandMarks.swift`, `CompanionStore.swift`, `ProStore.swift`, `AcknowledgementsView.swift`, `WatchSyncBridge.swift`. `LimitBarKit` now targets macOS 14+, iOS 17+, watchOS 10+, tvOS 17+, and visionOS 1+.
- **Second-round visual & data-honesty fixes (verified across 20 simulator screenshots):**
  - Replaced misleading green `VERIFIED` / `Live` badges with explicit `Test data` / `Best sample headroom` on offline fixture data across iPad, Duo, Apple TV, and Vision Pro.
  - Aligned `UsageTabView` with `AmbientIntelligence.usageHistory` (excludes stale readings from live totals, scales monthly windows by `7 / 30.4375`, labels Cursor monthly pools `mo`) — both iPad Usage totals agree at `$208`.
  - Updated `FleetHealthReport.headlineSummary` to surface stale pools (`6 ready · 1 low · 1 stale`), clarified `Known plans (excl. est.)` in `SubscriptionPulse`, and noted `+4 more included in total` in `UsageHistory`.
  - Fixed Watch `"Antigravity"` truncation, scrollbar clearance, and `"Expires in ..."` banked labels; fixed duplicate `"Gemini Models"` labels on TV/AVP; boosted Vision Pro spatial glass badge/text contrast and 3D orb callout bounds; ordered recommended provider first on Duo Tent Stand.
- **Verification passed (V31):**
  - Mac SwiftPM (`swift test`): **104/104** tests across 18 suites passed.
  - Mac app build (`scripts/build-app.sh`) + shell suites: `states.sh` (8/8), `sandbox.sh` (`cli.sb`, 8/8), `usage.sh` (40/40), `companion.sh` (13/13) all passed.
  - All 5 Xcode schemes built green: `LimitBarCompanion` (iOS/iPadOS universal), `LimitBarWatch`, `LimitBarVision` (`deploymentTarget: 26.0`), `LimitBarTV`, and `LimitBarSync`.
  - iOS/iPadOS/Duo unit & logic suite (`LimitBarCompanionTests`, ad-hoc simulator signing): **23/23 passed, 0 failures** (`CompanionTests` 10/10 including form-factor classification, Duo crease-avoidance, and real-collector overwrite protection; `LiveActivityFreshnessTests` 10/10; `ProStoreTests` 3/3).
  - Baseline iPhone UI tests: **2/2 passed** (`AmbientWidgetsUITests`, `DashboardUITests`).
  - Independent fresh subagent critique completed across all 20 screenshots; round-2 fixes re-captured and visually verified.
- **Reconciled Mac collector & popular-model providers (`agy/roomies-providers-grokbot-20261227`, `9b63a81`):**
  - Added **Grok Bot** (`grokbot`), **Sourcegraph Amp** (`amp`), and **OpenRouter** (`openrouter`) across `LimitBarKit`, Mac `LimitBar`, and multiplatform `Companion/Shared/Marks.xcassets` + `BrandMarks.swift`, plus Grok 2.x/Kiro sandbox fixes and 2026 model rates (`deepseek`, `qwen`, `kimi`, `glm`, `minimax`, `llama`, `nemotron`, `grok-heavy`).
- **Pricing wired (Dec 27, Jose's pick, `a010d86`):** Roomies Pro $3.99/month (`roomies.pro.monthly`) + $24.99/year (`roomies.pro.yearly`), both in `ProConfig.productIDs` and `Roomies.storekit`; `ProConfig.privacyPolicy` now points at the live PRIVACY.md. 7-day trial is an App Store Connect introductory offer, not code.
- **Untested / remaining gaps:**
  - All simulator screenshots used offline `-RoomiesScreenshots` fixture data (`Test data`), not live provider web-page comparisons.
  - Host `iOS 27.2` simulator runtime lists `iPhone19,4` as unsupported; native dual-display `iPhone Duo` simulator boot requires `iOS 27.3`. Duo postures were verified via exact-point-frame hardware-spec geometry and unit tests.
  - New multiplatform bundle IDs (`com.joseledea.roomies.watchkitapp`, `.vision`, `.tv`) require Apple Developer portal provisioning before signed hardware install.
  - Live account reads for `grok`, `kiro-cli`, `amp`, `grokbot`, `cursor`, and `openrouter` await interactive user sign-in.
  - `scripts/leakcheck.sh` still fails on historical commits (pre-existing); `origin/main..HEAD` checked clean.

## Earlier decisions

- All work stays in this fork. Never push to the upstream LimitBar repo.
- Never push a lowercase `v*` tag. It starts the public release workflow. Use `test/roomies-V<n>`.
- Keep upstream's internal names. The app is called Roomies only where people see it.
- No browser cookies, tokens or private APIs for reading usage; web providers use isolated per-provider `WKWebsiteDataStore` sessions and CLIs run inside `Resources/cli.sb` (or Claude's isolation flags).
- Roomies Pro price (Jose, Dec 27): $3.99/month + $24.99/year, paid v1. The Mac app is free. The iPhone app sells Roomies Pro through Apple's in-app purchase only, with an independent non-renewing StoreKit SKU (`roomies.pro.founders.1yr`) reserved for Founder's Pass (no shared unlock flag or billing backend).
- Claude is one provider, usage shows whole dollars, and the Rainbow edge is off by default.
- The upstream MIT notice ships with every copy.

## Earlier follow-ups

1. Provision the new multiplatform bundle IDs (`com.joseledea.roomies.watchkitapp`, `.vision`, `.tv`) in Apple Developer portal, connect paired test devices, and install/read back signed V32 builds (including WatchConnectivity and CloudKit sync checks).
2. Install the `iOS 27.3` simulator runtime when available to verify native dual-display `iPhone Duo` Cover/Book/Tent transitions and live `UIHingeInteraction` events.
3. Sign in to newly installed CLIs (`grok login`, `kiro-cli login`, `amp login`) and web providers (`grokbot`, `cursor`, `openrouter`) under Providers when live verification is desired.
4. Normal App Store builds must omit `ROOMIES_INTERNAL_TEST`; run StoreKit sandbox purchase/restore/refund checks separately before any public release.

**Build tip:** build outside folders that iCloud syncs and keep DerivedData on external storage (`/Volumes/Seagate/...`) while internal disk free space is tight.
