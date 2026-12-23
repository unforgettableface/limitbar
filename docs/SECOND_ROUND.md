# Second round: Roomies

Use this after a first version works and before calling it done. In Claude Code, `/round2` runs it. In any other tool, paste the prompt at the bottom. If a prompt brings its own judging list, that one comes first.

## Judged on

1. One glance says how much is left and when it comes back, for every provider.
2. The number on screen is the number on the provider's own page. When it isn't fresh, it says so.
3. When something needs the person, there is one obvious button, with the right word on it.
4. The Mac and iPhone apps tell the same story.

## States to look at

Look at the ones your change touches. Do all of them only when I say "whole app".

- Each provider: signed in, signed out, session expired, no data yet, stale, at the limit, just reset.
- Two limits for one provider with different reset times. A reset time that is already past.
- The Mac menu bar, the dropdown, settings, the iPhone dashboard, both widget sizes, and the paywall.
- Sync: Mac asleep, iPhone offline, and an iPhone on an older version.
- Light and dark, longest provider name, largest text size.

## Must stay the same

Upstream's internal names and notice, the tag rules in AGENTS.md, no cookies or private APIs, and existing settings.

## Prompt

```
Second round on Roomies. Read AGENTS.md, HANDOFF.md and docs/SECOND_ROUND.md.

For each provider, put the app's reading beside the picture of that provider's own usage page that I attached, and tell me every number, unit or reset time that doesn't match up. If I attached none, use sample data and say the real numbers weren't compared.

Then capture each listed state the latest work touched on Mac and iPhone and open each picture at full size. Number the ten worst faults, worst first. A wrong or silently stale number comes before anything about looks. An expired sign-in must offer "Sign in", never only "Sign out". Fix from the top.

Have a reviewer who hasn't seen your work read each picture and say how much is left, when it resets, and whether anything needs doing. Every wrong answer is a fault. Fix those and stop.

Run the tests for what you changed once and both suites once at the end. Push only to this fork. Finish with before and after pictures, what is still weak, and what you couldn't compare.
```
