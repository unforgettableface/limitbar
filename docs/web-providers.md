# Web providers: Muse (muse.ai), Devin, Claude Duet

Status as of 2026-12-02 19:40 ET. Base: upstream `dancik/limitbar` `f6c087f` (verified with `git ls-remote`).
Branch: `feature/web-providers-muse-devin-duet`. Nothing below is implemented yet; this records what was verified.

## Summary

| Provider | Quota | Source | Auth | Shared? | Reset precision | Status |
|---|---|---|---|---|---|---|
| Muse (muse.ai consumer app) | Weekly allowance, % used; plus non-expiring "Additional tokens" | Next.js server action `fetchSubscriptionAction` on `https://muse.ai/` (same mechanism as CodexBar's `museai` plugin) | First-party muse.ai session | No | Unix timestamp (`usage.resetsAt`) | Source verified live |
| Devin | Daily + weekly quota %, optional hidden daily, overage balance | `GET https://app.devin.ai/api/<org-id>/billing/quota/usage` (CodexBar `DevinUsageFetcher`) | Devin web session (bearer from the page's own `auth1_session`) + `x-cog-org-id` | No | Timestamps (`daily_reset_at`, `weekly_reset_at`) | Source from open-source impl; NOT yet verified against account |
| Claude Duet | None of its own | Same as Claude: `claude -p /usage` (already in LimitBar) | Existing Claude CLI path | **Yes — shares the Claude plan's 5-hour and weekly limits** | As Claude | Shared-pool entry; no separate source exists |

## Muse (muse.ai)

Verified 2026-12-02 ~19:35 ET in the user's signed-in Chrome by calling the server action from the page itself
(same origin, read-only; no cookies copied out). Sanitized result:

- `tier.name` = "Muse Free", `usageRowLabel` = "Free plan", `usageRowValueLabel` = "24% used"
- `usage.percentUsed` = 24, `usage.resetsAt` = 1796783931 → **2026-12-09 02:38:51 UTC = Tue Dec 8 9:38 PM ET**
- `topupRowLabel` = "Additional tokens", `topupRowValueLabel` = "1% used (9.8B tokens left)",
  `topupBalance` = 395,420,818, `topupTotal` = 400,000,000 → 1.1 % used. No expiry field present ("Never expires").
- `usage` keys: `state, percentUsed, resetsAt, quotaStatus`. `agreement.currentPeriodEndTime` null on Free.

Matches the Dec 2 account page (24 %, Dec 9, 1 % / 9.8B, never expires). Note: the page's "Dec 9" is the UTC date;
in ET the reset is the evening of Dec 8. The timestamp is authoritative, so no date-only fallback is needed today;
keep one in the parser in case `resetsAt` disappears.

Maintenance risk: the action ID changes every muse.ai deploy and is discovered by scanning `/_next` chunks for
`"fetchSubscriptionAction"` (two-stage: settings loader module → its chunks). Cache the ID; re-discover on 400/404/409.
Plan names and quota sizes come from the response, so paid tiers need no hardcoding (paid plans put
"N tokens left" in `usageRowValueLabel`).

## Devin

CodexBar (docs/devin.md, `DevinUsageSnapshot.swift`) parses `daily_percentage`, `daily_reset_at`, `weekly_percentage`,
`weekly_reset_at`, `hide_daily_quota`, plan from `plan_name|tier|subscription_tier…`, and `overage_balance`
(dollars) or `overage_balance_cents`. Overage is a dollar balance with no denominator → show as a balance, never a %.

CodexBar's auth (reading Chromium localStorage / the Devin desktop app's encrypted store) is **not** usable here:
it is credential extraction, which this fork's rules forbid. Planned instead: an isolated, persistent
`WKWebsiteDataStore` for `app.devin.ai` that the user signs into once; the fetch runs inside that web view so the
bearer token never leaves Devin's own origin.

Live check not done: an attempt to call the endpoint from the user's Chrome tab was (correctly) refused because it
would read the browser's stored session, and the Chrome tab group was dropped twice on app.devin.ai. Next step is
the rendered Usage & Limits page or the isolated web view.

## Claude Duet

Official sources (support.claude.com "Get started with Claude Duet"; claude.com "Introducing Claude Duet"):
Duet "uses your plan's usage limits, including any five-hour session limit and your weekly limits, at the same rate
as chats". No separate allowance, no model choice (Opus 5.5). During the preview Anthropic grants extra full
limit resets (Pro 3, Max/Ultra 1; unused ones expire 2026-12-15).

So Duet is shown as its own row that mirrors the Claude snapshot and is labelled "shared with Claude plan" — never
counted as an extra allowance. `claude -p /usage` on this Mac (19:25 ET) gave: session 5 % (resets Dec 3 12:09 AM ET),
week 18 % (resets Dec 4 5:59 PM ET); no Duet-specific line and no preview-reset count in that output.
