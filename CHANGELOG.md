# Changelog

## Roomies V25

- **iOS date-only reset parity:** Live Activities now show the provider's raw reset day for date-only windows instead of counting down to the internal end-of-day boundary. The `+24 hour` boundary remains only operational: reset-passed detection, expiry redraws, alert scheduling, ordering, freshness, and timed-reset countdowns are unchanged. Added regressions for raw date-only display, exact timed resets, expiration at the end of the raw day, timezone-aware formatting, and older Live Activity payload decoding.

## Roomies V24 (Paid-Pilot Reliability Checkpoint — Isolated Branch)

- **Freshness, clock-skew & Lock Screen widget hardening:** Added `maxFutureSkew` (`120 s`) to `FreshnessPolicy` so future-dated or clock-skewed readings are never presented as `Live` (`QuotaFormat.age` reports `"clock ahead +..."`, Live Activity rings dim via `RoomActivityAttributes.Ring.asOf`, and `QuotaMerge` + `SyncPublishPolicy` automatically heal after NTP steps the Mac clock back). Fixed Lock Screen `.accessoryInline`, `.accessoryRectangular`, and `.accessoryCircular` widgets to display `—` / empty gauge instead of obsolete percentages once `resetPassed(at:)` is true.
- **Redacted sync diagnostics (`limitbar.diagnostic.v1`):** Added `SyncDiagnosticReceipt` and shared `SyncPublishPolicy` in `LimitBarKit`, wired to iOS `Settings -> Sync` (environment, diagnosis, and **"Copy diagnostic receipt"** button) and Mac `LimitBarSync --diagnose`. Classifies `healthy`, `inactiveCollector`, `unavailableProvider`, `staleRecord`, `uploadPending`, `environmentMismatch`, `schemaOrDecodeProblem`, `clockSkew`, and `sampleDataOnly` while hashing device IDs (`src#<8-hex>`) and scrubbing emails, paths, UUIDs, hostnames, and tokens. Surfaces `CloudKit` environment/schema errors from `ensureSubscription()` and `fetchChanges()` instead of discarding them.
- **Accelerated & 7-day virtual-clock reliability suite:** Added `SyncSimulation` and `SevenDayReliabilityTests` covering timestamp advancement/heartbeat, provider-specific age/carry-over/expiry/unavailability, collector exit/restart, 8-hour sleep/wake backoff reset & stuck-call exit, offline `uploadPending`, CloudKit delay/duplicates/out-of-order/expired change token, `+2h`/`+5h` clock skew + NTP heal, `Development`/`Production` environment split & undeployed Production schema, v2/corrupt decode preservation, PII redaction, and a continuous 7-day (`10,080`-minute) soak test with `0` false-Live violations.
- **Panel pacing policy & physical vs simulated proof:** Extracted `PanelAnimationPolicy` (`PanelFramePacingTests`) and added a DEBUG-only `--fixture-bench-pacing` probe (stripped from Release builds) confirming open-panel ProMotion frame pacing and `0` frames / idle CPU when closed.
- **Local StoreKit scheme fix & expanded local tests:** Fixed XcodeGen off-by-one `storeKitConfiguration` path in `Companion/project.yml` (`../Roomies.storekit` -> `../../../Roomies.storekit` in generated `.xcscheme`) and expanded `ProStoreTests` to verify local `loadProducts()`, purchase, active restore, refund revocation, and post-refund restore via `Roomies.storekit` with zero App Store Connect changes.
- **Paid-pilot readiness checklist:** Added `docs/pilot-readiness-checklist.md` reconciling the physical iPhone build receipt (`15` vs `23`), auditing `Development` vs `Production` entitlements and CloudKit `QuotaEnvelope` schema (read-only), distinguishing physical vs simulated proof, and documenting one minimal 7-step live iCloud / TestFlight acceptance sequence.

## Roomies V23

- **Mac & iOS: 120 FPS ProMotion animations.** Removed the 8 FPS frame cap on the optional Rainbow edge rim
  (GPU-composited via Metal while open, still `0.0%` CPU when closed), removed live drag interpolation lag on
  Liquid Glass segmented sliders and toggle switches so drags track 1:1 at 120 Hz, and enabled
  `CADisableMinimumFrameDurationOnPhone` for 120 FPS ProMotion on iPhone.
- **Mac & iOS: 4-color banked reset dots & right-side Clock "Remind me" button.** Replaced the left clock icon on
  every banked reset row with a 4-color readiness dot (white = far away, green = good time to use, yellow = start
  getting ready, red = use now) and moved the clock icon to the right side of the reset title as an interactive
  "Remind me" button with multi-select circular tickboxes (`5 min`, `15 min`, `30 min`, `1 hr`) backed by local
  notifications.
- **Mac & iOS: swapped Usage token/cost hierarchy with clean whole-dollar numbers.** Swapped cost and token positions
  so clean whole-dollar estimates (`$1`, `$29`, `$111`, `$212`) lead as the large headline figure while `estimated`
  sits in the subtitle alongside the token count.
- **iOS: full Liquid Glass overhaul & Home Screen Screenshot Overlay.** Rebuilt the iPhone companion app with
  Roomies Liquid Glass cards (`Clear | Glass | Solid`, optional Rainbow edge), bouncy 120 FPS `Limits | Usage | Providers`
  navigation, authentic brand marks (orange Claude, Gemini gradient, Codex, Grok, Muse, Devin), circular Liquid Glass
  `+` quick-add reset buttons with per-provider `"Gives resets?"` circular tickboxes, a dedicated iOS `Usage` tab
  synced from Mac token & plan values (including Duet promotional credit, Devin `$200/mo Max`, and Muse `$20/mo`
  paid-equivalent), and a Home Screen Screenshot Overlay option so Roomies can float as a translucent Liquid Glass
  overlay directly on top of a screenshot of the user's iPhone Home Screen.

## Roomies V22

- **Mac: menu bar status dots for 100% and 0%.** Replaces red `100` in the menu bar with a compact red dot and replaces
  `0` with a compact white dot, keeping the menu bar cleaner and more compact while preserving `!` warnings and digits
  for `1`–`99`.
- **Mac: cleaner Providers tab & circular tickboxes.** Removed redundant `"OK"` status labels from healthy providers
  and replaced every square checkbox across the panel (`In menu bar`, `Gives resets?`, `Reset times`, `Banked reset`,
  and `Launch at Login`) with tactile circular Liquid Glass tickboxes.
- **Mac: smaller circular Liquid Glass `+` button on Claude and Codex.** Enabled `Gives resets?` by default for Codex
  alongside Claude and redesigned the inline `+` button as a compact `16 pt` circular clear/grey/black Liquid Glass
  icon.
- **Mac: out-of-pocket value inference for Muse Free & Devin `$200/mo Max` detection.** Infers `$20/mo` paid-equivalent
  weekly value for Free quota tiers (such as Muse Free) instead of `$0.00`, detects Devin Max (`$200/mo`) from weekly-only
  (no daily cap) quotas and expanded `app.devin.ai` billing/subscription plan parsing, and combines CLI + web quota
  values into the Usage header total.

## Roomies V21

- **Mac: merged Claude and Claude Duet into a single unified Claude provider.** Removed the separate `Claude Duet`
  row from Providers and migrated existing `Claude` / `Claude Duet` enabled and menu-bar preferences seamlessly into
  one unified `Claude` provider.
- **Mac: 3 bars on Claude until Duet retires, then automatic drop-off.** While Duet's promotional credit is active
  (until `endsAt` from `claude.ai`, Jan 8, 2027 11:59 PM PT), Claude shows all 3 full-contrast bars (`5-hour`, `Week`,
  `Duet`) on Limits and exposes the `claude.ai` Duet session control on Claude's row in Providers. Once `endsAt`
  passes, the `Duet` bar, its Usage credit subsection, its Providers session button, and its companion outbox entry
  all vanish automatically.

## Roomies V20

- **Mac: orange Claude mark in the menu bar.** Pre-tints the Claude / Claude Duet status bar icon in Claude orange
  (`#D97757`) as a non-template image so it stays orange across light and dark menu bars instead of monochrome.
- **Mac: cleaner Antigravity window labels with automatic multi-model trackers.** Hides the redundant `"Gemini Models"`
  subtitle on Limits when only the default Gemini pool is active (displaying clean `"Week"` and `"5-hour"` labels),
  and automatically displays model-group trackers (such as `"Claude Models"` or `"GPT Models"`) whenever non-Gemini
  or multiple model groups are used.
- **Mac: Duet promotional credit moved from Limits to Usage.** Leaves only the clean `"Duet"` progress bar on the
  Claude card in Limits, and moves the promotional credit spend, remaining balance, bar, and refill schedule into
  the Claude card on the middle Usage tab (even when Claude CLI is disabled and Claude Duet is enabled).
- **Mac: `"Gives resets?"` tickbox in Providers.** Adds a per-provider `"Gives resets?"` checkbox under Providers
  (defaulting on for Claude / Claude Duet) alongside `"In menu bar"`. Every ticked provider gets an inline `+`
  (`+ Add reset` on hover) pill next to its name on Limits to quickly log a banked reset if it does not auto-populate.
- **Mac: API-equivalent and quota cost estimates on Usage.** Extends local CLI log scanning (`indexVersion = 3`) to
  retain uncached input, cache write, cache read, and output token counts across Claude, Codex, Antigravity, and Grok
  for accurate per-model, per-vendor, and total API-equivalent cost estimates, and adds a grouped `"Quota & plan value"`
  card showing weekly plan-share cost estimates and balances for enabled web providers (Gemini, Devin, Muse).

## Roomies V19

- **Mac: `Clear` ultra-transparent Liquid Glass option.** Added a 3-stop `Clear | Glass | Solid` bouncy Liquid Glass
  slider under Providers → "Panel look". `Clear` switches macOS 26+ `NSGlassEffectView` to `.clear` with sheer optical
  card wells so the background shines through while keeping quota numbers crisp.
- **Mac: clearly visible opt-in Rainbow edge.** Dedicated `Rainbow edge` bouncy Liquid Glass switch (still OFF by
  default) rendering a jewel-fine, full-perimeter prismatic rim with zero blur passes, visible immediately even when
  Reduce Motion keeps it static (`0.0%` CPU), and paused whenever the panel is closed.
- **Mac: reliable hover-expanding `+` → `+ Add reset` buttons.** Restored the compact `+` button at the bottom of the
  Limits list alongside Claude's inline `+` pill, and switched hover tracking to `.activeAlways` `NSTrackingArea` so
  hover expansion and banked-reset row actions fire reliably inside the non-activating menu-bar panel.

## Roomies V18

- **Mac: slightly more transparent Liquid Glass.** Lightened the glass legibility veil (`0.10`) and card fills
  (`0.045` dark / `0.34` light) on top of the unified `NSGlassEffectView` so background color and light breathe
  through while keeping all text sharp and legible.
- **Mac: compact `+` add-reset button.** Replaced the static `+ Reset` pill and redundant bottom bar with a compact
  `+` glass capsule on Claude that expands bouncily into `+ Add reset` on hover without changing row height.
- **Mac: bouncy Liquid Glass sliders and switches.** Upgraded the `Limits | Usage | Providers`, `Today | 7 days`,
  and `Glass | Solid` controls to clickable and draggable Liquid Glass pill sliders with droplet plumping and elastic
  spring settle, and replaced the provider toggle switches with matching bouncy Liquid Glass switches.

## Roomies V17

- **Mac: unified native Liquid Glass panel.** Replaced the cut-out glass bevel, animated glare sweep, radial card
  blooms, and per-card blur views with a single full-pane `NSGlassEffectView` (macOS 26+, `NSVisualEffectView`
  fallback on macOS 14–15), native window shadow, razor-thin specular edge, and concentric `20 pt` / `10 pt` / `7 pt`
  corner geometry. Typography and quota numbers stay sharp and legible in light and dark over plain and busy
  backgrounds.
- **Mac: Edge glow is optional and off by default.** Separate from the `Glass` / `Solid` setting under Providers →
  "Panel look". When opted in, it renders a fine, low-opacity pearlescent rim with no blur passes, honors Reduce
  Motion live (static rim, `0.0%` animation CPU), and never runs when the panel is closed.
- **Mac: clean Solid fallback.** Opaque high-contrast surface in light and dark mode (and automatically under Reduce
  Transparency), with no halo bleed. Typed-in banked resets, preview, use/remove actions, and the iPhone `bankedResets`
  sync contract are preserved unchanged.

## Roomies V16

- **Mac: add a banked reset in plain words.** Claude does not share its resets, so the Claude card has "+ Reset" and
  the list ends with "Add a banked reset". Type "Dec 15 at 11:59 PM", "tomorrow at 5pm", "in 3 days" or "2 resets,
  Tuesday 3pm"; the panel shows the date it understood before you add it. No time typed means 11:59 PM that day.
  Typed-in resets count down like the Codex ones, can be marked used, and go to the iPhone with the next sync.
- **Mac: the panel is a pane of glass.** The window behind stays visible and in focus between the cards, and bends in a
  bevelled edge (Liquid Glass, macOS 26 and later). Bright highlights sit on the rim, spectral light travels along it
  and a soft shine crosses the pane. Each provider is a frosted card with its colour glowing softly through it.
- **Mac: cleaner type.** SF Pro in slate and white instead of black and grey, blue for things to press, and each
  provider's numbers in its own colour.
- **Providers page, "Panel look".** "Solid" is nearly opaque, for readability. "Moving glow" turns the motion on or
  off; it starts off when Reduce Motion is on. Nothing animates while the panel is closed.

## Roomies V14

- **Codex banked resets fill in by themselves.** The Mac already read their expiry dates from the Codex CLI; it now
  sends them to the iPhone as data (`bankedResets` on a provider, optional, older readers ignore it). A hand-entered
  "ChatGPT" or "Codex" reset with the same deadline is replaced by the reported one, so it goes away once used.
  Claude does not share its resets (checked Dec 11 in the claude.ai session too: the field is empty), so those are
  still added by hand.
- **Banked resets are their own thin rows again,** with the date, the time left and a yellow "Start using" or red
  "Use now" pill, on the iPhone list and now in the Mac panel (instead of a note under Codex). A red one leads the
  list; the others sit by date among the providers.
- **Mac: reset times in the menu bar.** Providers page, "In the menu bar": "Reset times" adds the time until each
  limit resets, "Banked reset" adds a countdown to the next banked reset. Both are off until ticked.
- **Sync says so when iCloud refuses a record.** The helper used to log "published" even when the save was rejected.
  With that fixed: the Production schema of `iCloud.com.joseledea.roomies` is not deployed yet ("Cannot create new type
  QuotaEnvelope in production schema"), so Release builds cannot sync. Until it is deployed in the CloudKit
  Dashboard, install the Debug configuration of both the app and `LimitBarSync` (Development store, works).

## Roomies V13

- **iPhone: "Get More Roomies".** The Settings button that opens the subscription now reads "Get More Roomies"
  (was "Get Roomies Pro"). The App Store subscription group and product ID are unchanged.
- **Mac: the menu bar panel opens only when you click.** It no longer opens by itself when the pointer rests
  on the menu bar, and one click always closes it.
- **Sync helper must be the Roomies build.** Checked on the iPhone: Roomies showed no Mac readings because the
  installed "LimitBar Sync" was an older build that publishes to the old `iCloud.local.limitbar` store. Build the
  `LimitBarSync` scheme in Release (it then publishes to `iCloud.com.joseledea.roomies`, Production) and reinstall
  it with `Scripts/install-sync-agent.sh`.

## Roomies V12

- **Weekly reset sort fixed for Claude.** Claude Code's `/usage` text now reads "38% used · 1h 17m of 5h · resets
  Dec 11 at 4:50pm (America/New_York)", which the old parser missed, so Claude had no reset time and sorted last.
  The parser (`ClaudeUsageText` in LimitBarKit) now reads both formats, and "Weekly reset soonest" puts Claude in
  its real place, with unknown resets last.
- **One Claude card.** On iPhone, Claude Duet is folded into the Claude card: the 5-hour and week bars once, plus
  Duet's promo credit bar. The ring shows the highest usage, and sorting and the provider limit count it once.
- **No plan labels.** Provider cards on iPhone and Mac show the name alone (no "Pro", "Plus", "Free").
- **Banked resets moved to Settings.** The blue "Banked resets" link at the top of the iPhone list is gone; add and
  edit banked resets in Settings. The banked reset rows still show in the list.

## Roomies V11

- **iPhone: App Store identity.** The app's bundle ID is now `com.joseledea.roomies` (widgets
  `com.joseledea.roomies.widgets`, Mac sync helper `com.joseledea.roomies.sync`), with the App Group
  `group.com.joseledea.roomies` and the iCloud container `iCloud.com.joseledea.roomies`. Installs a new app next
  to builds made under the old `local.limitbar` IDs, and starts with fresh synced data.

## Roomies V10

- **iPhone: Roomies Pro.** Free tracks up to 3 providers; Roomies Pro, a monthly auto-renewing subscription
  bought in the app through Apple (StoreKit 2), tracks every provider on the phone and in its widgets. Settings
  has Get Roomies Pro, Restore purchases and Manage subscription. `Companion/Roomies.storekit` lets you test
  purchases locally. Setup steps: `docs/selling.md`.
- **Mac: stays free.** No license check or paywall.
- **Acknowledgements** on both apps with LimitBar's MIT License (copyright dancik).

## Roomies V6 (iPhone)

- Track banked resets as thin, separate dashboard rows ordered by expiry. Enter one deadline, or paste and preview a batch. Rows are stored locally and do not alter provider quota, notifications, or widgets.

## 1.1.0

- **Usage view.** A **Limits | Usage** switch at the top of the panel. Usage shows, per service, the
  tokens and model calls of today or the last 7 days, a bar per day, and a line per model. Counted from
  the CLIs' own local records (Claude Code, Codex, Grok Build, Antigravity). They are read only while you
  look at Usage, incrementally. Nothing of a conversation is kept; the README lists exactly which files
  are read and what the index stores.
- `LimitBar --usage` prints the same numbers as JSON.
- **Gemini limits:** a Gemini model group nobody uses (0 %) is no longer listed under the one that binds,
  and a reset time is never cut off.

## 1.0.3

- **App icon.** LimitBar now has its own icon in Finder, Spotlight and Launchpad (it had the generic one).
- **Installs into `/Applications`**, where Spotlight and Launchpad find it. Before, it went to
  `~/Applications`, which Spotlight often does not index, so typing "LimitBar" found nothing. Any admin
  account can write to `/Applications` without a password (the same as a drag-and-drop install), so the
  installer still needs no `sudo`. A standard, non-admin account keeps getting `~/Applications`.
- **Upgrading from 1.0.2** moves the app: the copy in `~/Applications` is replaced by a link to the one in
  `/Applications`, so a Claude Code status line pointing at `~/Applications/LimitBar.app` keeps working.
- The installer and `--uninstall` only ever remove a real LimitBar bundle owned by your account (checked by
  bundle id and owner, again after moving it aside) or a link; anything else named `LimitBar.app` —
  including another account's copy in `/Applications` — is left alone and the install stops.
- `--uninstall` exits with an error when it could not remove everything.
- `LIMITBAR_PER_USER=1` keeps the app in `~/Applications` for those who do not want it in the shared
  `/Applications`.

## 1.0.2

- Recognise a signed-out Codex and Antigravity (shown as "Signed out", not as an error).

## 1.0.1

- Codex installed with npm works inside the sandbox.
- The installer checks build provenance only when the GitHub CLI is signed in (an unauthenticated `gh`
  no longer aborts the install).
- Clearer instructions for AI agents in INSTALL.md.

## 1.0.0

- First public release.
