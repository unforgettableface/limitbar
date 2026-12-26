# Roomies handoff

Read `AGENTS.md`, then this page. Update State, Decisions and Next before ending a session. This repo is public, so keep private details out of this file.

## State (December 26, 2026)

- **Branch & checkpoint:** `agy/roomies-ambient-20261226` (isolated Seagate worktree, branched from `origin/main` `3d0777ae5a84f8fcde4ecabe7ef02f831ae49a67`; not pushed to `main` — private checkpoint ready for review/promotion). Full live-vs-fixture receipt in `docs/ambient-release-receipt-20261226.md`.
- **Provider expansion (Mac + LimitBarKit, v1 backward-compatible):**
  - Added **GitHub Copilot** (`copilot`, sandboxed `gh api /copilot_internal/user` via `Resources/cli.sb` — live-verified on this Mac), **Kiro** (`kiro`, sandboxed `kiro-cli chat --no-interactive "/usage"` — fixture-verified; `kiro-cli` not installed locally so live probe reports `.missing`), and **Cursor** (`cursor`, isolated first-party `WKWebsiteDataStore` on `https://cursor.com/api/usage-summary` — fixture-verified; requires user sign-in under Providers for live check).
  - Preserved all 8 existing providers (`claude`, `gemini`, `codex`, `grok`, `muse`, `devin`, `geminiApp`, `duet`) and existing CloudKit v1 contract (`subscriptionRenewalAt` and `promoExpiresAt` added as optional v1 fields).
- **Ambient Intelligence & Apple Widgets (`LimitBarKit` + `LimitBarWidgets` + `Pulse` tab):**
  - Core widgets: **Available Now**, **Next Reset** (with 3-zone Capacity Clock), **AI Fleet** (with Fleet Health), **Provider Glance** (preserved `LimitBarProviderWidget` kind).
  - Secondary & creative widgets: **Quota Guardian**, **Usage Forecast**, **Subscription Intelligence**, **Usage History**, **Custom Stack** (`AppIntentConfiguration`), **Expiring Soon** (upgraded `LimitBarResetsWidget` kind), **Model Availability**, plus preserved **RoomLiveActivity**.
  - Enforced hard invariants: unknown capacity never zero/unlimited/available; shared pools deduplicated; quota resets vs promo expiries vs renewals distinguished; stale telemetry never implied available or folded into live totals; failed providers isolated; simulator fixtures labeled `Test data` and never represented as live verification.
  - Preserved independent StoreKit non-renewing Founder's Pass SKU (`roomies.pro.founders.1yr`) alongside `roomies.pro.monthly` with zero shared unlock flags or billing backend changes.
- **Verification passed:**
  - Mac SwiftPM: **104/104** tests across 18 suites (`LimitBarKitTests` + `LimitBarCloudTests`).
  - Mac shell suites: `companion.sh` (13/13), `web.sh` (all good), `states.sh` (8/8 including Copilot/Kiro + fault isolation), `sandbox.sh` (8/8), `usage.sh` (40/40).
  - Live Mac `--probe`: `claude` (`ok`), `codex` (`ok`), `copilot` (`ok`), `gemini` (`ok`), `grok` (`missing`), `kiro` (`missing`).
  - `LimitBarSync` macOS Release build: succeeded (unsigned).
  - iOS simulator (`iPhone 18 Pro`, Seagate DerivedData): **19/19** unit tests (`CompanionTests`, `LiveActivityFreshnessTests`, `ProStoreTests` purchase/restore/refund), **5/5** UI test suites (`AmbientWidgetsUITests`, `MinimalSettingsUITests`, `BankedResetUITests`, `DashboardUITests/testControlPillShowsOnScrollThenHides`), plus fresh-review critique and V3 screenshot re-verification.
- **Untested / remaining gaps:**
  - Live `kiro-cli` account read (CLI not installed on this Mac).
  - Live `cursor.com` WebKit session read (requires interactive sign-in under Providers).
  - Physical iPhone device install, production CloudKit background push receipt, and real Home Screen / Lock Screen WidgetKit rendering on hardware (left untouched to preserve installed V27 and production apps).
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

1. Review `agy/roomies-ambient-20261226` and visual evidence, sign in to Cursor (or install `kiro-cli`) if live verification of those two providers is desired, then merge to `main` and run a physical iPhone install / production CloudKit sync verification before tagging `test/roomies-V<n>`.

**Build tip:** build outside folders that iCloud syncs and keep DerivedData on external storage (`/Volumes/Seagate/...`) while internal disk free space is tight.
