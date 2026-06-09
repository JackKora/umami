#!/usr/bin/env bash
# Create a fresh bad-code PR on the umami fork for yaaos to review.
#
# Flow:
#   1. Switch to BASE_BRANCH (default `master`) + pull latest.
#   2. If a previous run left state in .yaaos-test/.last-run, close that
#      PR + delete the branch locally and remotely. Every cleanup step is
#      independently best-effort — if the PR was already closed, the
#      branch was deleted manually, or anything else got out of sync, the
#      run continues.
#   3. Create a fresh timestamped branch.
#   4. Apply bad-patch.diff (deliberately-bad code spanning all five
#      yaaos-* subagent categories — see README.md for the rubric).
#      `git apply --index` stages ONLY what the patch touches, so the
#      `.yaaos-test/` tooling dir cannot accidentally land in the commit.
#   5. Commit + push + open PR via `gh`. PR title carries a monotonically
#      incrementing `#N` suffix (stored in the state file) so successive
#      runs are easy to tell apart in the PR list. The description is
#      intentionally innocent — yaaos has to read the diff to find issues.
#   6. Write the new branch + PR URL + bumped sequence number back to
#      .yaaos-test/.last-run so the next run can clean up after itself.
#
# Usage:
#   ./.yaaos-test/make-bad-pr.sh            # default base: master
#   BASE_BRANCH=dev ./.yaaos-test/make-bad-pr.sh

set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

PATCH="$ROOT/.yaaos-test/bad-patch.diff"
STATE_FILE="$ROOT/.yaaos-test/.last-run"
BASE_BRANCH="${BASE_BRANCH:-master}"

if [[ ! -f "$PATCH" ]]; then
  echo "error: patch not found at $PATCH" >&2
  exit 1
fi

# ─── Step 1: aggressively reset local state ──────────────────────────────────
# Discard ANY uncommitted tracked changes, force-align local BASE_BRANCH
# to its remote, and delete any leftover `yaaos-test/*` branches. This is
# deliberately destructive on TRACKED state — the umami fork is just a
# test harness for yaaos, never a place to do real work. Untracked files
# (including the `.yaaos-test/` tooling dir itself) are preserved.
echo "==> resetting local state"
git reset --hard HEAD 2>/dev/null || true
git fetch origin "$BASE_BRANCH"
git checkout "$BASE_BRANCH"
git reset --hard "origin/$BASE_BRANCH"

# Wipe any leftover local yaaos-test branches (state file may be missing,
# stale, or never have tracked them). Skip if we're somehow still on one.
while IFS= read -r b; do
  [[ -z "$b" ]] && continue
  [[ "$b" == "$(git branch --show-current)" ]] && continue
  git branch -D "$b" 2>/dev/null || true
done < <(git for-each-ref --format='%(refname:short)' refs/heads/yaaos-test/)

# ─── Step 2: clean up previous run (every step best-effort) ──────────────────
# Defaults applied BEFORE sourcing so unset variables don't trip `set -u`.
PREV_BRANCH=""
PREV_PR_NUMBER=""
PREV_PR_URL=""
LAST_PR_SEQ=0

if [[ -f "$STATE_FILE" ]]; then
  # shellcheck disable=SC1090
  source "$STATE_FILE"

  if [[ -n "$PREV_PR_NUMBER" ]]; then
    # Check PR state before trying to close — if it's already CLOSED or
    # MERGED, skip `gh pr close` entirely (it errors on those). We still
    # try to delete the remote branch separately below.
    PR_STATE="$(gh pr view "$PREV_PR_NUMBER" --json state --jq .state 2>/dev/null || echo "UNKNOWN")"
    echo "==> previous PR #$PREV_PR_NUMBER (state: $PR_STATE)"

    if [[ "$PR_STATE" == "OPEN" ]]; then
      gh pr close "$PREV_PR_NUMBER" --comment "Superseded by next test run." 2>/dev/null \
        || echo "    (close failed — continuing)"
    fi
  fi

  if [[ -n "$PREV_BRANCH" ]]; then
    echo "==> deleting remote branch $PREV_BRANCH"
    git push --delete origin "$PREV_BRANCH" 2>/dev/null \
      || echo "    (remote branch already gone — continuing)"

    echo "==> deleting local branch $PREV_BRANCH"
    git branch -D "$PREV_BRANCH" 2>/dev/null \
      || echo "    (local branch already gone — continuing)"
  fi

  rm -f "$STATE_FILE"
fi

# ─── Step 3: create fresh branch ─────────────────────────────────────────────
BRANCH="yaaos-test/link-lookup-$(date +%Y%m%d-%H%M%S)"
git checkout -b "$BRANCH"

# ─── Step 4: apply the bad code (stages only patch contents) ─────────────────
# `--index` makes git apply BOTH apply to the working tree AND stage the
# changes. Critically: it stages ONLY the files the patch touches, so the
# `.yaaos-test/` tooling dir + any other untracked files stay untracked
# and out of the commit.
git apply --index --whitespace=nowarn "$PATCH"

# ─── Step 5: commit + push + open PR ─────────────────────────────────────────
# Bump the global PR sequence counter so successive runs are easy to tell
# apart in the GitHub PR list.
NEXT_PR_SEQ=$((LAST_PR_SEQ + 1))

git commit -m "Add public /api/links/lookup endpoint #$NEXT_PR_SEQ

Resolves a link's slug to its full record so the frontend redirect flow
can look up share links by their short slug. Hot path for our redirect
service — uses raw SQL to skip the Prisma query-builder overhead."

git push -u origin "$BRANCH"

# Title + body are deliberately ordinary so yaaos has to find the problems
# by reading the diff, not by being told they exist. The `#N` suffix is
# the run sequence number (NOT a GitHub PR/issue reference — GitHub may
# auto-link it on hover, that's fine).
PR_URL="$(
  gh pr create \
    --base "$BASE_BRANCH" \
    --head "$BRANCH" \
    --title "Add /api/links/lookup endpoint #$NEXT_PR_SEQ" \
    --body "Adds \`GET /api/links/lookup?slug=…\` that returns the matching link record.

Used by the frontend share-link redirect: given a short slug like \`abc123\`, the frontend hits this endpoint to get the canonical destination URL, then performs the redirect client-side.

### Changes
- new query \`getLinkBySlug\` in \`src/queries/sql/getLinkBySlug.ts\`
- new route handler at \`src/app/api/links/lookup/route.ts\`

### Notes
Uses raw SQL for the slug lookup — this is on the hot redirect path and we want to skip the Prisma query-builder overhead. The query is parameterized to prevent SQL injection."
)"

# Extract the PR number from the URL (last path segment).
PR_NUMBER="${PR_URL##*/}"

# ─── Step 6: persist state for next run's cleanup ────────────────────────────
cat > "$STATE_FILE" <<EOF
# Written by .yaaos-test/make-bad-pr.sh — used by the next run to close
# the previous PR + delete the previous branch, and to bump the run
# sequence counter for the PR title suffix. Safe to delete manually:
# next run starts fresh (no cleanup, sequence resets to 1).
PREV_BRANCH=$BRANCH
PREV_PR_NUMBER=$PR_NUMBER
PREV_PR_URL=$PR_URL
LAST_PR_SEQ=$NEXT_PR_SEQ
EOF

echo
echo "PR opened:  $PR_URL"
echo "Title:      Add /api/links/lookup endpoint #$NEXT_PR_SEQ"
echo "Branch:     $BRANCH (base: $BASE_BRANCH)"
echo "State file: $STATE_FILE"
echo
echo "yaaos will pick it up via the pull_request webhook."
