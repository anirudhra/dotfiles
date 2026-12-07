#!/bin/bash
# (c) Anirudh Acharya 2025, 2026
# Update dotfiles repository and synchronize symlinks to user home
set -euo pipefail

DOTFILES_DIR="${DOTFILES_HOME:-$HOME}/dotfiles"

if [ ! -d "$DOTFILES_DIR" ]; then
  echo "Error: Dotfiles repository not found at '$DOTFILES_DIR'." >&2
  exit 1
fi

echo "==> Updating dotfiles repository..."
cd "$DOTFILES_DIR" || exit 1

current_branch="$(git rev-parse --abbrev-ref HEAD 2>/dev/null || echo "main")"
if [ "$current_branch" = "HEAD" ] || [ -z "$current_branch" ]; then
  current_branch="main"
fi

git fetch --depth=1 origin "$current_branch" 2>/dev/null || git fetch origin "$current_branch"

FORCE_RESET="${DOTFILES_FORCE_RESET:-0}"
if [ "${1:-}" = "--force" ] || [ "${1:-}" = "-f" ]; then
  FORCE_RESET=1
fi

if ! git pull --ff-only 2>/dev/null; then
  dirty="$(git status --porcelain --untracked-files=no 2>/dev/null || true)"
  is_shallow="$(git rev-parse --is-shallow-repository 2>/dev/null || echo false)"
  ahead=0
  if [ "$is_shallow" != "true" ]; then
    ahead="$(git rev-list --count "origin/${current_branch}..HEAD" 2>/dev/null || echo 0)"
  fi
  if [ "$FORCE_RESET" = "1" ] || { [ -z "$dirty" ] && [ "${ahead:-0}" -eq 0 ]; }; then
    echo "Notice: Fast-forward pull not possible on '$current_branch'. Resetting to origin/$current_branch..."
    git reset --hard "origin/$current_branch"
  else
    echo "Error: Refusing to reset '$DOTFILES_DIR' — local tracked changes or unpushed commits detected." >&2
    [ -n "$dirty" ] && printf '%s\n' "$dirty" >&2
    echo "Commit/stash/push your changes first, or re-run with --force / DOTFILES_FORCE_RESET=1 (Ansible: -e force=true)." >&2
    exit 1
  fi
fi

echo "==> Optimizing git repository storage..."
git reflog expire --expire=now --all 2>/dev/null || true
git prune --expire=now 2>/dev/null || true
git repack -a -d -f --depth=250 --window=250 2>/dev/null || git gc --prune=now 2>/dev/null || true

if command -v stow >/dev/null 2>&1 && [ -x "$DOTFILES_DIR/common/scripts/dotstow.sh" ]; then
  echo "==> Stowing dotfiles via dotstow.sh..."
  "$DOTFILES_DIR/common/scripts/dotstow.sh" --adopt
elif [ -x "$DOTFILES_DIR/common/scripts/dotsync.sh" ]; then
  echo "==> GNU Stow not found; synchronizing via dotsync.sh..."
  "$DOTFILES_DIR/common/scripts/dotsync.sh"
else
  echo "Error: Neither GNU Stow nor dotsync.sh is available." >&2
  exit 1
fi

echo "==> Dotfiles synchronization complete!"
