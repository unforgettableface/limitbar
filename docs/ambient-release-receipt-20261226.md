# Roomies — Provider Expansion & Ambient Intelligence Receipt (2026-12-26)

- **Base commit:** `3d0777ae5a84f8fcde4ecabe7ef02f831ae49a67` (`origin/main`)
- **Working branch:** `agy/roomies-ambient-20261226` (private checkpoint; working apps and installed V27 preserved)
- **Contract version:** `limitbar.quota` v1 (strictly backward-compatible; optional `subscriptionRenewalAt` and `promoExpiresAt` fields added)

## 1. Provider Expansion Matrix (Live vs Fixture Boundary)

| Provider | Source & Security Boundary | Local Mac Live Status | Verification Receipt |
|---|---|---|---|
| **GitHub Copilot** (`copilot`) | Official `gh` CLI (`gh api /copilot_internal/user`) inside `Resources/cli.sb` Seatbelt sandbox (`STATE=~/.config/gh`, `/usr/bin/security` keychain helper; Roomies never reads tokens) | **Live-verified** (`ok`, plan detected, Chat & Completions monthly windows + reset date; `has_quota: false` / `entitlement: 0` `premium_interactions` cleanly excluded) | **Live + Fixture** (`LimitBar --probe`, `ProviderParserTests`, `tests/states.sh`) |
| **Kiro** (`kiro`) | `kiro-cli chat --no-interactive "/usage"` inside `Resources/cli.sb` Seatbelt sandbox (`STATE=~/.kiro`) | **Blocked locally** (`missing` — `kiro-cli` is not installed on this Mac) | **Fixture + Fault-Isolation Verified** (`ProviderParserTests`, `tests/states.sh`) |
| **Cursor** (`cursor`) | Isolated per-provider `WKWebsiteDataStore` on `https://cursor.com/api/usage-summary` (first-party origin only; zero browser cookie or desktop DB extraction) | **Blocked locally** (requires interactive user sign-in under Providers) | **Fixture Verified** (`ProviderParserTests`, `CursorUsageParser`, `Web.swift`) |
| **Existing 8 providers** (`claude`, `gemini`, `codex`, `grok`, `muse`, `devin`, `geminiApp`, `duet`) | Preserved intact | `claude`, `codex`, `gemini` live `ok`; `grok` `missing`; web cache preserved | **Live + Regression Verified** |

## 2. Hard Invariants Verified

1. **Unknown capacity is never zero, unlimited, or available:** Enforced in `CopilotUsageParser` (`has_quota == false` / `entitlement <= 0` excluded), `KiroUsageParser`, `CursorUsageParser`, and `AmbientIntelligence.evaluatePools` (`PoolCapacityState.unknownUnavailable`, excluded from `FleetHealthReport.verifiedAverageRemainingPercent`).
2. **Shared quota pools are never double-counted:** `AmbientIntelligence.deduplicatedReadings` folds `ClaudeDuetMerge` and `sharedWith` pools once across Available Now, AI Fleet, Quota Guardian, Usage Forecast, Subscription Intelligence, and Usage History.
3. **Subscription renewals, quota resets, and promo expiries are distinct:** Explicit `LifecycleEventKind` (`.quotaReset`, `.promoCreditExpiry`, `.subscriptionRenewal`), distinct `QuotaFormat.reset` wording (`"Expires in …"` for expiring bonus/promo credits vs `"Resets in …"`), and deduplicated promo keys.
4. **Stale telemetry never implies guaranteed availability:** Aging, stale, carried-over, silent-Mac, and clock-skewed readings classify as `.staleUnverified`, are excluded from `AvailableNowReport.recommended`, and are excluded from `UsageHistoryReport` live USD totals.
5. **Fault isolation:** Verified in `tests/states.sh` (broken `kiro-cli` returning exit 2 + garbage never affects `copilot` or other providers).
6. **Simulator fixtures never represented as live verification:** `AmbientPulseView` and `AvailableNowSurface` / `AIFleetSurface` explicitly render `Test data` / `Sample data` badges and disclosure banners on fixture/sample data.
7. **Independent Founder's Pass & Sync preserved:** `ProConfig.foundersPassID = "roomies.pro.founders.1yr"` stays strictly StoreKit-only and independent of auto-renewable `ProConfig.productIDs` (`ProStoreTests` 3/3 pass); `LimitBarSync` builds cleanly in Release.

## 3. Widget Suite Delivered

- **Core (4):** `AvailableNowWidget`, `NextResetWidget` (with 3-zone Capacity Clock), `AIFleetWidget` (with Fleet Health), `ProviderWidget` ("Provider Glance", preserving `LimitBarProviderWidget` kind).
- **Secondary & Creative (7 + Live Activity):** `QuotaGuardianWidget`, `UsageForecastWidget`, `SubscriptionPulseWidget`, `UsageHistoryWidget`, `CustomStackWidget` (`AppIntentConfiguration`), `ResetsWidget` ("Expiring Soon", preserving `LimitBarResetsWidget` kind), `ModelAvailabilityWidget`, and preserved `RoomLiveActivity`.

## 4. Test Summary

- **Mac SwiftPM:** 104/104 tests passed across 18 suites (`LimitBarKitTests`, `LimitBarCloudTests`).
- **Mac shell suites:** `companion.sh` (13/13), `web.sh` (all good), `states.sh` (8/8), `sandbox.sh` (8/8), `usage.sh` (40/40).
- **Mac Sync Release build:** `LimitBarSync` Release build succeeded (`CODE_SIGNING_ALLOWED=NO`).
- **iOS Simulator (`iPhone 18 Pro`):** 19/19 unit & StoreKit tests (`CompanionTests`, `LiveActivityFreshnessTests`, `ProStoreTests`), 5/5 UI test suites (`AmbientWidgetsUITests`, `MinimalSettingsUITests`, `BankedResetUITests`, `DashboardUITests/testControlPillShowsOnScrollThenHides`).
- **Fresh review:** Completed independent subagent critique on V2 screenshots and fixed all 8 reported defects; re-verified on V3 screenshots.
