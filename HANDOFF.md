# Roomies handoff

Read `AGENTS.md`, then this page. Update State, Decisions and Next before ending a session. This repo is public, so keep private details out of this file.

## State (December 29, 2026)

- **Candidate:** `codex/roomies-accounts-charts-20261229` on Roomies main `351494f54a33eaebb245374c9e4f7bfb530c56ae`, which includes Porter and AGY's existing provider commit `9b63a81`. Tested source `fd815114322c012b1c6629a9b7ed40c4c85d3d2f` (Mac app 1.1.0).
- **Accounts:** Original account and WebKit preference keys are preserved. Web providers can add and switch isolated login slots and remove a single slot. Quota cache, polling and backoff, settings, tracking and alerts use account keys. Explicit billing-pool membership is separate from logins. The v1 CloudKit record carries an optional account extension and the legacy projection.
- **Models:** iPhone Frontier, Speed, Reasoning and Benchmarks use separate saved X/Y ranges, pinch, pan, reset, and tap details. The roster, metric sources and missing-data behavior are preserved.
- **Verification:** 155 Swift tests passed, including isolated persistent WebKit cookies, legacy migration, two collector accounts, CloudKit record round-trip and chart range math. Mac ad-hoc signing and all five fixture shell suites passed. The iPhone 17 Pro simulator passed the chart captures, independent X/Y range controls, tap selection, pinch, reset and range restoration. The chart captures use offline fixture data.
- **Open gates:** AGY owns the in-flight Grok, Watch and refill branch. Physical iPhone/Watch acceptance and live private CloudKit sync require the reconciled, signed collector, helper and companion. No physical candidate was installed from this branch.

## Decisions

- An original login keeps its existing keys and WebKit UUID. Every added web login gets its own persistent store. CLI providers stay bound to their existing profile until the underlying adapter supports explicit profiles.
- Pool membership must be declared with a common opaque UUID. A shared pool gets one presentation entry while its logins, health, and alert preferences retain their own identity. The existing Claude Duet promotional-credit behavior stays with the original Claude account.
- The original Porter reconnect URL still refers to the original slot. Native account reauthentication takes an explicit account ID. Live authentication and device work follow AGY's ownership.
- The account extension stays within the current private CloudKit quota record type. Update the Mac collector, sync helper and companion together for account sync.

## Next

1. Reconcile with `agy/roomies-grok-watch-refill-20261229` after AGY publishes its tested checkpoint. Preserve account scope at remote enable/reconnect entry points, use a proven pool UUID for any shared Grok entitlement, and carry forward existing reset-alert preferences.
2. Build the reconciled candidate and rerun account, Porter, refill, charts and CloudKit tests. AGY then owns signed install/readback and the on-device checks for two independent accounts, a shared pool, refill alerts and chart legibility.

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
