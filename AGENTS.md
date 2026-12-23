<!-- shared-integration-workflow:v3 -->
## Canonical source and build handoff

- The team-owned GitHub default branch, `main`, is the sole source for new work. `integration` is retained for historical links but is not a second active workstream.
- Fetch the canonical branch before editing. Check the latest verified build, outstanding drafts and local handoffs for unreconciled work. Use a separate branch or worktree for experiments; never overwrite another agent's work or restart from an older seed.
- Before handoff, fetch again, incorporate newer accepted work, and run the affected checks. Promote the tested commit to `main` without rewriting history. Record the full commit, what passed, and what is still untested. Close a superseded PR only after its changes are verified on the canonical branch.
- For signed test builds, verify the build and installed version against the exact commit; preserve approved assets and prior behavior. For Roomies, use a `test/roomies-V<number>` tag for verified test builds; lowercase `v*` tags trigger the public release workflow.
- Keep user data, exports, credentials, signing assets and device logs out of Git. A source promotion or test tag is not a release or deployment.

<!-- working-rules:v1 start -->
## How to work

What I ask for in a prompt beats these rules. Where another section of a repository's `AGENTS.md` differs, that section wins.

**Take the whole job.** It includes running checks, committing, fixing what you broke, and merging to the main line and installing the test build where the repository allows it. Don't stop to ask for those. Make reversible choices yourself and name each in one line. Stop only for money, a public release, a live service, a message to someone else, deleting anything Git or a fresh download can't bring back, putting saved data at risk, or a fact only I have. Finish everything else first.

**Start and progress.** Open with one or two sentences: what you'll build and how you'll know it works. Update me when you start a major part, change the plan or launch something slow. Commit each working part, so a stopped session can resume from the last commit.

**When stuck.** After three different failed attempts at one problem, write down what you found, commit what works and move to the next part.

**Checks.**
- Small change (wording, color, spacing, one simple fix): one test that covers it, or a build and one look at the screen. No full suite, second round or reviewer.
- Anything bigger: run the tests for what you changed, once. Run the full suite once, at the end.
- Don't benchmark, compare old and new, or re-run passing tests unless I ask. New code or a merge is a reason to re-run. Doubt isn't.
- Check as much as you need for saved data, migrations, sync, signing, or a bug that's hard to reproduce.
- Check the thing I'll judge. If a passing check doesn't measure it, say so.
- Push to the main line only when the checks pass. Otherwise push your branch and write the failure in `HANDOFF.md`.
- Before installing over a build, find the commit it came from. If yours doesn't contain that commit, merge it first.
- Do what I asked. List other work worth doing at the end and leave it alone.

**New or redesigned things people will see** (screen, icon, page, render, 3D part, document):
1. Get it working end to end. That is a first draft.
2. Look at each state you changed at full size. List the worst faults by number and fix them. Keep behavior as it was.
3. Give a fresh subagent my request and the result, not your reasoning, and ask for a picky critique. Fix what it finds, look once more and stop. If you have no subagents, review from the request and the pictures alone, and say it wasn't a fresh review.

**Pictures.** If I describe something on a screen, capture that screen before changing it. On a marked-up picture, whatever isn't marked stays as it was. If something I said I attached isn't there, say so first and do the parts that don't need it.

**Think for yourself.** Another agent's summary, score or "done" is a claim, so check the part you depend on. Its objection isn't a stop: check it, then decide. If my request rests on a mistake, say so first, then do the parts that still hold.

**Finish** with what works now, what is still weak, what you couldn't check, and the one step that's mine, if any.
<!-- working-rules:v1 end -->

## Session handoff

- Start every session by reading [HANDOFF.md](HANDOFF.md) after this file.
- End every session by updating its top three sections and committing them with your work: **State** (version, branch, full commit, what passed, what failed, what was not tested), **Decisions** (settled, not to be reopened) and **Next** (one milestone and how to tell it is done). Replace stale lines, and keep those three sections readable in about a minute.
- Only one provider works on a branch at a time. Merge that branch to `main` before the next provider starts. If it can't be merged yet, say why in State.
