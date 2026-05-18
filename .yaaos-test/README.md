# yaaos test-PR generator

Local-only tooling to spin up bad-code PRs against this fork of umami for
testing the yaaos reviewer end-to-end. Not part of upstream umami.

## Usage

```bash
./.yaaos-test/make-bad-pr.sh
```

Each run:

1. Switches to `master` (or `BASE_BRANCH`) and pulls latest.
2. If `.last-run` exists from a previous run, closes that PR and deletes
   the branch locally + remotely. Non-fatal if the PR/branch were already
   cleaned up manually.
3. Creates a fresh timestamped branch (`yaaos-test/link-lookup-YYYYMMDD-HHMMSS`).
4. Applies `bad-patch.diff` — two new files with deliberately-bad code
   spanning all five yaaos-\* subagent categories (security, architecture,
   line-level, tests, docs).
5. Commits + pushes the branch.
6. Opens a PR with an innocent-looking description (so yaaos has to find
   the issues by reading the diff, not by being told).
7. Writes `.last-run` with the new branch + PR URL so the next run can
   clean up after itself.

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
