<!-- shared-integration-workflow:v2 -->
## Shared build and GitHub workflow (Jose, Dec 11 2026)

- `main` on the team's own remote is the one line for this project. There is no separate integration branch.
- Before editing, fetch the remote and start from the latest `main` plus anything installed on Jose's devices that is not in it yet. Never build from an older seed.
- After each build that is installed on Jose's devices: fetch, merge the latest `main` into the work (never overwrite another agent's commits), confirm it still builds, then push straight to `main`. No pull request step is needed.
- Versions are whole numbers: every new installed build takes the next V number (V17, V18, ...). Set both MARKETING_VERSION and CURRENT_PROJECT_VERSION to that number, so the app shows it, and tag the pushed commit `V<number>` on GitHub. No 1.0 or 1.1 style versions.
- Keep the approved icon and earlier features; do not drop work to make a build compile. Never push credentials, private logs or test device data.
