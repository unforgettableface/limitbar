# iPhone companion — Phase 1

LimitBar on the Mac stays the only thing that reads AI quotas. The iPhone shows what the Mac publishes.

**Name.** People see **Room**: the iPhone app, its widgets, the Mac app's bundle name and its messages, and the
sync helper (**Room Sync**). Everything that keeps installs, sync and signing working still says LimitBar: bundle
ids, the iCloud container, the App Group, the CloudKit zone, the widget kind, targets, the `LimitBar.app` and
`LimitBar Sync.app` file names, the `LimitBar` command, the LaunchAgent label and cache paths.

```
 Mac                                                     iCloud (user's PRIVATE db)          iPhone
 ┌──────────────────────────────┐   outbox file   ┌───────────────┐   CKRecord per Mac  ┌──────────────────────────┐
 │ LimitBar (menu bar, ad-hoc)  │ ──────────────► │ Room Sync     │ ──────────────────► │ Room app (iPhone)        │
 │ CLIs, logs, WebKit sessions  │ outbox.v1.json  │ (team-signed, │  zone LimitBarQuota │  CloudKit fetch/push     │
 │ → Snapshot → QuotaEnvelope   │                 │  CloudKit)    │                     │  → App Group state file  │
 └──────────────────────────────┘                 └───────────────┘                     │ Widgets read that file   │
                                                                                         └──────────────────────────┘
```

## Why this shape

- **The menu bar app is unchanged in how it is built and signed** (SwiftPM, ad-hoc, `scripts/build-app.sh`).
  CloudKit needs restricted entitlements and a provisioning profile, which an ad-hoc signed app cannot carry,
  so the menu bar only writes a small local file. A separate, team-signed agent (`Companion/MacSync`) owns the
  iCloud side. Rollback = quit LimitBar Sync; upstream LimitBar still reads `state.json` / `state-web.json`.
- **CloudKit private database** rather than iCloud Drive files or a server: per-user, no developer-side storage
  or accounts, push on change, no third party sees the data.
- **Widgets never sync.** The app fetches (on launch, foreground, CloudKit silent push, background refresh),
  writes the App Group state file, and reloads timelines. Widgets only read that file and schedule entries at
  freshness steps and reset times. No Live Activity is used to work around widget refresh.

## Contract (`Sources/LimitBarKit`, schema `limitbar.quota` v1)

`QuotaEnvelope { schema, version, origin, generatedAt, source{id,name,appVersion}, providers[] }`
`ProviderQuota { id, name, product, kind, status, plan, headlineWindowID, windows[], balances[], notes[],
measuredAt, issue, isCarriedOver, sharedWith }`
`QuotaWindow { id, label, shortLabel, period, usedPercent (0–100, used), resetsAt, resetIsDateOnly }`

- Normalized quota only: no token, cookie, e-mail, raw response or log ever enters it (`tests/companion.sh`
  checks the key set and scans for token/e-mail shapes).
- Additive changes (new optional fields, new provider ids, new enum values) are not a version bump: readers
  ignore unknown keys and map unknown values to `unknown`. A new **major** version is refused with a
  "made by a newer Room — update this app" message.
- `origin`: `collector` (a real Mac reading), `sample` (demo data in the app), `fixture` (tests). Only
  `collector` data is ever published to iCloud, and sample data never overwrites real data on the phone.

## Freshness (one policy, every surface)

| State | Rule (defaults) | Shown as |
|---|---|---|
| fresh | reading < 35 min old, Mac published in the last 45 min, not carried over | "Live" |
| aging | older, or the Mac re-sent its last good value after a failed refresh, or the Mac went quiet | "Delayed · 52 min ago" |
| stale | > 3 h old, or the provider session expired on the Mac | dimmed, "Last known · 5 h ago" |
| unavailable | no numbers (signed out, missing, failed with nothing to fall back on) | status text |

The Mac re-writes the outbox at least every 10 minutes even when nothing changed (heartbeat), so the phone can
tell "nothing changed" from "the Mac is off". A window whose reset time has passed shows "—" (the old % is
obsolete, not 0 %).

## Tracked providers (free vs Pro)

`ProviderSelection` + `CompanionTier`: free tracks **2** providers (default: the first two with numbers), Pro is
unlimited. Untracked providers are still listed, locked. Downgrading keeps the choices beyond the limit, locked,
so an upgrade restores them. Phase 1 has no purchase: `LocalEntitlements` is always free in Release; DEBUG builds
have a Free/Pro switch in Settings. StoreKit goes behind `EntitlementSource` later.

## Building

```sh
scripts/build-app.sh build                  # menu bar app, exactly as before
swift test -c release                       # LimitBarKit unit tests
tests/companion.sh build/LimitBar.app       # Mac → contract export checks

cd Companion
cp Config/Local.xcconfig.example Config/Local.xcconfig   # your team id and a bundle prefix you own
xcodegen                                    # generates LimitBarCompanion.xcodeproj (not committed)
open LimitBarCompanion.xcodeproj            # schemes: LimitBarCompanion (iPhone + widgets), LimitBarSync (Mac)
```

Entitlements are declared in `Companion/project.yml` (`entitlements.properties`): XcodeGen rewrites the
`Config/*.entitlements` files from there, so edit project.yml, not the files. On the simulator Xcode embeds them
in the executable's `__TEXT,__entitlements` section and the ad-hoc signature carries none (putting restricted
entitlements in an ad-hoc signature stops the app from launching). Check them with
`segedit <executable> -extract __TEXT __entitlements /dev/stdout`; on a device build, `codesign -d --entitlements -`.

Identifiers derive from `LB_BUNDLE_PREFIX` (Roomies: `com.joseledea.roomies`): app `<prefix>`, widgets `<prefix>.widgets`,
agent `<prefix>.sync`, App Group `group.<prefix>`, CloudKit container `iCloud.<prefix>`.

Development hooks: `LimitBar --publish-outbox` writes the outbox once from the cached readings;
`LimitBarSync --once` publishes it, `LimitBarSync --fetch` reads the private database back;
DEBUG iPhone builds ingest `LB_IMPORT_ENVELOPE=<file>` at launch (simulator), exactly like a CloudKit fetch.

## Validating on real devices (needs your Apple ID; ~15 minutes)

1. In Xcode, select the **LimitBarSync** target → Signing & Capabilities: team set, iCloud → CloudKit with the
   `iCloud.<prefix>` container ticked (create it with "+" if Xcode lists it as missing). Repeat for
   **LimitBarCompanion** (iCloud/CloudKit, Push Notifications, App Groups `group.<prefix>`, Background Modes) and
   **LimitBarWidgets** (App Groups).
2. Mac: build & run LimitBarSync once from Xcode, then in Terminal:
   `LimitBar --publish-outbox` (or just keep the new LimitBar running), then
   `"<path to>/LimitBar Sync.app/Contents/MacOS/LimitBarSync" --once` → expect `published v1 collector from <Mac> …`.
   `… --fetch` → expect `records: 1` and the same summary. This proves Mac → CloudKit.
3. iPhone (same Apple ID, iCloud Drive on): run LimitBarCompanion from Xcode. Expect your providers, the Mac's
   name and "updated N min ago", and no "Sample data" badge.
4. Add the widget (Home Screen → edit → Room → Provider quota), long-press → Edit Widget → pick a provider.
5. Change a quota on the Mac (use a CLI), wait for LimitBar to refresh; LimitBar Sync logs `published …`; the
   phone updates on push (often seconds, iOS may delay) or on opening the app; the widget follows.
6. Staleness: quit LimitBar Sync, wait 45+ minutes: the app warns the Mac has not published; widgets show
   "Delayed"/"Last known".
7. Start at login: `LimitBarSync --login on`.

CloudKit schema: the first publish from a development build creates the `QuotaEnvelope` record type in the
**Development** environment. Before TestFlight/App Store, deploy the schema to Production in the CloudKit Console
and switch `aps-environment` to `production`.

## Keeping the sync helper running

The menu bar app does not start LimitBar Sync. After installing it in /Applications, run once:

```sh
scripts/install-sync-agent.sh
```

This adds the per-user LaunchAgent `local.limitbar.sync.agent`, which starts the helper at login and restarts it
whenever it exits. Log: `~/Library/Logs/LimitBarSync.log`. Remove with `scripts/install-sync-agent.sh --uninstall`.
