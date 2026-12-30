#!/bin/bash
# Builds and tests only the dbt models that changed since a commit.
# Usage: build_changed_models.sh <commit to compare with> <target> <dbt build options>
set -euo pipefail
base="$1"
target="$2"
shift 2

repo="$(git rev-parse --show-toplevel)"
old="$(mktemp -d)/repo"
state="$(mktemp -d)"

# Parse the project as it was at that commit, so dbt can tell what changed.
git -C "$repo" worktree add --quiet --detach "$old" "$base"
trap 'git -C "$repo" worktree remove --force "$old"' EXIT
(cd "$old/dbt" && dbt deps && dbt parse --target "$target" --target-path "$state")

cd "$repo/dbt"
dbt deps
dbt build --target "$target" --state "$state" "$@"
