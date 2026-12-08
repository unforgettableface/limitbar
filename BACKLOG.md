# Backlog

Planned work, not yet released. Shipped changes are in [CHANGELOG.md](CHANGELOG.md).

## Next release (together with Kiro)

- **Claude limit resets ("Fable reset · 2, all expire 9 Mar").** The Claude app shows free limit resets;
  LimitBar can't, because Claude Code doesn't receive them: the usage data Claude Code gets has the field
  (`cedar_ember.grants`), but it is empty for the CLI (`ineligible_reason: "surface"`), and `claude /usage`
  prints no resets. Until Claude Code gets them, say so in the Claude details ("limit resets are shown only in
  the Claude app"). When the CLI starts returning them, show "N free resets · next expires …" like Codex.
  Reading claude.ai with browser cookies is ruled out (no tokens, cookies or private APIs).

- **Kiro support.** Read Kiro's remaining credits through its own CLI (`kiro-cli chat --no-interactive
  "/usage"`, or its ACP mode), inside the same sandbox as the other CLIs — no tokens, cookies or private
  APIs. Requested in [#1](https://github.com/dancik/limitbar/issues/1). Copilot and Cursor wait until
  their CLIs report remaining quota.
- **Installer: overlapping installs.** Two installs running at the same time (for example an agent
  retrying while the first is still placing the app) can delete the previous LimitBar copy. Fix: place and
  restore with an exclusive rename that never nests into an existing folder, put the previous copy back on
  any failure after it was moved aside, and keep the temp folder until the new app is verified.
- **Installer: unrelated link at `~/Applications/LimitBar.app`.** When upgrading, a link there is replaced
  even if it points somewhere other than LimitBar (the link's target is never touched). Fix: replace the
  link only when it points to this LimitBar; otherwise leave it and stop.
- limitbar Grok (08.12): grok 2.0.5 renamed _x.ai/billing → _x.ai/account/usage (fixed, d44780d), but the usage call starts a background node from ~/.grok/runtime/<hash>/node/bin/node, and under cli.sb that spawn fails «Operation not permitted» even with process-exec(*) allowed on STATE/runtime. Next: find the denied operation (sandbox trace) or run grok's usage call outside the sandbox.
