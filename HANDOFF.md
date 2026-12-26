# Roomies handoff

Read `AGENTS.md`, then this page. Update State, Decisions and Next before ending a session. This repo is public, so keep private details out of this file.

## State (December 26, 2026)

- Internal owner-test build V29 (29), based on the installed V27 source at `3d0777a`: explicitly compiled with `ROOMIES_INTERNAL_TEST` for a locally signed device build. Unlimited provider selection is independent of the short-lived StoreKit sandbox transaction; the normal StoreKit purchase, restoration, grant, expiry and refund paths remain unchanged. Settings identifies Developer testing.
- Verification: signed iPhone Release-configuration internal build succeeded; source-level Swift smoke assertions for five entitlement/serialization cycles in both regular and internal configurations passed. The new XCTest regression is added but not yet run in the simulator. No App Store release or genuine subscription purchase.
- AGY's separate V28 ambient provider/widgets branch is preserved unmodified. This narrow fix targets the V27 daily-driver source, not the V28 candidate.

## Decisions

- All work stays in this fork. Never push to the upstream LimitBar repo.
- Never push a lowercase `v*` tag. It starts the public release workflow. Use `test/roomies-V<n>`.
- Keep upstream's internal names. The app is called Roomies only where people see it.
- No browser cookies, tokens or private APIs for reading usage.
- The Mac app is free. The iPhone app sells Roomies Pro through Apple's in-app purchase only, as `docs/selling.md` describes.
- Claude is one provider, usage shows whole dollars, and the Rainbow edge is off by default.
- The upstream MIT notice ships with every copy.

## Next

1. Verify V29 install and relaunch on the owner test iPhone; check real provider data and settings.
2. Reconcile this narrow patch into the ambient branch when promoting that candidate. Normal App Store builds omit `ROOMIES_INTERNAL_TEST`; continue StoreKit sandbox purchase/restore/refund checks separately.

**Build tip:** build outside folders that iCloud syncs, such as `~/Library/Caches`. Inside them, code signing fails on the extra file attributes iCloud adds.

`BACKLOG.md` lists upstream LimitBar ideas such as Kiro support. `docs/selling.md` has the App Store steps.
