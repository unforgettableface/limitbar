#!/bin/bash
# The web providers (Muse, Devin) and Claude Duet, from sanitized fixtures: no network, no account, no web view.
# Each fixture is what the in-page script returns (tests/fixtures/web); `LimitBar --parse` turns it into the
# snapshot limitbar would keep. Usage: tests/web.sh <path to LimitBar.app>
set -euo pipefail
APP="${1:?usage: tests/web.sh <LimitBar.app>}"
BIN="$APP/Contents/MacOS/LimitBar"
F="$(cd "$(dirname "$0")" && pwd)/fixtures/web"
NOW=1796695200        # 2026-12-02 00:00 UTC: fixtures' resets are in the future
fail=0

# check <vendor> <fixture> <python expression over d (the parsed output)> <description> [extra args]
check() {
  local v="$1" fx="$2" expr="$3" what="$4"; shift 4
  local out
  out="$("$BIN" --parse "$v" "$F/$fx" "$@" --now "$NOW")"  # a test's own --now comes first and wins
  if /usr/bin/python3 -c "import json,sys; d=json.loads(sys.argv[1]); sys.exit(0 if ($expr) else 1)" "$out"; then
    echo "ok   $v/$fx: $what"
  else
    echo "FAIL $v/$fx: $what"; echo "$out" | head -40; fail=1
  fi
}
W='d["windows"]'

# --- Muse (muse.ai consumer app) ---
check muse muse-ok.json "d['state']=='ok' and d['bar']['used']==24 and d['bar']['short']=='w' and d['plan']=='Muse Free'" "weekly % is the headline, plan from the response"
check muse muse-ok.json "d['bar']['resetsAt']=='2026-12-09T02:38:51Z' and 'resetDateOnly' not in d['bar']" "reset is the verified timestamp"
check muse muse-ok.json "d['extras'][0]['label']=='Additional tokens' and d['extras'][0]['value']=='9.8B tokens left' and 1.0 < d['extras'][0]['used'] < 1.3" "additional tokens: balance and % used from balance/total"
check muse muse-zero.json "d['state']=='ok' and d['bar']['used']==0 and 'extras' not in d" "0 % is a reading, no balance invented"
check muse muse-full.json "d['bar']['used']==100 and d['bar']['resetsAt']=='2026-12-09T02:38:51Z' and 'This week: 0 tokens left' in d['notes']" "100 %, millisecond timestamp, paid-plan token note"
check muse muse-invalid.json "d['state']=='failed' and 'invalid' in d['error'] and $W==[]" "out-of-range % is rejected, not clamped"
check muse muse-missing-window.json "d['state']=='failed' and 'changed' in d['error']" "missing weekly window = changed structure"
check muse muse-dateonly.json "d['bar']['resetDateOnly']==True and d['bar']['resetsAt'].startswith('2026-12-0')" "date-only reset keeps date precision"
check muse muse-paid.json "d['plan']=='Muse Plus' and d['extras'][0]['value']=='\$4.00 left' and 'used' not in d['extras'][0]" "paid plan: name from response, balance without total has no %"
check muse muse-signedout.json "d['state']=='signedOut' and $W==[]" "never signed in = signed out"
check muse muse-signedout.json "d['state']=='expired' and d['bar']['used']==20 and d['measuredAt']=='2026-12-02T20:00:00Z'" "had a session = expired; last reading kept with its own time" --prev "$F/prev-muse-ok.json"
check muse muse-ratelimited.json "d['state']=='failed' and d['retryAfter']==900 and d['backoff']==[900,900,900,900]" "429 honours Retry-After"
check muse muse-ratelimited.json "d['state']=='ok' and d['bar']['used']==20 and 'last known' in d['error'] and d['measuredAt']=='2026-12-02T20:00:00Z'" "failure keeps last good values, marked, old time" --prev "$F/prev-muse-ok.json"
check muse muse-timeout.json "d['state']=='failed' and 'timed out' in d['error'] and d['backoff']==[300,600,1200,2400]" "timeout, exponential backoff"
check muse muse-network.json "d['state']=='failed' and 'reach' in d['error']" "network failure"
check muse muse-changed.json "d['state']=='failed' and 'changed' in d['error']" "action not found = changed site"
check muse muse-garbage.json "d['state']=='failed' and 'changed' in d['error']" "unparseable script result"

# --- Devin ---
check devin devin-ok.json "d['bar']['label']=='Week' and d['bar']['used']==62 and [w['label'] for w in $W]==['Week','Day'] and d['plan']=='Core'" "weekly headline, daily listed"
check devin devin-ok.json "d['bar']['resetsAt']=='2026-12-07T08:00:00Z' and $W[1]['resetsAt']=='2026-12-03T08:00:00Z'" "both reset timestamps"
check devin devin-ok.json "d['extras'][0]['label']=='Extra usage balance' and d['extras'][0]['value']=='\$12.40' and 'used' not in d['extras'][0]" "cents balance as dollars, no % without a total"
check devin devin-hidden-daily.json "[w['label'] for w in $W]==['Week']" "hide_daily_quota hides the daily window"
check devin devin-daily-hot.json "d['bar']['used']==40 and $W[1]['used']==95 and d['plan']=='Pro'" "daily ≥ 90 stays a secondary window (bar shows '!')"
check devin devin-full.json "d['bar']['used']==100 and $W[1]['used']==100" "100 %"
check devin devin-zero.json "d['bar']['used']==0 and $W[1]['used']==0" "0 %"
check devin devin-invalid.json "d['state']=='failed' and 'invalid' in d['error']" "out-of-range values rejected"
check devin devin-nested.json "d['bar']['used']==12 and d['plan']=='Team'" "nested window shape"
check devin devin-changed-shape.json "d['state']=='failed' and 'changed' in d['error']" "unknown shape = changed"
check devin devin-expired.json "d['state']=='signedOut'" "401 without a prior session = signed out"
check devin devin-noorg.json "d['state']=='failed' and 'organization' in d['error']" "organization guidance"
check devin devin-ratelimited-noheader.json "d['retryAfter']==3600" "429 without Retry-After waits an hour"

# --- Gemini App (consumer subscription; NOT the Antigravity `gemini` vendor) ---
check geminiapp geminiapp-ok.json "d['vendor']=='geminiapp' and d['bar']['label']=='5-hour' and d['bar']['used']==42 and [w['label'] for w in $W]==['5-hour','Week'] and $W[1]['used']==18 and d['plan']=='Google AI Pro'" "5-hour headline, week listed, plan from tier"
check geminiapp geminiapp-ok.json "d['bar']['resetsAt'].startswith('2026-12-02T05:30:00') and $W[1]['resetsAt']=='2026-12-08T00:00:00Z' and 'extras' not in d" "RFC 3339 resets (fractional seconds); no credits = no extra row"
check geminiapp geminiapp-zero.json "d['bar']['used']==0 and $W[1]['used']==0 and d['plan']=='Google AI Plus' and 'resetsAt' not in d['bar']" "0 % is a reading; no reset invented"
check geminiapp geminiapp-full.json "d['bar']['used']==100 and $W[1]['used']==95 and d['plan']=='Google AI Ultra'" "100 % and a hot weekly window (bar shows '!')"
check geminiapp geminiapp-missing-week.json "d['state']=='ok' and [w['label'] for w in $W]==['5-hour'] and any('Weekly' in n for n in d['notes'])" "missing weekly window is said, not invented"
check geminiapp geminiapp-changed.json "d['state']=='failed' and 'changed' in d['error']" "no pools = changed"
check geminiapp geminiapp-empty-pools.json "d['state']=='failed' and 'changed' in d['error']" "unknown pool types only = changed"
check geminiapp geminiapp-invalid.json "d['state']=='failed' and 'invalid' in d['error'] and $W==[]" "fraction above 1 rejected, not clamped"
check geminiapp geminiapp-gql-error.json "d['state']=='failed' and 'changed' in d['error']" "query rejected even after rediscovery"
check geminiapp geminiapp-signedout.json "d['state']=='signedOut' and $W==[]" "never signed in = signed out"
check geminiapp geminiapp-signedout.json "d['state']=='expired' and d['bar']['used']==30 and d['measuredAt']=='2026-12-02T20:00:00Z'" "session expired: last reading kept, marked, old time" --prev "$F/prev-geminiapp-ok.json"
check geminiapp geminiapp-network.json "d['state']=='failed' and 'reach' in d['error'] and d['backoff']==[300,600,1200,2400]" "network failure, backoff"
check geminiapp geminiapp-network.json "d['state']=='ok' and d['bar']['used']==30 and 'last known' in d['error'] and d['measuredAt']=='2026-12-02T20:00:00Z'" "stale: last good values kept with their own time" --prev "$F/prev-geminiapp-ok.json"
check geminiapp geminiapp-ratelimited.json "d['retryAfter']==1200" "429 honours Retry-After"
check geminiapp geminiapp-dateonly.json "$W[1]['resetDateOnly']==True and $W[1]['resetsAt']=='2026-12-08T00:00:00Z' and 'resetDateOnly' not in d['bar']" "date-only weekly reset stays a date"
check geminiapp geminiapp-credits.json "d['extras'][0]['label'].startswith('AI credits') and d['extras'][0]['used']==10 and $W[0]['used']==20 and len($W)==2" "AI credits secondary, Google's own %, never a window"
check geminiapp geminiapp-credits-nopct.json "d['extras'][0]['value']=='available' and 'used' not in d['extras'][0]" "credits without a fraction: no % invented"
check geminiapp geminiapp-tier1-credits.json "d['plan']=='Google AI Pro' and d['bar']['used']==39 and round($W[1]['used'],2)==8.59 and d['extras'][0]['value']=='1,250 credits left' and 'used' not in d['extras'][0]" "TIER1 = Pro (as lobner maps it); credit balance shown, no % invented"

# --- Claude Duet: Claude's pool, labelled shared ---
check duet claude-ok.json "d['vendor']=='duet' and d['sharedWith']=='claude' and d['bar']['used']==10 and d['plan']=='Pro' and 'not an extra allowance' in d['notes'][0]" "mirrors Claude, labelled shared"
END=1798790400   # 2027-01-01 08:00 UTC = just after Dec 31 2026 11:59 PM PT
check duet claude-ok.json "d['bar']['label']=='Duet' and 72 < d['bar']['used'] < 73 and [w['label'] for w in $W][0]=='Duet' and len($W)>1" "promo credit is the Duet headline, plan limits listed after" --promo "$F/duet-promo.json"
check duet claude-ok.json "d['extras'][0]['value']=='\$137.29 left of \$500' and 'Dec 31' in d['extras'][0]['footnote'] and d['bar']['resetsAt']=='2026-12-04T23:00:00Z'" "promo balance, weekly reset, end date" --promo "$F/duet-promo.json"
check duet claude-ok.json "d['bar']['label']=='Duet'" "still shown at Dec 31 11:59:59 PM PT" --promo "$F/duet-promo.json" --now $((END-1))
check duet claude-ok.json "d['bar']['label']!='Duet' and 'extras' not in d and not any('romotional' in n for n in d['notes'])" "retired automatically on Jan 1" --promo "$F/duet-promo.json" --now $END
check duet claude-ok.json "'extras' not in d and any('not readable yet' in n for n in d['notes'])" "no promo source: says so, invents nothing"
check duet claude-ok.json "not any('romotional' in n for n in d['notes'])" "no promo source after the end: nothing shown" --now $END
check duet claude-ok.json "'extras' not in d and d['bar']['label']!='Duet'" "balance above total is rejected" --promo "$F/duet-promo-invalid.json"
check duet claude-signedout.json "d['state']=='signedOut' and $W==[]" "Claude signed out → Duet unavailable"

# --- Claude Duet promotional credit from claude.ai's usage answer (shape seen live 2026-12-02) ---
pcheck() {  # pcheck <fixture> <expr> <what> [extra args]
  local fx="$1" expr="$2" what="$3"; shift 3
  local out; out="$("$BIN" --parse-duet-promo "$F/$fx" --claude "$F/claude-ok.json" "$@" --now "$NOW")"
  if /usr/bin/python3 -c "import json,sys; d=json.loads(sys.argv[1]); sys.exit(0 if ($expr) else 1)" "$out"; then echo "ok   duet-promo/$fx: $what"
  else echo "FAIL duet-promo/$fx: $what"; echo "$out" | head -40; fail=1; fi
}
pcheck duetpromo-ok.json "d['bar']['label']=='Duet' and round(d['bar']['used'])==73 and d['extras'][0]['value']=='\$137.29 left of \$500'" "live shape: 73 %, \$137.29 left of \$500 (matches the Duet page)"
pcheck duetpromo-ok.json "d['bar']['resetsAt']=='2026-12-04T23:00:00Z' and d['promo']['endsAt']=='2027-01-01T07:59:59Z'" "reset Fri 6 PM ET, ends Dec 31 11:59 PM PT"
pcheck duetpromo-ok.json "d['bar']['label']!='Duet' and 'extras' not in d" "retired after its own end time" --now 1798790399
pcheck duetpromo-none.json "d['read']=='none' and 'extras' not in d and any('none on this account' in n for n in d['notes'])" "account without the promotion"
pcheck duetpromo-notstarted.json "d['read']=='none' and 'extras' not in d" "promotion not started"
pcheck duetpromo-invalid.json "d['read']=='failed' and 'extras' not in d and any('invalid' in n for n in d['notes'])" "negative balance rejected"
pcheck duetpromo-changed.json "d['read']=='failed' and any('changed' in n for n in d['notes'])" "promo key missing = changed"
pcheck duetpromo-signedout.json "d['read']=='signedOut' and any('expired' in n for n in d['notes'])" "claude.ai session expired"
pcheck duetpromo-staleorg.json "d['read']=='staleOrg'" "cached organization no longer valid → rediscover"
pcheck duetpromo-ratelimited.json "d['read']=='failed' and any('rate limiting' in n for n in d['notes'])" "429"

# --- Grok Bot (first-party grok.com billing read) ---
check grokbot grokbot-ok.json "d['state']=='ok' and d['bar']['used']==42 and d['plan']=='SuperGrok' and len(d.get('resetCredits',[]))==1" "weekly %, plan label, banked resets"
check grokbot grokbot-ok.json "d.get('promoExpiresAt')=='2026-12-15T23:59:59Z' and d.get('subscriptionRenewalAt')=='2026-12-31T00:00:00Z' and d['bar']['resetsAt']=='2026-12-09T00:00:00Z'" "separates quota reset, trial credit expiry, and subscription renewal"
check grokbot grokbot-dashboard-ok.json "d['state']=='ok' and round(d['bar']['used'])==35 and d['plan']=='Grok Super' and d.get('billingPoolID')=='xai-unified' and any('18.50' in e['value'] for e in d.get('extras',[]))" "live dashboard API shape: individualUsed/individualLimit, protobuf reset, prepaid balance, xai-unified pool"
check grokbot grokbot-pooled.json "d['state']=='failed' and $W==[]" "pooled enterprise allowance without individual limit refuses fake 0% capacity"

# --- OpenRouter (prepaid multi-model credits) ---
check openrouter openrouter-ok.json "d['state']=='ok' and round(d['bar']['used'])==25 and any('37.50' in e['value'] for e in d.get('extras',[]))" "25% used with 37.50 left of 50.00"
check openrouter openrouter-zero.json "d['state']=='failed' and $W==[]" "zero total_credits refuses fake 0% available"

# --- no secret-looking strings can come out of a fixture run ---
if grep -R -l -E 'auth1_[A-Za-z0-9]{10}|eyJ[A-Za-z0-9_-]{20}|Bearer ' "$F" >/dev/null; then echo "FAIL fixtures hold a token-like string"; fail=1; else echo "ok   fixtures hold no token-like strings"; fi

[[ $fail == 0 ]] && echo "web: all good" || { echo "web: FAILED"; exit 1; }
