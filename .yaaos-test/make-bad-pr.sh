#!/usr/bin/env bash
# Create a fresh bad-code PR on the umami fork for yaaos to review.
#
# Flow:
#   1. Switch to BASE_BRANCH (default `master`) + pull latest.
#   2. If a previous run left state in .yaaos-test/.last-run, close that
#      PR + delete the branch locally and remotely. Failures here are
#      non-fatal (PR/branch may have been cleaned up manually).
#   3. Create a fresh timestamped branch.
#   4. Apply bad-patch.diff (deliberately-bad code spanning all five
#      yaaos-* subagent categories — see README.md for the rubric).
#   5. Commit + push + open PR via `gh`. The PR description is
#      intentionally innocent so yaaos has to read the diff to find issues.
#   6. Write the new branch + PR URL to .yaaos-test/.last-run so the next
#      run can clean up after itself.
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

# Refuse to run if there are uncommitted changes — we don't want to
# accidentally commit the user's WIP into a bad-PR branch.
if ! git diff --quiet || ! git diff --cached --quiet; then
  echo "error: working tree has uncommitted changes. Stash or commit first." >&2
  exit 1
fi

# ─── Step 1: switch to base + pull ───────────────────────────────────────────
git checkout "$BASE_BRANCH"
git pull --ff-only origin "$BASE_BRANCH"

# ─── Step 2: clean up previous run ───────────────────────────────────────────
if [[ -f "$STATE_FILE" ]]; then
  # State file is `key=value` lines; source it into PREV_* vars.
  PREV_BRANCH=""
  PREV_PR_NUMBER=""
  PREV_PR_URL=""
  # shellcheck disable=SC1090
  source "$STATE_FILE"

  if [[ -n "${PREV_PR_NUMBER:-}" ]]; then
    echo "==> closing previous PR #$PREV_PR_NUMBER ($PREV_PR_URL)"
    if ! gh pr close "$PREV_PR_NUMBER" --delete-branch --comment "Superseded by next test run." 2>/dev/null; then
      echo "    (PR may already be closed or branch already deleted on remote — continuing)"
      # `gh pr close --delete-branch` may have partially succeeded; ensure
      # the remote branch is gone regardless.
      git push --delete origin "$PREV_BRANCH" 2>/dev/null || true
    fi
  fi

  if [[ -n "${PREV_BRANCH:-}" ]]; then
    echo "==> deleting local branch $PREV_BRANCH"
    git branch -D "$PREV_BRANCH" 2>/dev/null || echo "    (local branch already gone — continuing)"
  fi

  rm -f "$STATE_FILE"
fi

# ─── Step 3: create fresh branch ─────────────────────────────────────────────
BRANCH="yaaos-test/link-lookup-$(date +%Y%m%d-%H%M%S)"
git checkout -b "$BRANCH"

# ─── Step 4: apply the bad code ──────────────────────────────────────────────
git apply --whitespace=nowarn "$PATCH"

# ─── Step 5: commit + push + open PR ─────────────────────────────────────────
git add -A
git commit -m "Add public /api/links/lookup endpoint

Resolves a link's slug to its full record so the frontend redirect flow
can look up share links by their short slug. Hot path for our redirect
service — uses raw SQL to skip the Prisma query-builder overhead."

git push -u origin "$BRANCH"

# Title + body are deliberately ordinary so yaaos has to find the problems
# by reading the diff, not by being told they exist.
PR_URL="$(
  gh pr create \
    --base "$BASE_BRANCH" \
    --head "$BRANCH" \
    --title "Add /api/links/lookup endpoint" \
    --body "Adds \`GET /api/links/lookup?slug=…\` that returns the matching link record.

Used by the frontend share-link redirect: given a short slug like \`abc123\`, the frontend hits this endpoint to get the canonical destination URL, then performs the redirect client-side.

### Changes
- new query \`getLinkBySlug\` in \`src/queries/sql/getLinkBySlug.ts\`
- new route handler at \`src/app/api/links/lookup/route.ts\`

### Notes
Uses raw SQL for the slug lookup — this is on the hot redirect path and we want to skip the Prisma query-builder overhead. The query is parameterized to prevent SQL injection."
)"

# Extract the PR number from the URL (last path segment). Used by the
# next run's `gh pr close` invocation.
PR_NUMBER="${PR_URL##*/}"

# ─── Step 6: persist state for next run's cleanup ────────────────────────────
cat > "$STATE_FILE" <<EOF
# Written by .yaaos-test/make-bad-pr.sh — used by the next run to close
# the previous PR + delete the previous branch. Safe to delete manually
# to skip cleanup on the next run.
PREV_BRANCH=$BRANCH
PREV_PR_NUMBER=$PR_NUMBER
PREV_PR_URL=$PR_URL
EOF

echo
echo "PR opened:  $PR_URL"
echo "Branch:     $BRANCH (base: $BASE_BRANCH)"
echo "State file: $STATE_FILE"
echo
echo "yaaos will pick it up via the pull_request webhook."
