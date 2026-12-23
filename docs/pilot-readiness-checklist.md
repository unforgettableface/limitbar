# Roomies Paid-Pilot Readiness Checklist (V24 Checkpoint)

Read-only production audit, sync reliability contract, StoreKit local triage, and the minimal live iCloud / TestFlight acceptance sequence. **No production CloudKit, TestFlight, App Store Connect, billing, or live device state was modified during this pass.**

---

## 1. Build Receipt Reconciliation (Physical iPhone vs Canonical `main`)

| Artifact / Device | Observed State | Notes |
| --- | --- | --- |
| Canonical `main` | `f2dc9fe4` (Roomies V23, tag `test/roomies-V23`) | Baseline for this isolated reliability branch (`agy/roomies-v24-pilot-reliability`). |
| Live Mac apps | `LimitBar.app` (V23) + `LimitBar Sync.app` (`Debug` / `Development` CloudKit) | Left untouched throughout this pass. |
| Physical iPhone (V23 install receipt) | V23 iOS (`Version 23`, `Build 23`, `Development` CloudKit) was previously installed from `f2dc9fe4` | Superseded afterwards by a separate V15 Pro Xcode run. |
| Physical iPhone (direct post-V15 inventory) | **`Build 15`** | **Do not assume V23 is still on the phone** and do not silently overwrite it; coordinate before installing onto the physical iPhone. |

---

## 2. Development vs Production Entitlements & CloudKit Audit

### Build Configuration & Entitlements Matrix (`Companion/Config/Base.xcconfig`)

| Setting / Entitlement | `Debug` (Local Dev) | `Release` (TestFlight / Pilot / App Store) | Targets |
| --- | --- | --- | --- |
| `LB_CK_ENV` (`com.apple.developer.icloud-container-environment`) | `Development` | `Production` | `LimitBarCompanion`, `LimitBarSync` |
| `LB_APS_ENV` (`aps-environment` iOS / `com.apple.developer.aps-environment` macOS) | `development` | `production` | `LimitBarCompanion`, `LimitBarSync` |
| `LBCloudEnvironment` (`Info.plist`) | `Development` | `Production` | `LimitBarCompanion`, `LimitBarWidgets`, `LimitBarSync` |
| `LB_CLOUD_CONTAINER` (`com.apple.developer.icloud-container-identifiers`) | `iCloud.com.joseledea.roomies` | `iCloud.com.joseledea.roomies` | `LimitBarCompanion`, `LimitBarSync` |
| `LB_APP_GROUP` (`com.apple.security.application-groups`) | `group.com.joseledea.roomies` | `group.com.joseledea.roomies` | `LimitBarCompanion`, `LimitBarWidgets` |
| `com.apple.developer.icloud-services` | `[CloudKit]` | `[CloudKit]` | `LimitBarCompanion`, `LimitBarSync` |
| `CADisableMinimumFrameDurationOnPhone` (`Info.plist`) | `true` | `true` | `LimitBarCompanion` |
| `MARKETING_VERSION` / `CURRENT_PROJECT_VERSION` | `24` | `24` | `LimitBarCompanion`, `LimitBarWidgets`, `LimitBarSync` |

> **Critical Environment-Split Risk:** A `Debug` Mac `LimitBar Sync.app` publishes to CloudKit **`Development`**, while a TestFlight (`Release`) iPhone app reads CloudKit **`Production`**. Running mixed configurations produces an empty Production zone (`zoneNotFound`, `0` records) even when the Mac collector is healthy. For any TestFlight or Production pilot, **both** Mac `LimitBarSync` and iOS `LimitBarCompanion` must be `Release` (`Production` CloudKit) builds.

### CloudKit Private Database Schema Audit (`Sources/LimitBarCloud/CloudQuotaRecord.swift`)

- **Database:** User's Private CloudKit database (`container.privateCloudDatabase`).
- **Custom Zone:** `LimitBarQuota` (created automatically per user via `modifyRecordZones`).
- **Record Type:** `QuotaEnvelope`
- **Record Name:** `source-<sourceUUID>` (one record per Mac, last-writer-wins with change tag).
- **Subscription:** `CKDatabaseSubscription` with ID `limitbar.quota.changes` (`shouldSendContentAvailable = true`).
- **Access Pattern:** Direct `db.record(for:)` and `db.recordZoneChanges(inZoneWith:since:)` only — **zero custom `CKQuery` indexes required**.
- **Required Fields (must exist in Production schema before Release sync):**

| Field | CloudKit Type | Source |
| --- | --- | --- |
| `payload` | `Bytes` | UTF-8 JSON (`QuotaContract` v1, max `262,144` bytes) |
| `schemaVersion` | `Int(64)` | `1` (`QuotaContract.version`) |
| `generatedAt` | `Date/Time` | Envelope publish timestamp |
| `sourceID` | `String` | Stable Mac UUID |
| `sourceName` | `String` | Display name of publishing Mac |
| `origin` | `String` | `"collector"` (only collector envelopes are published) |

### Production Pre-Flight Checklist (Read-Only Audit — Not Yet Executed)

- [ ] **CloudKit Schema Deploy:** In CloudKit Dashboard for `iCloud.com.joseledea.roomies`, verify `QuotaEnvelope` (6 fields above) in `Development`, then deploy schema `Development -> Production` (additive only; never reset Production).
- [ ] **Matching Mac Publisher:** Build and install a `Release` (`LB_CK_ENV=Production`) `LimitBar Sync.app` on the Mac before testing a TestFlight iPhone build.
- [ ] **App Review Legal URL:** `ProConfig.privacyPolicy` in `Companion/iOS/ProStore.swift` is currently `nil` (`PLACEHOLDER`). Set a live Privacy Policy URL before external App Store Review submission.
- [ ] **StoreKit / App Store Connect (Deferred):** Subscription group `"Roomies Pro"` and product ID `roomies.pro.monthly` remain local-only (`Companion/Roomies.storekit`); do not enable production billing until explicitly approved.
- [ ] **Keep Signing Clean:** Keep `DEVELOPMENT_TEAM =` empty in `Companion/Config/Base.xcconfig`; supply team ID only via local untracked `Local.xcconfig` or CI/CLI build arguments.

---

## 3. Sync Reliability & Redacted Diagnostic Receipt (`limitbar.diagnostic.v1`)

### Freshness, Clock-Skew & Widget Guarantees

- **Never present stale or future-dated readings as Live:** `FreshnessPolicy` enforces `maxFutureSkew = 120 s`. Any reading or envelope timestamp ahead of device time by more than `120 s` is downgraded to `.aging` (or `.stale` if `> 3 h` ahead), displays `"clock ahead +..."` in `QuotaFormat.age`, dims `RoomActivityAttributes.Ring.asOf`, and raises `.clockSkew` in diagnostics.
- **Automatic NTP step-back healing:** Both `SyncPublishPolicy` (Mac publisher) and `QuotaMerge.ingest` (iPhone companion) detect when a previously stored envelope was future-skewed relative to its receipt/publish wall time and allow a sane-clock post-NTP envelope to heal immediately instead of being dropped as `.olderIgnored`.
- **Lock Screen widgets clear passed resets:** `.accessoryInline`, `.accessoryRectangular`, and `.accessoryCircular` in `ProviderWidget.swift` now suppress obsolete percentages (`—` / `0` gauge fill) once `resetPassed(at: now)` is true, matching `.systemSmall` and `.systemMedium`.
- **Silent push subscription errors surfaced:** `CompanionStore.syncOnce()` now records `.environmentMismatch` and `.schemaOrDecode` failures from `ensureSubscription()` instead of discarding them via `try?`.

### Redacted Diagnostic Receipt Verdicts

Available via **iPhone `Settings -> Sync -> Copy diagnostic receipt`** or **Mac `LimitBarSync --diagnose [--outbox <path>]`**. Receipts emit `schema: "limitbar.diagnostic.v1"`, replace device IDs with deterministic SHA-256 `src#<8-hex>` fingerprints, omit device names, and scrub emails, file paths, UUIDs, `.local` hostnames, and bearer/API tokens.

| Verdict | Meaning |
| --- | --- |
| `healthy` | Active collector, sane clocks, valid v1 records, no sync or provider errors. |
| `inactiveCollector` | No Mac has published in this environment, or latest envelope is older than `45 min`. |
| `unavailableProvider` | Collector is active, but one or more providers have no numbers (signed out, missing, failed, disabled). |
| `staleRecord` | Collector is active (or reading persisted), but at least one provider reading is `> 3 h` old or session `.expired`. |
| `uploadPending` | Mac outbox has newer unpublished readings (offline/backoff), or companion transport is blocked retrying. |
| `environmentMismatch` | Container/entitlement mismatch (`badContainer`, `permissionFailure`, `missingEntitlement`), or `Development` vs `Production` split. |
| `schemaOrDecodeProblem` | Undeployed CloudKit schema (`invalidArguments`) or rejected record payload (e.g. contract `version: 2` / corrupt JSON); prior valid v1 readings stay intact. |
| `clockSkew` | Synced envelope or provider `measuredAt` lies `> 120 s` ahead of current wall clock. |
| `sampleDataOnly` | Only local sample/fixture data is loaded; no real Mac has synced yet. |

---

## 4. Local StoreKit Triage (Why Earlier V15 Test Returned No Product)

1. **Primary Root Cause (Fixed):** `Companion/project.yml` specified `run: { storeKitConfiguration: Roomies.storekit }`. XcodeGen emitted `identifier = "../../Roomies.storekit"` in `LimitBarCompanion.xcodeproj/xcshareddata/xcschemes/LimitBarCompanion.xcscheme` — one directory level too shallow, pointing to non-existent `LimitBarCompanion.xcodeproj/Roomies.storekit` instead of `Companion/Roomies.storekit`. Updating `project.yml` to `storeKitConfiguration: ../Roomies.storekit` causes XcodeGen to emit `../../../Roomies.storekit`, verified on disk against `Companion/Roomies.storekit`.
2. **Secondary Operational Factor:** Local `.storekit` injection only activates under an active Xcode Run/Test session. Tapping an independently launched app installed via `devicectl` or Home Screen queries live App Store Connect, where `roomies.pro.monthly` is not yet configured (returning `[]`).
3. **Scope Preserved:** Purchase, restore, and refund lifecycle verification (`Companion/Tests/ProStoreTests.swift`) runs exclusively against local `SKTestSession(contentsOf: Roomies.storekit)` with zero App Store Connect, pricing, or billing changes.

---

## 5. Performance & Reliability Proof: Physical vs Simulated

| Check | Evidence Class | Scope & Measurement |
| --- | --- | --- |
| Mac open-panel ProMotion frame pacing & closed-panel idle (`--fixture-bench-pacing`) | **Physical Mac proof (`Mac14,10`, 120 Hz)** | Isolated scratch DEBUG bundle (`io.github.dancik.limitbar.bench-pacing`, `-companion.outbox NO`, live apps untouched): open with opt-in Rainbow rim averaged `105.8 FPS` (`9.46 ms` mean, `13.60 ms` p95, `323` frames / 3s); closed panel with `edgeGlow == true` recorded **`0` frames** and **`0.03%` CPU** over 4s. |
| `PanelFramePacingTests` (`PanelAnimationPolicy`) | **Portable unit proof** | Verifies closed panel disables 30s countdown and hides rim regardless of `edgeGlow`; Reduce Motion forces `.staticRim`; open ProMotion advances monotonically at `22°/s` across 120 Hz steps. |
| `SevenDayReliabilityTests` (10 scenarios + 10,080-minute soak) | **Virtual-clock simulation proof** | Exercises collector heartbeat, provider aging/carry-over/expiry/unavailability, exit/restart, 8h sleep/wake backoff reset, stuck-call exit, offline `uploadPending`, CloudKit delay/duplicates/out-of-order/expired change token, `+2h`/`+5h` clock skew + NTP heal, `Development`/`Production` mismatch, undeployed schema, v2/corrupt decode preservation, PII redaction, and a continuous 7-day (`10,080`-min) soak with **`0` false-Live readings**. |
| `LimitBarCompanion` + `ProStoreTests` + `LiveActivityFreshnessTests` + `Info.plist` (`CADisableMinimumFrameDurationOnPhone`, `LBCloudEnvironment`) | **Shared Simulator build & `simctl spawn` proof (`iPhone 18 Pro`)** | `xcodegen` path fix (`../../../Roomies.storekit`) verified on disk; `LimitBarCompanion`, `LimitBarWidgets`, `LimitBarCompanionTests` (`ProStoreTests`, `CompanionTests`, `LiveActivityFreshnessTests`), and `LimitBarCompanionUITests` compiled and signed cleanly (`BUILD_FOR_TESTING=OK`); `Info.plist` verified (`CFBundleVersion=24`, `LBCloudEnvironment=Development`, `CADisableMinimumFrameDurationOnPhone=true`); `LiveActivityFreshnessTests` (5/5 including clock-skew dimming) and `CompanionTests` codec/sample/banked-expiry checks passed via `simctl spawn xctest`. App-hosted `UIApplication` / `SKTestSession` launch via `xcodebuild test` / `simctl launch` was deferred on this host because an unrelated workspace's active `lldb`/`debugserver` session held `taskgated`/`SpringBoard` app-launch XPC (left undisturbed). |
| Physical iPhone live iCloud push, 120 Hz on-device pacing & TestFlight upgrade | **Not yet run (gated on user coordination)** | Deferred until Jose approves replacing `Build 15` on physical iPhone and deploying CloudKit Production schema. |

---

## 6. Minimal Live iCloud / TestFlight Acceptance Sequence

Execute these 7 steps in order once ready to move from this isolated branch to a live pilot:

1. **Audit & deploy CloudKit Production schema:** In CloudKit Dashboard (`iCloud.com.joseledea.roomies`), verify `QuotaEnvelope` (6 fields) in `Development`, then deploy schema `Development -> Production` (non-destructive).
2. **Merge/build V24 Release Mac sync agent:** Build `LimitBarSync` with `Release` configuration (`LB_CK_ENV=Production`) and install on the Mac. Run `LimitBarSync --diagnose` and confirm `"cloudEnvironment": "Production"`.
3. **Publish & read back one Production record:** Run `LimitBarSync --once` then `LimitBarSync --fetch`; confirm `records: 1, rejected: 0` in Production `LimitBarQuota`.
4. **Archive & distribute V24 iOS to internal TestFlight:** Archive `LimitBarCompanion` (`Release`, `LB_CK_ENV=Production`, `Build 24`). (Keep StoreKit billing out of scope for internal pilot, or set `ProConfig.privacyPolicy` first if preparing for external review.)
5. **Coordinate physical iPhone install & verify baseline sync:** Confirm replacing current `Build 15` on the physical iPhone with TestFlight V24. Open Roomies, verify `Settings -> Sync` displays `Cloud environment: Production` and `Diagnosis: Healthy`, confirm real providers appear with live ages, and copy one redacted `limitbar.diagnostic.v1` receipt.
6. **Run three live physical reliability checks:**
   - Pause Mac collector `> 45 min` -> confirm iPhone downgrades from `Live` to `Delayed` and `Settings -> Sync` diagnoses `Inactive Mac collector`.
   - Restart Mac collector -> confirm iPhone recovers to `Live` / `Healthy` via silent push or pull-to-refresh.
   - Observe a Lock Screen widget across a window reset -> confirm `—` instead of stale `%`.
7. **Separate StoreKit gate (later, only when approved):** Create `"Roomies Pro"` / `roomies.pro.monthly` in App Store Connect, set `ProConfig.privacyPolicy`, and run Sandbox purchase/restore/refund acceptance separately from sync validation.
