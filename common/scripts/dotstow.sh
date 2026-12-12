#!/usr/bin/env bash
# (c) Anirudh Acharya
# Unified, OS/distro-aware GNU Stow manager for ~/dotfiles
# Compatible with Bash 3.2+ (macOS) and Bash 5+ (Linux)
set -euo pipefail

DOTFILES_DIR="${DOTFILES_DIR:-${DOTFILES_HOME:-$HOME}/dotfiles}"
TARGET_DIR="${DOTFILES_TARGET:-$HOME}"
LOCAL_CONFIG="${DOTFILES_LOCAL_CONFIG:-$HOME/.dotfiles.local}"

# Known Stow packages in repo (order matters only for display)
ALL_PACKAGES=(home nvim omarchy linux-desktop pipewire terminals thinkpadt480s)

usage() {
  cat <<'EOF'
Usage: dotstow.sh [OPTIONS]

OS/distro-aware GNU Stow wrapper for ~/dotfiles.

Options:
  --list                Show detected platform, resolved packages, and ignore rules
  --print-packages      Print resolved package names (space-separated) and exit
  -n, --dry-run         Preview stow actions without modifying anything
  -D, --delete          Unstow resolved packages from target
  --adopt               Adopt conflicting target files and restore repo copies
                        (requires a clean git tree for safety)
  --backup              Back up conflicting non-symlink files before stowing
  --packages "P1 P2"    Override full package list
  --with PKG            Include an extra package (repeatable)
  --without PKG         Exclude a package (repeatable)
  --ignore REGEX        Skip paths matching Stow regex (repeatable)
  --no-prune            Skip removing broken symlinks pointing into dotfiles
  -v, --verbose         Increase stow verbosity
  -h, --help            Show this help

Per-machine persistent overrides (~/.dotfiles.local):
  DOTFILES_PACKAGES="home omarchy pipewire"     # full override
  DOTFILES_EXTRA_PACKAGES="terminals"           # add packages
  DOTFILES_SKIP_PACKAGES="nvim"                 # skip packages
  DOTFILES_IGNORE_REGEX="^\.config/tmux(/|$)"   # skip paths inside packages
                                                # (use newlines for multiple regexes)
EOF
}

detect_platform() {
  local uname_s
  uname_s="$(uname -s 2>/dev/null || echo unknown)"

  if [ "$uname_s" = "Darwin" ]; then
    echo "macos"
    return
  fi

  if [ "$uname_s" = "Linux" ]; then
    if command -v omarchy >/dev/null 2>&1 || [ -d /usr/share/omarchy ]; then
      echo "omarchy"
      return
    fi

    if [ -n "${DISPLAY:-}" ] || [ -n "${WAYLAND_DISPLAY:-}" ] || \
       [ -n "${XDG_CURRENT_DESKTOP:-}" ] || \
       [ -d /usr/share/xsessions ] || [ -d /usr/share/wayland-sessions ]; then
      echo "linux-desktop"
      return
    fi

    echo "linux-server"
    return
  fi

  echo "generic"
}

default_packages_for_platform() {
  case "$1" in
    omarchy)
      echo "home omarchy pipewire"
      ;;
    macos)
      echo "home nvim terminals"
      ;;
    linux-desktop)
      echo "home nvim linux-desktop pipewire terminals"
      ;;
    linux-server)
      echo "home nvim"
      ;;
    *)
      echo "home"
      ;;
  esac
}

array_contains() {
  local needle="$1"
  shift
  local item
  for item in "$@"; do
    if [ "$item" = "$needle" ]; then
      return 0
    fi
  done
  return 1
}

# Load optional per-machine overrides before parsing CLI flags (CLI wins)
if [ -r "$LOCAL_CONFIG" ]; then
  # shellcheck disable=SC1090
  . "$LOCAL_CONFIG"
fi

MODE="restow"
DRY_RUN=0
ADOPT=0
BACKUP_CONFLICTS=0
PRUNE_DEAD=1
VERBOSE=1
CLI_PACKAGES=""
CLI_WITH=()
CLI_WITHOUT=()
CLI_IGNORES=()

while [ $# -gt 0 ]; do
  case "$1" in
    --list)
      MODE="list"
      shift
      ;;
    --print-packages)
      MODE="print-packages"
      shift
      ;;
    -n|--dry-run)
      DRY_RUN=1
      shift
      ;;
    -D|--delete)
      MODE="delete"
      shift
      ;;
    --adopt)
      ADOPT=1
      shift
      ;;
    --backup)
      BACKUP_CONFLICTS=1
      shift
      ;;
    --packages)
      CLI_PACKAGES="${2:-}"
      shift 2
      ;;
    --with)
      CLI_WITH+=("${2:-}")
      shift 2
      ;;
    --without)
      CLI_WITHOUT+=("${2:-}")
      shift 2
      ;;
    --ignore)
      CLI_IGNORES+=("${2:-}")
      shift 2
      ;;
    --no-prune)
      PRUNE_DEAD=0
      shift
      ;;
    -v|--verbose)
      VERBOSE=2
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "Error: Unknown option '$1' (see --help)" >&2
      exit 1
      ;;
  esac
done

if [ ! -d "$DOTFILES_DIR" ]; then
  echo "Error: Dotfiles directory not found at '$DOTFILES_DIR'" >&2
  exit 1
fi

PLATFORM="$(detect_platform)"

# Build base package list: CLI --packages > DOTFILES_PACKAGES > platform default
raw_packages=""
if [ -n "$CLI_PACKAGES" ]; then
  raw_packages="$CLI_PACKAGES"
elif [ -n "${DOTFILES_PACKAGES:-}" ]; then
  raw_packages="$DOTFILES_PACKAGES"
else
  raw_packages="$(default_packages_for_platform "$PLATFORM")"
fi

RESOLVED_PACKAGES=()
# shellcheck disable=SC2086
for pkg in $raw_packages; do
  if [ -d "$DOTFILES_DIR/$pkg" ]; then
    if [ "${#RESOLVED_PACKAGES[@]}" -eq 0 ] || ! array_contains "$pkg" "${RESOLVED_PACKAGES[@]}"; then
      RESOLVED_PACKAGES+=("$pkg")
    fi
  else
    echo "Warning: Package directory '$DOTFILES_DIR/$pkg' does not exist; skipping." >&2
  fi
done

# Apply extra packages (env + CLI)
# shellcheck disable=SC2086
for pkg in ${DOTFILES_EXTRA_PACKAGES:-} "${CLI_WITH[@]+${CLI_WITH[@]}}"; do
  [ -n "$pkg" ] || continue
  if [ -d "$DOTFILES_DIR/$pkg" ]; then
    if [ "${#RESOLVED_PACKAGES[@]}" -eq 0 ] || ! array_contains "$pkg" "${RESOLVED_PACKAGES[@]}"; then
      RESOLVED_PACKAGES+=("$pkg")
    fi
  else
    echo "Warning: Requested extra package '$pkg' not found in '$DOTFILES_DIR'; skipping." >&2
  fi
done

# Apply skipped packages (env + CLI)
SKIP_LIST=()
# shellcheck disable=SC2086
for pkg in ${DOTFILES_SKIP_PACKAGES:-} "${CLI_WITHOUT[@]+${CLI_WITHOUT[@]}}"; do
  [ -n "$pkg" ] && SKIP_LIST+=("$pkg")
done

if [ "${#SKIP_LIST[@]}" -gt 0 ] && [ "${#RESOLVED_PACKAGES[@]}" -gt 0 ]; then
  FILTERED=()
  for pkg in "${RESOLVED_PACKAGES[@]}"; do
    if ! array_contains "$pkg" "${SKIP_LIST[@]}"; then
      FILTERED+=("$pkg")
    fi
  done
  RESOLVED_PACKAGES=("${FILTERED[@]+${FILTERED[@]}}")
fi

# Collect ignore regexes (env newline-separated + CLI)
IGNORE_LIST=()
if [ -n "${DOTFILES_IGNORE_REGEX:-}" ]; then
  while IFS= read -r rx; do
    [ -n "$rx" ] && IGNORE_LIST+=("$rx")
  done <<EOF
$DOTFILES_IGNORE_REGEX
EOF
fi
if [ "${#CLI_IGNORES[@]}" -gt 0 ]; then
  for rx in "${CLI_IGNORES[@]}"; do
    [ -n "$rx" ] && IGNORE_LIST+=("$rx")
  done
fi

if [ "$MODE" = "print-packages" ]; then
  if [ "${#RESOLVED_PACKAGES[@]}" -gt 0 ]; then
    printf '%s\n' "${RESOLVED_PACKAGES[*]}"
  fi
  exit 0
fi

if [ "$MODE" = "list" ]; then
  echo "Dotfiles dir : $DOTFILES_DIR"
  echo "Target dir   : $TARGET_DIR"
  echo "Platform     : $PLATFORM"
  echo "Local config : $LOCAL_CONFIG ($( [ -r "$LOCAL_CONFIG" ] && echo loaded || echo none ))"
  echo "All packages : ${ALL_PACKAGES[*]}"
  echo "Selected     : ${RESOLVED_PACKAGES[*]:-(none)}"
  if [ "${#IGNORE_LIST[@]}" -gt 0 ]; then
    echo "Ignore regex :"
    for rx in "${IGNORE_LIST[@]}"; do
      echo "  - $rx"
    done
  fi
  exit 0
fi

if ! command -v stow >/dev/null 2>&1; then
  echo "Error: GNU Stow is not installed." >&2
  exit 1
fi

if [ "${#RESOLVED_PACKAGES[@]}" -eq 0 ]; then
  echo "No packages selected; nothing to do."
  exit 0
fi

# Ensure ~/.ssh is a real 0700 directory so SSH never writes keys/known_hosts into dotfiles
ensure_ssh_dir() {
  if [ -L "$TARGET_DIR/.ssh" ]; then
    echo "Warning: $TARGET_DIR/.ssh is a folded symlink; unfolding into a real 0700 directory..."
    local link_target
    link_target="$(readlink "$TARGET_DIR/.ssh" 2>/dev/null || true)"
    rm "$TARGET_DIR/.ssh"
    mkdir -m 0700 "$TARGET_DIR/.ssh"
    case "$link_target" in
      *dotfiles/*/.ssh)
        local src_ssh="$DOTFILES_DIR/home/.ssh"
        if [ -d "$src_ssh" ]; then
          local item base
          for item in "$src_ssh"/*; do
            [ -e "$item" ] || continue
            base="$(basename "$item")"
            [ "$base" = "config" ] && continue
            mv "$item" "$TARGET_DIR/.ssh/$base"
          done
        fi
        ;;
    esac
  elif [ ! -d "$TARGET_DIR/.ssh" ]; then
    mkdir -m 0700 "$TARGET_DIR/.ssh"
  fi
}

# Prune broken symlinks under $TARGET_DIR pointing into dotfiles/
prune_dead_symlinks() {
  local dotfiles_real
  dotfiles_real="$(cd "$DOTFILES_DIR" && pwd -P)"
  while IFS= read -r link; do
    [ -n "$link" ] || continue
    local raw_target
    raw_target="$(readlink "$link" 2>/dev/null || true)"
    case "$raw_target" in
      *"dotfiles/"*|"$dotfiles_real/"*)
        if [ ! -e "$link" ]; then
          if [ "$DRY_RUN" -eq 1 ]; then
            echo "[dry-run] Would remove dead symlink: $link -> $raw_target"
          else
            echo "Removing dead symlink: $link -> $raw_target"
            rm -f "$link"
          fi
        fi
        ;;
    esac
  done < <(
    find "$TARGET_DIR" -maxdepth 4 \
      \( -name ".cache" -o -name "node_modules" -o -name ".cargo" -o -name ".rustup" \
         -o -name ".git" -o -name ".mozilla" -o -name "Downloads" -o -name "Trash" \) -prune \
      -o -type l -print 2>/dev/null
  )
}

# Back up any regular files in $TARGET_DIR that conflict with files in selected packages
backup_conflicting_targets() {
  local stamp pkg rel dest
  stamp="$(date +%Y%m%d_%H%M%S)"
  for pkg in "${RESOLVED_PACKAGES[@]}"; do
    while IFS= read -r rel; do
      [ -n "$rel" ] || continue
      rel="${rel#./}"
      dest="$TARGET_DIR/$rel"
      if [ -e "$dest" ] && [ ! -L "$dest" ]; then
        if [ "$DRY_RUN" -eq 1 ]; then
          echo "[dry-run] Would back up conflict: $dest -> ${dest}.bak.${stamp}"
        else
          echo "Backing up conflicting file: $dest -> ${dest}.bak.${stamp}"
          mv "$dest" "${dest}.bak.${stamp}"
        fi
      fi
    done < <(cd "$DOTFILES_DIR/$pkg" && find . -type f 2>/dev/null)
  done
}

# Build common stow arguments.
# All packages use --no-folding by default (prevents ~/.ssh, ~/.config, etc. from folding).
# Exception: the `omarchy` package needs folded theme directories (inside real ~/.config/omarchy/themes/)
# because `omarchy-theme-set` runs `cp -r` into ~/.local/state/omarchy/current/next-theme/,
# which breaks relative per-file symlinks copied to a different directory depth.
BASE_STOW_ARGS=(--verbose="$VERBOSE" --dir="$DOTFILES_DIR" --target="$TARGET_DIR")
if [ "$DRY_RUN" -eq 1 ]; then
  BASE_STOW_ARGS+=(--simulate)
fi
if [ "${#IGNORE_LIST[@]}" -gt 0 ]; then
  for rx in "${IGNORE_LIST[@]}"; do
    BASE_STOW_ARGS+=("--ignore=$rx")
  done
fi

NOFOLD_PACKAGES=()
FOLD_PACKAGES=()
for pkg in "${RESOLVED_PACKAGES[@]}"; do
  if [ "$pkg" = "omarchy" ]; then
    FOLD_PACKAGES+=("$pkg")
  else
    NOFOLD_PACKAGES+=("$pkg")
  fi
done

run_stow_group() {
  local fold_mode="$1"
  local action="$2"
  shift 2
  local pkgs=("$@")
  [ "${#pkgs[@]}" -gt 0 ] || return 0

  local args=("${BASE_STOW_ARGS[@]}")
  if [ "$fold_mode" = "nofold" ]; then
    args+=(--no-folding)
  fi

  if [ "$fold_mode" = "fold" ] && [ "$action" = "--restow" ] && [ "$DRY_RUN" -eq 0 ]; then
    # Separate delete + empty-subdir cleanup + stow ensures theme dirs fold cleanly
    stow "${args[@]}" --delete "${pkgs[@]}"
    if [ -d "$TARGET_DIR/.config/omarchy/themes" ]; then
      find "$TARGET_DIR/.config/omarchy/themes" -mindepth 1 -depth -type d -empty -delete 2>/dev/null || true
    fi
    stow "${args[@]}" --stow "${pkgs[@]}"
  elif [ "$action" = "--adopt" ]; then
    stow "${args[@]}" --stow --adopt "${pkgs[@]}"
  else
    stow "${args[@]}" "$action" "${pkgs[@]}"
  fi
}

if [ "$MODE" = "delete" ]; then
  echo "==> Unstowing packages (${PLATFORM}): ${RESOLVED_PACKAGES[*]}"
  run_stow_group "nofold" "--delete" "${NOFOLD_PACKAGES[@]+${NOFOLD_PACKAGES[@]}}"
  run_stow_group "fold" "--delete" "${FOLD_PACKAGES[@]+${FOLD_PACKAGES[@]}}"
  exit 0
fi

# Preserve pre-existing non-symlink ~/.gitconfig into ~/.gitconfig.local before stowing home
if array_contains "home" "${RESOLVED_PACKAGES[@]}"; then
  if [ "$DRY_RUN" -eq 0 ] && [ -f "$TARGET_DIR/.gitconfig" ] && [ ! -L "$TARGET_DIR/.gitconfig" ] && [ ! -f "$TARGET_DIR/.gitconfig.local" ]; then
    cp -p "$TARGET_DIR/.gitconfig" "$TARGET_DIR/.gitconfig.local" 2>/dev/null || true
  fi
  if [ "$DRY_RUN" -eq 0 ]; then
    ensure_ssh_dir
  fi
fi

# Ensure ~/.config/omarchy/themes exists as a real directory so only the theme subfolder folds
if [ "${#FOLD_PACKAGES[@]}" -gt 0 ] && [ "$DRY_RUN" -eq 0 ]; then
  mkdir -p "$TARGET_DIR/.config/omarchy/themes"
fi

if [ "$PRUNE_DEAD" -eq 1 ]; then
  prune_dead_symlinks
fi

if [ "$BACKUP_CONFLICTS" -eq 1 ]; then
  backup_conflicting_targets
fi

echo "==> Stowing packages (${PLATFORM}): ${RESOLVED_PACKAGES[*]}"

if [ "$ADOPT" -eq 1 ]; then
  if [ "$DRY_RUN" -eq 1 ]; then
    run_stow_group "nofold" "--adopt" "${NOFOLD_PACKAGES[@]+${NOFOLD_PACKAGES[@]}}"
    run_stow_group "fold" "--adopt" "${FOLD_PACKAGES[@]+${FOLD_PACKAGES[@]}}"
    exit 0
  fi

  # Safety check: refuse `git restore` if selected packages already have uncommitted tracked edits
  dirty=""
  if command -v git >/dev/null 2>&1 && [ -d "$DOTFILES_DIR/.git" ]; then
    dirty="$(git -C "$DOTFILES_DIR" status --porcelain --untracked-files=no -- "${RESOLVED_PACKAGES[@]}" 2>/dev/null || true)"
  fi

  if [ -n "$dirty" ]; then
    echo "Error: Refusing --adopt because the dotfiles repo has uncommitted changes in: ${RESOLVED_PACKAGES[*]}" >&2
    echo "Commit/stash your changes first, or re-run with --backup instead of --adopt." >&2
    exit 1
  fi

  run_stow_group "nofold" "--adopt" "${NOFOLD_PACKAGES[@]+${NOFOLD_PACKAGES[@]}}"
  run_stow_group "fold" "--adopt" "${FOLD_PACKAGES[@]+${FOLD_PACKAGES[@]}}"
  if command -v git >/dev/null 2>&1 && [ -d "$DOTFILES_DIR/.git" ]; then
    git -C "$DOTFILES_DIR" restore -- "${RESOLVED_PACKAGES[@]}"
  fi
  run_stow_group "nofold" "--restow" "${NOFOLD_PACKAGES[@]+${NOFOLD_PACKAGES[@]}}"
  run_stow_group "fold" "--restow" "${FOLD_PACKAGES[@]+${FOLD_PACKAGES[@]}}"
else
  run_stow_group "nofold" "--restow" "${NOFOLD_PACKAGES[@]+${NOFOLD_PACKAGES[@]}}"
  run_stow_group "fold" "--restow" "${FOLD_PACKAGES[@]+${FOLD_PACKAGES[@]}}"
fi
