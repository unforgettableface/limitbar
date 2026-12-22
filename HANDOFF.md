# Roomies handoff

Read `AGENTS.md`, then this page. Update State, Decisions and Next before ending a session. This repo is public, so keep private details out of this file.

## State (December 22, 2026)

- **Version on `main`:** Roomies V23, source `f2dc9fe`, tag `test/roomies-V23`. `main` also has the App Store privacy policy.
- **Not merged:** V24 (sync reliability and diagnostics) and V25 (iOS reset dates), then CloudKit diagnostics and simpler settings. `dot/roomies-minimal-settings-20261218` contains all four. `dot/roomies-production-preflight-20261217` is separate.
- **Test results:** see `CHANGELOG.md` for each version. No combined result for the unmerged branch is recorded here.

## Decisions

- All work stays in this fork. Never push to the upstream LimitBar repo.
- Never push a lowercase `v*` tag. It starts the public release workflow. Use `test/roomies-V<n>`.
- Keep upstream's internal names. The app is called Roomies only where people see it.
- No browser cookies, tokens or private APIs for reading usage.
- The Mac app is free. The iPhone app sells Roomies Pro through Apple's in-app purchase only, as `docs/selling.md` describes.
- Claude is one provider, usage shows whole dollars, and the Rainbow edge is off by default.
- The upstream MIT notice ships with every copy.

## Next

**Not recorded as a decision.** The oldest open work is the V24 and V25 stack. If the prompt doesn't name something else, check `dot/roomies-minimal-settings-20261218` and merge it to `main`.

**Done when:** the Mac and iOS tests pass on the merged commit, both apps build, and the result is written here.

`BACKLOG.md` lists upstream LimitBar ideas such as Kiro support. `docs/selling.md` has the App Store steps.
