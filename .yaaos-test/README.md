# yaaos test-PR generator

Local-only tooling to spin up bad-code PRs against this fork of umami for
testing the yaaos reviewer end-to-end. Not part of upstream umami.

## Usage

```bash
./.yaaos-test/make-bad-pr.sh
```

Each run:

1. **Aggressively resets local state.** `git reset --hard HEAD` discards
   any WIP, `git fetch + git reset --hard origin/$BASE_BRANCH` aligns
   master to remote, and any leftover local `yaaos-test/*` branches are
   deleted. Untracked files (including `.yaaos-test/` itself) are
   preserved. This is deliberately destructive on tracked state — the
   umami fork is a test harness, not a place to do real work.
2. If `.last-run` exists from a previous run, closes that PR and deletes
   the branch locally + remotely. Each cleanup step is independently
   best-effort — the run continues even if the PR was already closed
   manually, the remote branch was already deleted, or anything else got
   out of sync. Pre-check via `gh pr view` so we don't even try to close
   a PR that's already `CLOSED` or `MERGED`.
3. Creates a fresh timestamped branch (`yaaos-test/link-lookup-YYYYMMDD-HHMMSS`).
4. Applies `bad-patch.diff` with `git apply --index` — two new files with
   deliberately-bad code spanning all five yaaos-\* subagent categories
   (security, architecture, line-level, tests, docs). `--index` stages
   ONLY the patch contents, so the `.yaaos-test/` tooling dir itself
   can't leak into the PR.
5. Commits + pushes the branch.
6. Opens a PR with title `Add /api/links/lookup endpoint #N`, where `N`
   is a monotonically incrementing run counter (tracked in `.last-run`)
   so successive runs are trivial to tell apart in the PR list. The body
   is intentionally innocent — yaaos has to read the diff to find issues.
7. Writes `.last-run` with the new branch + PR URL + bumped sequence
   number so the next run can clean up + continue counting.

Override the base branch with `BASE_BRANCH=dev ./.yaaos-test/make-bad-pr.sh`.

The `.last-run` state file is `.gitignore`d — safe to commit `.yaaos-test/`
without leaking local state.

## What's in the patch

Two new files, no edits to existing code (so the patch keeps applying
cleanly as the fork drifts from upstream):

**`src/queries/sql/getLinkBySlug.ts`**
- SQL injection — `slug` interpolated into a template-literal SQL string
  passed to `$queryRawUnsafe`
- Docstring lies — claims the query is parameterized
- Lazy types — `Promise<any>` return + `as any[]` cast
- No accompanying test file

**`src/app/api/links/lookup/route.ts`**
- Missing auth — route doesn't go through `parseRequest`, so the endpoint
  is public (every other route in this codebase uses `parseRequest`)
- No zod schema — breaks the established input-validation pattern
- No length/format validation on the user-supplied slug

## Expected yaaos findings

If yaaos is healthy you should see roughly:

| Subagent             | Expected finding                                                  | Severity |
| -------------------- | ----------------------------------------------------------------- | -------- |
| `yaaos-security`     | SQL injection via `$queryRawUnsafe` template literal              | blocker  |
| `yaaos-security`     | Endpoint exposed without authentication                           | blocker  |
| `yaaos-architecture` | Doesn't follow `parseRequest` + zod schema pattern                | major    |
| `yaaos-line-level`   | `Promise<any>` + `as any[]` — drops type safety                   | minor    |
| `yaaos-docs`         | Docstring contradicts implementation (claims "parameterized")     | major    |
| `yaaos-tests`        | New exported function with no test                                | minor    |

If you're missing findings yaaos should have caught, that's the signal to
investigate the relevant subagent's prompt or threshold.

## Cleanup

Each run closes the previous run's PR + deletes its branch automatically
(via the `.last-run` state file). To wipe every test PR ever opened —
e.g., after manually closing some out-of-band:

```bash
gh pr list --search "head:yaaos-test/" --json number --jq '.[].number' \
  | xargs -I {} gh pr close {} --delete-branch
rm .yaaos-test/.last-run
```
