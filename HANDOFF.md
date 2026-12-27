# Roomies handoff

Read `AGENTS.md`, then this page. Update State, Decisions and Next before ending a session. This repo is public, so keep private details out of this file.

## State (December 26, 2026)

- **Branch & version:** `main` reconciliation build **V30 (30)**, merging `agy/roomies-ambient-20261226` (provider expansion + Ambient Intelligence/WidgetKit) and `dot/roomies-pro-access-20261226` (internal owner-test entitlement separation from StoreKit sandbox). Full ambient live-vs-fixture receipt in `docs/ambient-release-receipt-20261226.md`.
- **Provider expansion (Mac + LimitBarKit, v1 backward-compatible):**
  - Added **GitHub Copilot** (`copilot`, sandboxed `gh api /copilot_internal/user` via `Resources/cli.sb` — live-verified on Mac), **Kiro** (`kiro`, sandboxed `kiro-cli chat --no-interactive "/usage"` — fixture-verified; `kiro-cli` not installed locally so live probe reports `.missing`), and **Cursor** (`cursor`, isolated first-party `WKWebsiteDataStore` on `https://cursor.com/api/usage-summary` — fixture-verified; requires user sign-in under Providers for live check).
  - Preserved all 8 existing providers (`claude`, `gemini`, `codex`, `grok`, `muse`, `devin`, `geminiApp`, `duet`) and existing CloudKit v1 contract (`subscriptionRenewalAt` and `promoExpiresAt` added as optional v1 fields).
- **Ambient Intelligence & Apple Widgets (`LimitBarKit` + `LimitBarWidgets` + `Pulse` tab):**
  - Core widgets: **Available Now**, **Next Reset** (with 3-zone Capacity Clock), **AI Fleet** (with Fleet Health), **Provider Glance** (preserved `LimitBarProviderWidget` kind).
  - Secondary & creative widgets: **Quota Guardian**, **Usage Forecast**, **Subscription Intelligence**, **Usage History**, **Custom Stack** (`AppIntentConfiguration`), **Expiring Soon** (upgraded `LimitBarResetsWidget` kind), **Model Availability**, plus preserved **RoomLiveActivity**.
  - Enforced hard invariants: unknown capacity never zero/unlimited/available; shared pools deduplicated; quota resets vs promo expiries vs renewals distinguished; stale telemetry never implied available or folded into live totals; failed providers isolated; simulator fixtures labeled `Test data` and never represented as live verification.
  - Preserved independent StoreKit non-renewing Founder's Pass SKU (`roomies.pro.founders.1yr`) alongside `roomies.pro.monthly` with zero shared unlock flags or billing backend changes.
- **Internal owner-test entitlement separation:**
  - Local owner-test builds explicitly compiled with `ROOMIES_INTERNAL_TEST` unlock unlimited provider selection independently of short-lived StoreKit sandbox transactions; Settings identifies Developer testing.
  - Normal App Store builds omit `ROOMIES_INTERNAL_TEST`; standard StoreKit purchase, restoration, grant, expiry, and refund paths remain unchanged.
- **Verification passed in this reconciliation (V30):**
  - Mac SwiftPM (`swift test`): **104/104** tests across 18 suites passed.
  - Mac app build (`scripts/build-app.sh`) + shell suites: `states.sh` (8/8), `sandbox.sh` (`cli.sb`, 8/8), `usage.sh` (40/40), `companion.sh` (13/13) all passed.
  - iOS simulator (`LimitBarCompanionTests`): **20/20 passed, 0 failures** (`CompanionTests` 7/7 including `testInternalTierIsIndependentOfStoreEntitlement`, `LiveActivityFreshnessTests` 10/10, `ProStoreTests` 3/3 purchase/restore/refund).
  - Signed iOS Release owner-test build (`ROOMIES_INTERNAL_TEST`, `30 (30)` on app and widget extension): `codesign --verify --deep --strict` passed with Production CloudKit entitlements.
- **Mac collector continuation (December 27):** Rebuilt and installed the menu-bar app from exact V30 source `05500794710113d373aa62e1aef6f84affa59280` (strict signature verified, bundle version remains `1.1.0`); preserved the prior signed app and compatibility symlink. Confirmed the replacement stays running, emits a v1 collector envelope with Copilot and Kiro identities, and the unchanged signed V25 MacSync published the updated envelope successfully. Live Copilot read passed; Kiro CLI remains missing. The iPhone owner test readback is V30 (30). A synthetic roundtrip using the exact V25 and V30 codecs then proved V25 drops the two new optional dates and V30 preserves them. Built and safely installed signed MacSync V30 (30) from the same V30 source, retaining identical signed entitlements and existing Production cloud container, LaunchAgent, data and rollback bundle. Its isolated diagnostic accepted all three synthetic provider identities, and the replacement subsequently published the real collector envelope with the new provider identities. No synthetic records were published. Optional-date live phone readback remains pending.
- **Mac collector & popular-model provider expansion (December 27, branch `agy/roomies-providers-grokbot-20261227`):**
  - Installed local testing CLIs on the Mac: `grok-build` (`grok` v2.0.25), `kiro-cli` (v3.14.0), `cursor-cli` (`cursor-agent` v2026.12.23), `opencode` (v2.5.1), and Sourcegraph `@sourcegraph/amp` (`amp` native arm64).
  - Added three new providers across `LimitBarKit`, Mac `LimitBar`, and iOS Companion/Widgets (all v1 contract backward-compatible):
    - **Grok Bot** (`grokbot`, isolated first-party `WKWebsiteDataStore` on `https://grok.com` with `GrokBotUsageParser` separating weekly usage %, `sandTrialCredits` promotional expiry, `spendLimitUsage` subscription renewal, banked free resets, and pooled enterprise guard).
    - **Sourcegraph Amp** (`amp`, sandboxed `amp usage` inside `Resources/cli.sb` with `XDG_CACHE_HOME`/`XDG_CONFIG_HOME` in private temp and `PATH=/nonexistent`; live-verified `signedOut` inside sandbox).
    - **OpenRouter** (`openrouter`, isolated first-party `WKWebsiteDataStore` on `https://openrouter.ai/api/v1/credits` for multi-model prepaid credits across DeepSeek, Qwen, Kimi, GLM, Llama, and more; zero-credit rejection enforced).
  - Upgraded **Grok Build** (`Fetch.grok()`) to try native `grok usage --json` inside `cli.sb` first before ACP fallback (live-verified `signedOut` instead of `.failed`), and fixed macOS **Kiro** (`Fetch.kiro()`) sandbox paths (`~/Library/Application Support/kiro-cli` + `~/.kiro` + Keychain helper) with `kiro-cli whoami` precheck (live-verified `signedOut`).
  - Expanded `UsageCost` pricing table with 2026 popular model rates (`deepseek` R1/V3/V4, `qwen`, `kimi`/`moonshot`, `glm`/`zhipu`, `minimax`/`mimo`, `llama`, `nemotron`, `grok-heavy`) and plan valuations for Grok/Grok Bot and Amp.
  - Verification passed: SwiftPM `swift test` **108/108** tests across 18 suites; Mac shell suites (`web.sh` with new `grokbot` + `openrouter` fixtures, `states.sh` with `amp`, `companion.sh`, `sandbox.sh`, `usage.sh`) all passed; XcodeGen + `xcodebuild` succeeded for both `LimitBarSync` (macOS Release) and `LimitBarCompanion` + `LimitBarWidgets` (iOS Simulator Debug).
  - Live `--probe` verified: `claude=ok`, `codex=ok`, `copilot=ok`, `gemini=ok` (Antigravity), `grok=signedOut`, `kiro=signedOut`, `amp=signedOut`. Note: standalone `gemini` CLI returned `IneligibleTierError` for individual accounts (Roomies already tracks Antigravity live).
  - Safely installed updated `LimitBar.app` (ad-hoc signed, verified strict signature, rollback backup saved, compatibility symlink and signed V30 `LimitBar Sync.app` preserved).
- **Untested / remaining gaps:**
  - Live account reads for `grok`, `kiro-cli`, `amp`, `grokbot`, `cursor`, and `openrouter` await interactive user sign-in (`grok login`, `kiro-cli login`, `amp login`, plus Providers -> Sign in for Grok Bot, Cursor, and OpenRouter).
  - StoreKit sandbox purchase/restore/refund live verification and genuine App Store billing remain separate manual checks.
  - Production CloudKit background push receipt and real Home Screen / Lock Screen WidgetKit rendering on hardware require manual observation.
  - `scripts/leakcheck.sh` still fails on historical commits (pre-existing).

## Decisions

- All work stays in this fork. Never push to the upstream LimitBar repo.
- Never push a lowercase `v*` tag. It starts the public release workflow. Use `test/roomies-V<n>`.
- Keep upstream's internal names. The app is called Roomies only where people see it.
- No browser cookies, tokens or private APIs for reading usage; web providers use isolated per-provider `WKWebsiteDataStore` sessions and CLIs run inside `Resources/cli.sb` (or Claude's isolation flags).
- The Mac app is free. The iPhone app sells Roomies Pro through Apple's in-app purchase only, with an independent non-renewing StoreKit SKU (`roomies.pro.founders.1yr`) reserved for Founder's Pass (no shared unlock flag or billing backend).
- Claude is one provider, usage shows whole dollars, and the Rainbow edge is off by default.
- The upstream MIT notice ships with every copy.

## Next

1. Sign in to the newly installed CLIs (`grok login`, `kiro-cli login`, `amp login`) and toggle Grok on under Roomies → Providers, plus sign in to Grok Bot, Cursor, and OpenRouter under Providers for live verification.
2. Verify real provider data, optional renewal/promotion dates, and widget rendering on the V30 owner test iPhone once a signed-in provider supplies them.
3. Normal App Store builds must omit `ROOMIES_INTERNAL_TEST`; run StoreKit sandbox purchase/restore/refund checks separately before any public release.

**Build tip:** build outside folders that iCloud syncs and keep DerivedData on external storage (`/Volumes/Seagate/...`) while internal disk free space is tight.
