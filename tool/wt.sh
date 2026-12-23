#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# Copyright (c) 2026 InkNotes Contributors
set -euo pipefail

ACTION="${1:-}"
BRANCH="${2:-}"
BASE="${3:-main}"

REPO_ROOT="$(git rev-parse --show-toplevel)"
WT_ROOT="$(dirname "$REPO_ROOT")/inknotes-wt"

slugify() {
  echo "$1" | sed 's/[^a-zA-Z0-9._-]/-/g'
}

case "$ACTION" in
  new)
    [[ -n "$BRANCH" ]] || { echo "Uso: ./tool/wt.sh new <branch> [base]"; exit 1; }
    SLUG="$(slugify "$BRANCH")"
    TARGET_DIR="$WT_ROOT/$SLUG"
    mkdir -p "$WT_ROOT"

    if git show-ref --verify --quiet "refs/heads/$BRANCH"; then
      git worktree add "$TARGET_DIR" "$BRANCH"
    else
      git worktree add -b "$BRANCH" "$TARGET_DIR" "$BASE"
    fi

    if [[ -f "$REPO_ROOT/android/key.properties" ]]; then
      cp "$REPO_ROOT/android/key.properties" "$TARGET_DIR/android/key.properties"
    fi

    (cd "$TARGET_DIR" && flutter pub get)
    echo "Worktree pronto: $TARGET_DIR"
    ;;
  list)
    git worktree list
    ;;
  remove)
    [[ -n "$BRANCH" ]] || { echo "Uso: ./tool/wt.sh remove <branch>"; exit 1; }
    SLUG="$(slugify "$BRANCH")"
    git worktree remove "$WT_ROOT/$SLUG"
    ;;
  prune)
    git worktree prune -v
    ;;
  *)
    echo "Uso: ./tool/wt.sh {new|list|remove|prune} [branch] [base]"
    exit 1
    ;;
esac