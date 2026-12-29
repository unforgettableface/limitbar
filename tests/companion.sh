#!/bin/bash
# The iPhone companion envelope (LimitBarKit contract v1) built from cache-file fixtures, exactly as the menu bar
# builds its outbox. No network, no iCloud, no account. Usage: tests/companion.sh <path to LimitBar.app>
# The fixtures are invented numbers. They are not called state*.json because .gitignore and leakcheck.sh refuse that name.
set -euo pipefail
APP="${1:?usage: tests/companion.sh <LimitBar.app>}"
BIN="$APP/Contents/MacOS/LimitBar"
F="$(cd "$(dirname "$0")" && pwd)/fixtures/companion"
OUT="$("$BIN" --export-envelope "$F/cache-cli.json" "$F/cache-web.json" --now 1796328000)"
fail=0
check() {
  if /usr/bin/python3 -c "import json,sys; d=json.loads(sys.argv[1]); P={p['id']:p for p in d['providers']}; sys.exit(0 if ($1) else 1)" "$OUT"; then
    echo "ok   $2"; else echo "FAIL $2"; fail=1; fi
}
check "d['schema']=='limitbar.quota' and d['version']==1 and d['origin']=='fixture'" "versioned header; test data is labelled fixture, never collector"
check "d['generatedAt']=='2026-12-03T20:00:00Z' and d['source']['name']=='Test Mac'" "generation time and source device"
check "[p['id'] for p in d['providers']]==['claude','codex','grok','muse','devin','duet']" "Mac's provider order; disabled providers left out; missing ones kept"
check "P['claude']['headlineWindowID']=='5-hour' and [w['id'] for w in P['claude']['windows']]==['5-hour','week']" "headline = menu bar window; stable window ids"
check "P['claude']['windows'][0]['period']=='fiveHour' and P['claude']['windows'][1]['period']=='week' and P['claude']['windows'][0]['usedPercent']==42" "periods and % used"
check "P['codex']['isCarriedOver'] and P['codex']['status']=='ok' and 'last known' in P['codex']['issue']" "failed refresh re-sends last good numbers, marked carried-over"
check "P['devin']['status']=='expired' and P['devin']['isCarriedOver'] and P['devin']['windows'][0]['usedPercent']==84" "expired session keeps last numbers, marked"
check "P['grok']['status']=='missing' and P['grok']['windows']==[] and P['grok']['kind']=='cli'" "missing CLI: status only"
check "P['muse']['windows'][0]['resetIsDateOnly'] and P['muse']['balances'][0]['value']=='9.8B tokens left' and P['muse']['kind']=='web'" "date-only reset and balances"
check "P['duet']['sharedWith']=='claude' and P['duet']['kind']=='shared' and P['duet']['windows'][0]['period']=='credit' and 'usedPercent' not in P['duet']['balances'][0]" "shared pool and promo credit; no % invented for a balance"
check "'plan' not in P['devin']" "empty plan is omitted, not an empty string"
# Nothing account-like can leave the Mac: only these keys exist anywhere in the payload.
check "set(k for p in d['providers'] for k in p) <= {'id','name','product','kind','status','plan','headlineWindowID','windows','balances','notes','measuredAt','issue','isCarriedOver','sharedWith','billingPoolID','bankedResets','promoExpiresAt','subscriptionRenewalAt','accountSlot','sharedBillingPool'}" "provider keys are the contract's only"
if grep -E -q 'auth1_|eyJ[A-Za-z0-9_-]{20}|Bearer |@[a-z0-9-]+\.[a-z]{2,}' <<<"$OUT"; then echo "FAIL token- or email-like string in the envelope"; fail=1; else echo "ok   no token- or email-like strings"; fi
[[ $fail == 0 ]] && echo "companion: all good" || { echo "companion: FAILED"; exit 1; }
