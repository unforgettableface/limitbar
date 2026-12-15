# Roomies Quota Autopilot
Base `f2dc9fe4f55aa1592d611b5b1921682c21b252f1`, branch `overnight/quota-autopilot-20261215`. Codex implemented the shared forecast engine, live readout wiring and companion; Dot recovered that checkpoint, added the interactive fixture demo, and verified the branch.

## Run it without touching your installed Roomies
`swift build -j 2 && .build/debug/LimitBar --autopilot-demo`

Pick a synthetic scenario (unused capacity, weekly bottleneck, unavailable, cold start), switch task class, and open **Why?**. The isolated window uses the same card as Roomies Limits and the iOS companion, and it does not fetch provider accounts or start the Roomies collector. Switch scenarios to see a different pick or no reliable pick.

For the real collector on a running Mac: `.build/debug/LimitBar --use-next coding` reads the existing local outbox and cached trend history without refreshing a provider. It can also replay explicitly supplied quota envelopes. Do not export live collector data with demo evidence. No billing, reset redemption, agent dispatch, or CloudKit operations are part of this feature.

## What Autopilot knows
- Keeps five-hour/week/day/etc. window percentages separate. Ranks provider eligibility by task headroom, current bottlenecks, freshness and reset timing. Model names are observed hints or named quota buckets, not promises.
- Forecasts use a recent monotone same-source, same-window series; sparse windows use a labeled lower-confidence window average or no forecast. Times are conditional estimates, not token counts.
- Banked reset expiration stays separate from normal refill and adds no headroom. Old or failed data can leave the card without a recommendation.
- Mac and iOS use private local history only. The companion can project from the snapshots it has actually received; it does not claim cross-device forecast sync or server prediction.

## Validation
`swift test -j 2`. To generate and build the companion: `xcodegen generate --spec Companion/project.yml`, then `xcodebuild -project Companion/LimitBarCompanion.xcodeproj -scheme LimitBarCompanion -destination 'generic/platform=iOS Simulator' ARCHS=arm64 ONLY_ACTIVE_ARCH=YES CODE_SIGNING_ALLOWED=NO -jobs 2 build-for-testing`. Fixture UI cases are in `Companion/UITests/AutopilotUITests.swift`. The separate roomies-evidence directory contains the result and synthetic captures.
