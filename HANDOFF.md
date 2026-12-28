# Roomies handoff

Read `AGENTS.md`, then this page. Update State, Decisions and Next before ending a session. This repo is public, so keep private details out of this file.

## Model Intelligence owner-test branch (December 27, 2026)

- `jose/model-intelligence-20261227`, base canonical V31 `0fe5d40`; feature source `d04d8d4` (core `73a501e`). No pricing or bundle-identity shipping changes touched.
- Internal/Debug-only Models tab on iPhone, iPad and Duo: free paginated AA catalog, private device Keychain, local named rosters/watchlist/comparisons, exact stable IDs, release comparisons, explicit Council JSON identity links, missing values preserved. Real AA data and credentials must never enter Git or commercial releases.
- Final core suite: 107/107 tests passed; final arm64 iOS simulator build succeeded. Source-only independent critique completed and refinements applied. Simulator runtime capture not confirmed; live AA key, physical signed owner build, and real Council scores remain unverified. Do not install over a newer signed build until reconciled.
- Next: verify final build, inspect setup/catalog on dedicated simulator, then owner-test with free key and private Council export. No paid plan or API calls required for build.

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

## Decisions

- All work stays in this fork. Never push to the upstream LimitBar repo.
- Never push a lowercase `v*` tag. It starts the public release workflow. Use `test/roomies-V<n>`.
- Keep upstream's internal names. The app is called Roomies only where people see it.
- No browser cookies, tokens or private APIs for reading usage; web providers use isolated per-provider `WKWebsiteDataStore` sessions and CLIs run inside `Resources/cli.sb` (or Claude's isolation flags).
- Roomies Pro price (Jose, Dec 27): $3.99/month + $24.99/year, paid v1. The Mac app is free. The iPhone app sells Roomies Pro through Apple's in-app purchase only, with an independent non-renewing StoreKit SKU (`roomies.pro.founders.1yr`) reserved for Founder's Pass (no shared unlock flag or billing backend).
- Claude is one provider, usage shows whole dollars, and the Rainbow edge is off by default.
- The upstream MIT notice ships with every copy.

## Next

1. Provision the new multiplatform bundle IDs (`com.joseledea.roomies.watchkitapp`, `.vision`, `.tv`) in Apple Developer portal, connect paired test devices, and install/read back signed V32 builds (including WatchConnectivity and CloudKit sync checks).
2. Install the `iOS 27.3` simulator runtime when available to verify native dual-display `iPhone Duo` Cover/Book/Tent transitions and live `UIHingeInteraction` events.
3. Sign in to newly installed CLIs (`grok login`, `kiro-cli login`, `amp login`) and web providers (`grokbot`, `cursor`, `openrouter`) under Providers when live verification is desired.
4. Normal App Store builds must omit `ROOMIES_INTERNAL_TEST`; run StoreKit sandbox purchase/restore/refund checks separately before any public release.

**Build tip:** build outside folders that iCloud syncs and keep DerivedData on external storage (`/Volumes/Seagate/...`) while internal disk free space is tight.
