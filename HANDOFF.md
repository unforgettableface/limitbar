# Roomies handoff

Read `AGENTS.md`, then this page. Update State, Decisions and Next before ending a session. This repo is public, so keep private details out of this file.

## State (December 28, 2026)

- Roomies Mac 1.1.0, branch `codex/roomies-menu-queue-20261228`, tested implementation `873d22061f89e10bfbd075bcd5b7812b008d4d80` on canonical main `a0c03ddbe1bb1a3f7a4a315c457111e594466e29`.
- The Mac menu bar follows all four saved Limits sort options and takes its providers from the same queue, subject to the existing per-provider **In menu bar** switch. Missing and unknown readings preserve their existing display and sort handling. Claude and Duet still share one card.
- SwiftPM passed 122 tests, including three focused Mac queue tests. The Mac production target built successfully. The same offline Limits fixture rendered identically before and after.
- The isolated Mac test app launched, but macOS returned AX error `-25204` for its panel and status item. A real click, immediate visible reordering and persistence across an actual Mac app restart still need verification.

## Decisions

- Read the existing `limitsSort` preference in both surfaces. Keep provider enablement, the menu-bar visibility switches and their existing defaults keys.
- Keep this handoff on the scoped branch pending the Mac UI check.

## Next

- In a coordinated Mac session, switch among Default order, both reset sorts and Use first with providers whose resets differ. Check the status item immediately after each change. Hide a provider from the menu bar and confirm the remaining icons follow Limits. Quit and reopen, then check the sort and visibility again.

## Previous receipts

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

## Multiplatform state (December 27, 2026)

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

## Previous decisions

- All work stays in this fork. Never push to the upstream LimitBar repo.
- Never push a lowercase `v*` tag. It starts the public release workflow. Use `test/roomies-V<n>`.
- Keep upstream's internal names. The app is called Roomies only where people see it.
- No browser cookies, tokens or private APIs for reading usage; web providers use isolated per-provider `WKWebsiteDataStore` sessions and CLIs run inside `Resources/cli.sb` (or Claude's isolation flags).
- Roomies Pro price (Jose, Dec 27): $3.99/month + $24.99/year, paid v1. The Mac app is free. The iPhone app sells Roomies Pro through Apple's in-app purchase only, with an independent non-renewing StoreKit SKU (`roomies.pro.founders.1yr`) reserved for Founder's Pass (no shared unlock flag or billing backend).
- Claude is one provider, usage shows whole dollars, and the Rainbow edge is off by default.
- The upstream MIT notice ships with every copy.

## Previous follow-ups

1. Provision the new multiplatform bundle IDs (`com.joseledea.roomies.watchkitapp`, `.vision`, `.tv`) in Apple Developer portal, connect paired test devices, and install/read back signed V32 builds (including WatchConnectivity and CloudKit sync checks).
2. Install the `iOS 27.3` simulator runtime when available to verify native dual-display `iPhone Duo` Cover/Book/Tent transitions and live `UIHingeInteraction` events.
3. Sign in to newly installed CLIs (`grok login`, `kiro-cli login`, `amp login`) and web providers (`grokbot`, `cursor`, `openrouter`) under Providers when live verification is desired.
4. Normal App Store builds must omit `ROOMIES_INTERNAL_TEST`; run StoreKit sandbox purchase/restore/refund checks separately before any public release.

**Build tip:** build outside folders that iCloud syncs and keep DerivedData on external storage (`/Volumes/Seagate/...`) while internal disk free space is tight.
