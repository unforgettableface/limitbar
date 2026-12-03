# Web providers: Muse (muse.ai), Devin, Claude Duet

Base: upstream `dancik/limitbar` `f6c087f` (verified with `git ls-remote`). Branch: `feature/web-providers-muse-devin-duet`.
Research verified 2026-12-02 19:40 ET; implementation in `Sources/LimitBar/Web.swift` (see "Implementation" below).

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

### Promotional credit (added 2026-12-02 21:00 ET)

Select US accounts get **$500 of Duet promotional credit each week until Dec 31 2026 11:59 PM PT**. It is used
before the plan's limits (account screenshot from the user, Dec 2: "$137.29 left of $500 · Resets Fri 6 PM", 73 %).
LimitBar models it as `DuetPromo` (dollars left, weekly total, weekly reset, end): while active it becomes Duet's
headline window ("Promo credit", % = spent / total, since the total is verified) and the plan's shared windows follow.
From 2027-01-01 08:00 UTC it is dropped automatically, also from the cache, and Duet goes back to the shared-pool row.

**Source (verified live 2026-12-02 22:22 ET):** claude.ai's own `GET /api/organizations/<org>/usage`, the answer its
usage pages read, fetched in LimitBar's isolated claude.ai session (Providers → Claude Duet → Sign in…). The promotion is
the object with `limit_dollars`, `remaining_dollars`, `utilization`, `resets_at`, `ends_at`, `started` (codename key
`maple_sundial` today; any key of that shape is accepted). Found by recording which same-origin paths the signed-in
page requested (ids and query values removed; `duet-discovery.json`) and then the redacted structure of each candidate
(`LimitBar --shape duet <path>`); nothing was guessed. The organization UUID is taken from the page's own requests once
(the first read loads `https://claude.ai/new`, which creates nothing) and kept as `provider.duet.org`.

| | Duet usage page (user, Dec 2) | LimitBar |
|---|---|---|
| Credit used | 73 % | 72.54 % (claude.ai `utilization`) |
| Balance | $137.29 left of $500 | $137.29 left of $500 |
| Reset | Fri 6 PM | 2026-12-04 23:00 UTC = Fri 6:00 PM ET |
| End | Dec 31 2026 11:59 PM PT | `ends_at` 2027-01-01 07:59:59 UTC |

Refresh: every 30 min, at the weekly reset, or after sign-in; never more than once per 2 min; backoff on failure.
After `ends_at` the reader is no longer called and the row retires. Only normalized dollars, %, reset and end go to
`duet-promo.json`. Signed out of claude.ai → "session expired — sign in again"; the last good promo stays, marked.
Network access added: `https://claude.ai` (`/robots.txt`, `/new` once, `/api/organizations/<org>/usage`).

## Implementation

- `Vendor` gains `muse`, `devin` (kind `.web`) and `duet` (kind `.shared`). The four CLI integrations are unchanged
  apart from exhaustive `switch` additions.
- New states: `expired` (a web session that worked and is now rejected) and `disabled` (turned off).
- `Window.resetDateOnly` marks a reset known only to the day; the panel then prints a date, never a time.
- `Snapshot.extras` holds balances outside quota windows (muse.ai additional tokens; Devin overage dollars). A
  percentage is shown only when the vendor gives both balance and total (muse.ai does; Devin's dollars do not).
- `Snapshot.sharedWith` marks Claude Duet as Claude's pool. Duet is derived from each Claude reading; it costs no
  request of its own and is off in the menu bar by default so the Claude digit is not repeated.

### Authentication

- Each web provider has its own persistent `WKWebsiteDataStore(forIdentifier:)` (system-managed by WebKit under
  `~/Library/WebKit/io.github.dancik.limitbar/`). The user signs in once in a LimitBar window (Providers → Sign in…).
  Sign out deletes that whole store.
- Nothing is imported from Chrome/Safari, the Devin desktop app or any keychain item. LimitBar's own code never sees a
  cookie or token: the usage request runs as JavaScript in an isolated content world on the vendor's origin and
  returns only whitelisted numbers and short labels (`Envelope`). Raw responses are not stored or logged.
- Credentialed requests go only to `https://muse.ai` / `https://app.devin.ai`; the Devin request uses
  `redirect: 'error'`, the hidden view refuses any navigation off the origin (treated as signed out).
- The sign-in window allows https only. Popup sign-ins (`window.open`) open in a child LimitBar window that shares
  the provider's own data store (nothing else). It sets a Safari product
  token in the user agent because some identity providers refuse embedded views without one; Google sign-in may still
  refuse an embedded WebKit view — use email/Apple/GitHub sign-in in that case.

### Fetching

- One hidden `WKWebView` per fetch, torn down after ≤ 30 s. No browser runs between fetches.
- Interval 30 min; hover refresh only if older than 10 min; never more than once per 2 min, Refresh included.
- Failures back off 5, 10, 20 … min up to 6 h; HTTP 429 honours `Retry-After` (default 1 h).
- An expired session is not retried until the user signs in again.
- muse.ai's action ID (a public build hash) is cached in UserDefaults and rediscovered when muse.ai rejects it.
- Signed out, muse.ai answers 200 with its public landing page; the script recognises it (`landing-hero-login` /
  `hatch.login` markers seen 2026-12-02) and reports signed out instead of "changed".

### Cache

- `~/Library/Caches/limitbar/state.json` keeps only the four CLI vendors, in a shape upstream 1.1.0 can still read
  (rollback stays clean). Muse/Devin/Duet go to `state-web.json`. Both hold normalized percentages, reset times, plan
  names and balance labels only.

### CLI

- `LimitBar --probe` is unchanged (four CLIs). `LimitBar --probe --web [--verbose]` adds Muse, Devin and Duet;
  `--verbose` prints each web outcome/status to stderr, never data or headers.
- `LimitBar --parse <muse|devin|duet> <fixture.json> [--prev <snapshot.json>] [--now <unix>]` runs the pure parsing
  and merge logic on a fixture (tests/web.sh).
- `--usage` is unchanged: muse.ai and Devin keep no local token logs, so they are not on the Usage page.

### Network access (new, outside the CLI sandbox)

`Resources/cli.sb` is unchanged and still applies to the CLIs. The app process itself now makes WebKit requests to
`https://muse.ai` (page, `/_next/static` chunks, the server action) and `https://app.devin.ai` (`/robots.txt`,
`/api/<org>/billing/quota/usage`), plus whatever pages the user visits in the sign-in window.

### Settings (UserDefaults, `io.github.dancik.limitbar`, non-secret)

`provider.<id>.enabled`, `provider.<id>.bar`, `provider.<id>.signedIn`, `provider.<id>.store` (data-store UUID),
`provider.muse.actionID`, optional `provider.devin.org` (`org_…`, for accounts with several organizations).

### Display

Reset times use 12-hour clock ("resets 6:00 PM", "resets Fri 6:00 PM"); date-only resets stay dates.

## Gemini App (gemini.google.com consumer subscription)

Added 2026-12-03, committed separately so it can be reviewed or sent upstream on its own. It is **not** the existing
Gemini (Antigravity) provider: separate id (`geminiapp`), row, cache entry and settings; their percentages are never
combined.

Status: **Verified live** 2026-12-03 00:20 ET. Google AI Pro, 5-hour 39 % (resets 1:13 AM), week 8.6 % (resets
Tue Dec 8 1:13 PM), matched by the user against Settings → Usage limits in their normal browser.

### Source

The page `gemini.google.com` → Settings → Usage limits runs a persisted GraphQL query, `UsagePageQuery`
(same source as lobner/gemini-usage and derekfool/hajimi-ai-quota; nothing guessed):

1. `GET https://gemini.google.com/app` (credentialed): its import map names the usage bundle
   `UsagePageSurface-<hash>.js` (older deploys: `UsagePageLoading-`).
2. `GET https://www.gstatic.com/bg3/boq-bard-web/islands/assets/<bundle>` with `credentials: 'omit'`: the bundle holds
   `{id:"2/…", name:"UsagePageQuery"}`. The id changes per deploy; it is cached in `provider.geminiapp.queryID` and
   rediscovered on HTTP 400/404.
3. `GET https://gemini.google.com/_/BardChatUi/graphql/schemas/GEMINI_WEB_GRAPHQL/executeQuery?query_signature=<id>&variables=<the page's own variables>`
   (credentialed, `redirect: 'manual'`). The answer is `)]}'` + a JSON array of payloads.

`getUsageInfo` was at `viewer.rpcs` in lobner's code; on 2026-12-03 Google nests it under the query's conditional
branches (`viewer.if_can_see_usage_limits.rpcs`, and `…if_extra_usage_enabled.rpcs` for AI credits). The reader
follows only `if_*` keys, depth ≤ 4, and merges pools by `poolType`:

| poolType | Shown as | Value |
|---|---|---|
| `GXU_FIVE_HOURLY` | headline bar, "5-hour" | `percentageUsed` (fraction → %), reset `gxu.windowRefreshesAt` (RFC 3339, full precision kept) |
| `GXU_WEEKLY` | "Week", secondary warning (`!` when ≥ 90 %) | same |
| `OVERAGE_CREDITS` | "AI credits" extra only | `remainingCredits` as "N credits left"; a % only if Google sends `percentageUsed` (no invented denominator) |

Plan: `subscriptionTier` mapped as lobner does (`TIER1` → Google AI Pro, `TIER2`/`TIER_NEON` → Google AI Ultra);
unknown tiers show no plan name. No plan sizes are hard-coded. `viewer: null` → signed out.

### Security boundary

- Option **A (implemented)**: isolated persistent `WKWebsiteDataStore(forIdentifier:)` for Gemini App only. First run:
  Providers → "Sign in to Gemini" opens Google's normal web sign-in (MFA/passkeys through Google's own flow; LimitBar
  never sees or types a password). Sign out deletes only this store and the cached query id.
- No Chrome/Safari cookies or Google passwords are read; no cookie/token is stored in LimitBar's cache, state JSON or
  UserDefaults. Only the normalized `{tier, pools}` leaves the page's isolated content world.
- Credentialed requests go only to `https://gemini.google.com`; the gstatic bundle is fetched without credentials.
  A redirect, 401 or 403 is treated as signed out (`.signedOut`; `.expired` after an earlier good reading).
- Never logged: auth headers, cookies, tokens, account email, raw responses. `--probe --web --verbose` prints outcomes
  and HTTP status only.
- Option **B (not implemented, needs approval)**: lobner's browser-extension bridge reading the same query from the
  user's own browser session and handing LimitBar the same normalized `{tier, pools}`. Only if A proves unreliable.

### Diagnostics

`LimitBar --shape geminiapp` (run the app bundle's binary so it uses the app's data store) prints the response
*structure* in the signed-in session: keys, number types, enum-like strings; other strings become `<str:N>`, arrays
are cut to 4 items, email/account/display/user keys are dropped. Used to find the Dec 3 nesting change.

### Network access (new)

`https://gemini.google.com` (`/robots.txt` as the hidden view's anchor, `/app`, the GraphQL GET) and
`https://www.gstatic.com/bg3/boq-bard-web/islands/assets/` (bundle, no credentials). Same schedule as the other web
providers: 30 min, ≥ 2 min apart, backoff on failure, 429 honours `Retry-After`. The query only reads; it uses no quota.

