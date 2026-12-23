# Roomies handoff

Read `AGENTS.md`, then this page. Update State, Decisions and Next before ending a session. This repo is public, so keep private details out of this file.

## State (December 22, 2026, late evening)

- **Version on `main`:** Roomies V25. It adds V24 (sync reliability and diagnostics), V25 (iOS reset dates), CloudKit publish diagnostics and simpler settings to V23. Merge `39b5687`, test fixes in `757403f`, `f615f37`, `d9ce50d`, `b4ce459` and `70b62b7`, the Dynamic Island ring fix in `695c46d`, and a stricter Live Activity test in `e554bd1`. No V25 tag yet, because this merged build is not installed on a device.
- **Mac tests:** 93 unit tests, 7 state checks, 8 sandbox checks, 40 usage checks and 13 companion envelope checks pass. The Mac app builds.
- **iOS tests (simulator, iOS app):** 17 unit tests pass, including the simulated purchase, restore and refund. All 6 screen tests pass on `695c46d`. The Live Activity test, stricter since `e554bd1` and rerun there, now fails unless the ring shows in both the Dynamic Island and on the Lock Screen; before, demo mode never gave it one. The picture from that run shows the whole ring, no longer cut off at the edge. The iPhone app and `LimitBarSync` build in Release without signing.
- **CloudKit production:** the "code 12" publish errors stopped on December 18. The signed Mac helper has published to production since then, and reading the record back works. The iPhone's own display of that record is not checked.
- **Known failure:** `scripts/leakcheck.sh` fails on author hostnames in old commits. Fixing it means rewriting public history, so it was left alone.
- **Separate:** `dot/roomies-production-preflight-20261217` (`b6183b8`) passes its 6 tests and is not merged.

## Decisions

- All work stays in this fork. Never push to the upstream LimitBar repo.
- Never push a lowercase `v*` tag. It starts the public release workflow. Use `test/roomies-V<n>`.
- Keep upstream's internal names. The app is called Roomies only where people see it.
- No browser cookies, tokens or private APIs for reading usage.
- The Mac app is free. The iPhone app sells Roomies Pro through Apple's in-app purchase only, as `docs/selling.md` describes.
- Claude is one provider, usage shows whole dollars, and the Rainbow edge is off by default.
- The upstream MIT notice ships with every copy.

## Next

1. Find the source of Roomies 26. A phone build with that number was reported on December 19, but no branch here is above V25. Don't install over it until its source is found or the owner says it can go.
2. Then install V25 or higher on the iPhone, check that it shows the Mac's production record, and tag that build `test/roomies-V<n>`.
3. TestFlight `1.0 (25)` uses a different CloudKit container, so it can't show this Mac's data. It needs a new upload.

**Build tip:** build outside folders that iCloud syncs, such as `~/Library/Caches`. Inside them, code signing fails on the extra file attributes iCloud adds.

`BACKLOG.md` lists upstream LimitBar ideas such as Kiro support. `docs/selling.md` has the App Store steps.
