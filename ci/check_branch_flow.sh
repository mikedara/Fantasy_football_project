#!/bin/bash
# Enforces: branch off main -> PR into dev -> PR into main.
# Usage: check_branch_flow.sh <target branch> <pull request head commit>
set -euo pipefail
target="$1"
head="$2"

# Merge commits that exist only on dev. A branch cut from main has none of them.
dev_only="$(git rev-list --first-parent origin/main..origin/dev)"
mine="$(git rev-list "origin/main..$head")"
if [ -n "$dev_only" ] && grep -qxF -f <(echo "$dev_only") <(echo "$mine"); then
  echo "::error::This branch contains dev's history. Create your branch from main, not dev."
  exit 1
fi

if [ "$target" = "main" ] && ! git merge-base --is-ancestor "$head" origin/dev; then
  echo "::error::The latest commit on this branch is not in dev yet. Merge it into dev first, then re-run this check."
  exit 1
fi
echo "Branch flow OK"
