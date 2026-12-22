<!-- shared-integration-workflow:v3 -->
## Canonical source and build handoff

- The team-owned GitHub default branch, `main`, is the sole source for new work. `integration` is retained for historical links but is not a second active workstream.
- Fetch the canonical branch before editing. Check the latest verified build, outstanding drafts and local handoffs for unreconciled work. Use a separate branch or worktree for experiments; never overwrite another agent's work or restart from an older seed.
- Before handoff, fetch again, incorporate newer accepted work, and run the affected checks. Promote the tested commit to `main` without rewriting history. Record the full commit, what passed, and what is still untested. Close a superseded PR only after its changes are verified on the canonical branch.
- For signed test builds, verify the build and installed version against the exact commit; preserve approved assets and prior behavior. For Roomies, use a `test/roomies-V<number>` tag for verified test builds; lowercase `v*` tags trigger the public release workflow.
- Keep user data, exports, credentials, signing assets and device logs out of Git. A source promotion or test tag is not a release or deployment.

## Session handoff

- Start every session by reading [HANDOFF.md](HANDOFF.md) after this file.
- End every session by updating its top three sections and committing them with your work: **State** (version, branch, full commit, what passed, what failed, what was not tested), **Decisions** (settled, not to be reopened) and **Next** (one milestone and how to tell it is done). Replace stale lines, and keep those three sections readable in about a minute.
- Only one provider works on a branch at a time. Merge that branch to `main` before the next provider starts. If it can't be merged yet, say why in State.
