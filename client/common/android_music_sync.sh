#!/usr/bin/env bash
# (c) Anirudh Acharya 2026
# Portable Apple Music / iTunes (local files) -> Android local sync
#
# Runs on any POSIX machine (macOS, Linux, *BSD) that has the music files
# + an exported iTunes Library.xml.
#
# Bulk-exports ALL playlists from Library.xml via itunesexport-go,
# then incremental-syncs music + playlists to Android over adb.
#
# Workflow:
#   1. On Mac/PC: Music.app / iTunes > File > Library > Export Library -> Library.xml
#      Copy Library.xml + music files to this machine if needed.
#   2. ./android_music_sync.sh [--library Library.xml] [--music-dir ./Music]
#
# Usage:
#   ./android_music_sync.sh
#   ./android_music_sync.sh --dry-run
#   ./android_music_sync.sh --library ~/Music/iTunes/iTunes\ Library.xml --music-dir ~/Music/Music/Media/Music
#   ./android_music_sync.sh --no-music          # playlists only (fast, KBs)

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Optional dotfiles helpers - work with or without dotfiles checkout.
if [[ -n "${DOTFILES_DIR:-}" && -f "${DOTFILES_DIR}/home/.helperfuncs" ]]; then
  # shellcheck disable=SC1091
  source "${DOTFILES_DIR}/home/.helperfuncs"
elif [[ -f "${SCRIPT_DIR}/../../home/.helperfuncs" ]]; then
  source "${SCRIPT_DIR}/../../home/.helperfuncs"
else
  # Minimal fallbacks when helpers are unavailable (generic machine).
  error() { printf 'ERROR: %s\n' "$*" >&2; }
  warn() { printf 'WARNING: %s\n' "$*" >&2; }
fi

DRY_RUN=0
NO_MUSIC=0
SAVE_CONFIG=0

# --- Configurable paths: edit these defaults, or use config file / env / flags ---
# Priority (lowest to highest): defaults below < config file < env vars < CLI flags
# Config file default: ${XDG_CONFIG_HOME:-~/.config}/android_music_sync.conf
#   Example config file contents:
#     LIBRARY_XML="$HOME/Music/iTunes/iTunes Library.xml"
#     MUSIC_SRC="$HOME/Music/Music/Media/Music"
#     STAGING_DIR="$HOME/AndroidMusicSync/Playlists"
#     ANDROID_MUSIC_DIR="/sdcard/Music"
#     ANDROID_PLAYLIST_DIR="/sdcard/Music/Playlists"
#     ADB_BIN="$HOME/platform-tools/adb"
#     ITUNESEXPORT_BIN="$HOME/go/bin/itunesexport"
CONFIG_FILE="${ANDROID_MUSIC_SYNC_CONFIG:-${XDG_CONFIG_HOME:-$HOME/.config}/android_music_sync.conf}"

LIBRARY_XML=""
MUSIC_SRC=""
STAGING_DIR="${HOME}/AndroidMusicSync/Playlists"
ANDROID_MUSIC_DIR="/sdcard/Music"
ANDROID_PLAYLIST_DIR="/sdcard/Music/Playlists"
ADB_BIN="${ADB:-}"
ITUNESEXPORT_BIN="${ITUNESEXPORT:-}"

# Load config file if present (KEY="value" lines only)
if [[ -n "${CONFIG_FILE}" && -f "${CONFIG_FILE}" ]]; then
  # shellcheck disable=SC1090
  source "${CONFIG_FILE}"
fi

# Env var overrides (so launchd/cron/systemd can set without flags)
[[ -n "${ANDROID_MUSIC_SYNC_LIBRARY_XML:-}" ]] && LIBRARY_XML="${ANDROID_MUSIC_SYNC_LIBRARY_XML}"
[[ -n "${ANDROID_MUSIC_SYNC_MUSIC_DIR:-}" ]] && MUSIC_SRC="${ANDROID_MUSIC_SYNC_MUSIC_DIR}"
[[ -n "${ANDROID_MUSIC_SYNC_STAGING_DIR:-}" ]] && STAGING_DIR="${ANDROID_MUSIC_SYNC_STAGING_DIR}"
[[ -n "${ANDROID_MUSIC_SYNC_ANDROID_MUSIC_DIR:-}" ]] && ANDROID_MUSIC_DIR="${ANDROID_MUSIC_SYNC_ANDROID_MUSIC_DIR}"
[[ -n "${ANDROID_MUSIC_SYNC_ANDROID_PLAYLIST_DIR:-}" ]] && ANDROID_PLAYLIST_DIR="${ANDROID_MUSIC_SYNC_ANDROID_PLAYLIST_DIR}"
[[ -n "${ANDROID_MUSIC_SYNC_ADB:-}" ]] && ADB_BIN="${ANDROID_MUSIC_SYNC_ADB}"
[[ -n "${ANDROID_MUSIC_SYNC_ITUNESEXPORT:-}" ]] && ITUNESEXPORT_BIN="${ANDROID_MUSIC_SYNC_ITUNESEXPORT}"

usage() {
  cat <<EOF
Usage: $(basename "$0") [OPTIONS]

Syncs local Apple Music / iTunes library + ALL playlists to Android via adb.
Runs on any POSIX machine with the music files + exported Library.xml.

  Step 1: Music.app / iTunes > File > Library > Export Library
  Step 2: $(basename "$0") [--library Library.xml] [--music-dir ./Music]

Config file: ${CONFIG_FILE}
  All paths below can be set permanently in that file instead of flags.
  Run with --save-config to write current flag values to it.

Options:
  --library PATH       iTunes Library.xml path (auto-detected if empty)
                       env: ANDROID_MUSIC_SYNC_LIBRARY_XML, config: LIBRARY_XML
  --music-dir PATH     Local music media dir (auto-detected if empty)
                       env: ANDROID_MUSIC_SYNC_MUSIC_DIR, config: MUSIC_SRC
  --output PATH        Staging dir for exported .m3u (default: ~/AndroidMusicSync/Playlists)
                       env: ANDROID_MUSIC_SYNC_STAGING_DIR, config: STAGING_DIR
  --android-music-dir PATH    Android music dir (default: /sdcard/Music)
                       env: ANDROID_MUSIC_SYNC_ANDROID_MUSIC_DIR, config: ANDROID_MUSIC_DIR
  --android-playlist-dir PATH Android playlists dir (default: /sdcard/Music/Playlists)
                       env: ANDROID_MUSIC_SYNC_ANDROID_PLAYLIST_DIR, config: ANDROID_PLAYLIST_DIR
  --adb PATH           adb binary (default: auto-detect, or \$ADB)
  --itunesexport PATH  itunesexport binary (default: auto-detect, or \$ITUNESEXPORT)
  --config PATH        Use this config file instead of default
  --save-config        Write current effective paths to config file and exit
  --no-music           Sync playlists only, skip music push
  -n, --dry-run        Preview only, run nothing that writes
  -h, --help           Show this help
EOF
}

die() {
  printf 'ERROR: %s\n' "$*" >&2
  exit 1
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --library) [[ $# -ge 2 ]] || die "--library requires an argument"; LIBRARY_XML="$2"; shift ;;
    --library=*) LIBRARY_XML="${1#*=}" ;;
    --music-dir) [[ $# -ge 2 ]] || die "--music-dir requires an argument"; MUSIC_SRC="$2"; shift ;;
    --music-dir=*) MUSIC_SRC="${1#*=}" ;;
    --output) [[ $# -ge 2 ]] || die "--output requires an argument"; STAGING_DIR="$2"; shift ;;
    --output=*) STAGING_DIR="${1#*=}" ;;
    --android-music-dir) [[ $# -ge 2 ]] || die "--android-music-dir requires an argument"; ANDROID_MUSIC_DIR="$2"; shift ;;
    --android-music-dir=*) ANDROID_MUSIC_DIR="${1#*=}" ;;
    --android-playlist-dir) [[ $# -ge 2 ]] || die "--android-playlist-dir requires an argument"; ANDROID_PLAYLIST_DIR="$2"; shift ;;
    --android-playlist-dir=*) ANDROID_PLAYLIST_DIR="${1#*=}" ;;
    --adb) [[ $# -ge 2 ]] || die "--adb requires an argument"; ADB_BIN="$2"; shift ;;
    --adb=*) ADB_BIN="${1#*=}" ;;
    --itunesexport) [[ $# -ge 2 ]] || die "--itunesexport requires an argument"; ITUNESEXPORT_BIN="$2"; shift ;;
    --itunesexport=*) ITUNESEXPORT_BIN="${1#*=}" ;;
    --config) [[ $# -ge 2 ]] || die "--config requires an argument"; CONFIG_FILE="$2"; shift
      [[ -f "${CONFIG_FILE}" ]] && source "${CONFIG_FILE}" ;;
    --config=*) CONFIG_FILE="${1#*=}"
      [[ -f "${CONFIG_FILE}" ]] && source "${CONFIG_FILE}" ;;
    --save-config) SAVE_CONFIG=1 ;;
    --no-music) NO_MUSIC=1 ;;
    -n|--dry-run) DRY_RUN=1 ;;
    -h|--help) usage; exit 0 ;;
    *) usage >&2; die "Unknown option: $1" ;;
  esac
  shift
done

# --- save config and exit ---
if [[ "${SAVE_CONFIG}" -eq 1 ]]; then
  mkdir -p "$(dirname "${CONFIG_FILE}")"
  cat > "${CONFIG_FILE}" <<EOF
# android_music_sync config - generated $(date '+%Y-%m-%d %H:%M:%S')
LIBRARY_XML="${LIBRARY_XML}"
MUSIC_SRC="${MUSIC_SRC}"
STAGING_DIR="${STAGING_DIR}"
ANDROID_MUSIC_DIR="${ANDROID_MUSIC_DIR}"
ANDROID_PLAYLIST_DIR="${ANDROID_PLAYLIST_DIR}"
ADB_BIN="${ADB_BIN}"
ITUNESEXPORT_BIN="${ITUNESEXPORT_BIN}"
EOF
  printf 'Wrote config to %s\n' "${CONFIG_FILE}"
  exit 0
fi

# --- locate adb (portable: Linux + macOS, no package manager required) ---
find_adb() {
  [[ -n "${ADB_BIN}" && -x "${ADB_BIN}" ]] && { echo "${ADB_BIN}"; return 0; }
  for c in \
    "${HOME}/platform-tools/adb" \
    "${HOME}/Android/Sdk/platform-tools/adb" \
    "${HOME}/Android/sdk/platform-tools/adb" \
    "${HOME}/Library/Android/sdk/platform-tools/adb" \
    "/usr/local/bin/adb" \
    "/opt/android-sdk/platform-tools/adb" \
    "/opt/android/platform-tools/adb" \
    "/usr/lib/android-sdk/platform-tools/adb" \
    "${SCRIPT_DIR}/adb"; do
    [[ -x "$c" ]] && { echo "$c"; return 0; }
  done
  local p; p="$(command -v adb 2>/dev/null || true)"
  [[ -n "$p" ]] && { echo "$p"; return 0; }
  return 1
}

# --- locate itunesexport-go (portable binaries, no package manager) ---
find_itunesexport() {
  [[ -n "${ITUNESEXPORT_BIN}" && -x "${ITUNESEXPORT_BIN}" ]] && { echo "${ITUNESEXPORT_BIN}"; return 0; }
  for c in \
    "${SCRIPT_DIR}/itunesexport" \
    "${HOME}/go/bin/itunesexport" \
    "${HOME}/bin/itunesexport" \
    "/usr/local/bin/itunesexport"; do
    [[ -x "$c" ]] && { echo "$c"; return 0; }
  done
  local p; p="$(command -v itunesexport 2>/dev/null || true)"
  [[ -n "$p" ]] && { echo "$p"; return 0; }
  return 1
}

ADB="$(find_adb || true)"
[[ -n "${ADB}" ]] || die "adb not found. Set --adb <path> or \$ADB.
Get platform-tools (no package manager needed):
  https://developer.android.com/tools/releases/platform-tools
  Unzip to ~/platform-tools (adb is auto-detected there)."

ITUNESEXPORT="$(find_itunesexport || true)"
if [[ -z "${ITUNESEXPORT}" ]]; then
  cat >&2 <<'EOF'
ERROR: itunesexport not found.
Download a prebuilt binary (no package manager needed):

  1. Go to https://github.com/ericdaugherty/itunesexport-go/releases
     Pick your OS/arch: darwin_amd64 (Intel Mac), darwin_arm64 (Apple Silicon),
     linux_amd64, linux_arm64.
  2. Unzip, place binary at ~/go/bin/itunesexport or ./itunesexport next to this script
  3. chmod +x itunesexport

Or with Go (if already installed):
  go install github.com/ericdaugherty/itunesexport-go@latest
EOF
  exit 1
fi

# auto-detect Library.xml if not given (macOS + migrated + local copies)
if [[ -z "${LIBRARY_XML}" ]]; then
  for c in \
    "${HOME}/Music/iTunes/iTunes Library.xml" \
    "${HOME}/Music/Music/Library.xml" \
    "${HOME}/Music/Library.xml" \
    "./Library.xml" \
    "./iTunes Library.xml" \
    "./iTunes Music Library.xml"; do
    if [[ -f "$c" ]]; then LIBRARY_XML="$c"; break; fi
  done
fi

[[ -n "${LIBRARY_XML}" && -f "${LIBRARY_XML}" ]] || die "Library XML not found. Export it first (Music.app / iTunes > File > Library > Export Library), then pass --library PATH."

# auto-detect music src if not given (macOS + Linux layouts)
if [[ -z "${MUSIC_SRC}" ]]; then
  for c in \
    "${HOME}/Music/Music/Media/Music" \
    "${HOME}/Music/iTunes/iTunes Media/Music" \
    "${HOME}/Music/MusicLibrary" \
    "${HOME}/Music"; do
    if [[ -d "$c" ]]; then MUSIC_SRC="$c"; break; fi
  done
fi
[[ -n "${MUSIC_SRC}" && -d "${MUSIC_SRC}" ]] || die "Music dir not found. Pass --music-dir PATH."

command -v python3 >/dev/null 2>&1 || die "python3 is required (used to read Music Folder from Library.xml)"

# derive Music Folder prefix from XML for -musicPathOrig (handles migrated libraries)
MUSIC_PREFIX="$(
  python3 - "$LIBRARY_XML" 2>/dev/null <<'PY' || true
import sys, plistlib, urllib.parse
try:
    with open(sys.argv[1],'rb') as f:
        lib = plistlib.load(f)
    mf = lib.get('Music Folder','')
    if mf.startswith('file:'):
        p = urllib.parse.urlparse(mf).path
        print(urllib.parse.unquote(p))
except Exception:
    pass
PY
)"
[[ -n "${MUSIC_PREFIX}" ]] || MUSIC_PREFIX="${MUSIC_SRC}"
[[ "${MUSIC_PREFIX}" == */ ]] || MUSIC_PREFIX="${MUSIC_PREFIX}/"

printf '\n============================================================\n'
[[ "$DRY_RUN" -eq 1 ]] && printf 'DRY RUN: nothing will be transferred.\n'
printf 'adb:             %s\n' "$ADB"
printf 'itunesexport:    %s\n' "$ITUNESEXPORT"
printf 'Library XML:     %s\n' "$LIBRARY_XML"
printf 'Music src:       %s\n' "$MUSIC_SRC"
printf 'Music prefix:    %s\n' "$MUSIC_PREFIX"
printf 'Playlists stage: %s\n' "$STAGING_DIR"
printf 'Android music:   %s/\n' "$ANDROID_MUSIC_DIR"
printf 'Android playlists: %s/\n' "$ANDROID_PLAYLIST_DIR"
printf '============================================================\n\n'

if [[ "$DRY_RUN" -eq 0 ]]; then
  mkdir -p "${STAGING_DIR}"
  rm -f "${STAGING_DIR}"/*.m3u "${STAGING_DIR}"/*.m3u8 2>/dev/null || true
else
  printf '[dry-run] would clear %s/*.m3u*\n' "$STAGING_DIR"
fi

EXPORT_CMD=(
  "$ITUNESEXPORT"
  -library "$LIBRARY_XML"
  -output "$STAGING_DIR"
  -includeAll
  -includeFolders
  -type M3U
  -musicPathOrig "$MUSIC_PREFIX"
  -musicPath "../"
  -pathSeparator "/"
)
printf 'Exporting ALL playlists (bulk, no per-playlist clicks):\n'
printf '  %q' "${EXPORT_CMD[@]}"; printf '\n\n'
if [[ "$DRY_RUN" -eq 0 ]]; then
  "${EXPORT_CMD[@]}"
else
  printf '[dry-run] skipping export\n'
fi

if [[ "$DRY_RUN" -eq 0 ]]; then
  count=$(find "$STAGING_DIR" -maxdepth 3 -name '*.m3u*' | wc -l | tr -d ' ')
  printf '\nExported %s playlists to %s\n' "$count" "$STAGING_DIR"
fi

# --- adb device check ---
printf '\nChecking Android device...\n'
if ! "$ADB" devices -l; then
  die "adb devices failed. Enable USB Debugging, plug in via USB data cable, tap Allow."
fi
if ! "$ADB" shell echo ok 2>/dev/null | grep -q ok; then
  die "No adb device authorized. Run: $ADB devices, then Allow on phone."
fi

if [[ "$NO_MUSIC" -eq 0 ]]; then
  printf '\nSyncing music (delta only, first run copies everything, leave it running):\n'
  printf '  %q push --sync %q %s/\n' "$ADB" "${MUSIC_SRC}/." "$ANDROID_MUSIC_DIR"
  if [[ "$DRY_RUN" -eq 0 ]]; then
    "$ADB" shell "mkdir -p \"$ANDROID_MUSIC_DIR\" \"$ANDROID_PLAYLIST_DIR\""
    # newer platform-tools support --sync; fall back to plain push on old installs
    if ! "$ADB" push --sync "${MUSIC_SRC}/." "${ANDROID_MUSIC_DIR}/"; then
      warn "--sync unsupported by this adb, falling back to plain push (slower)"
      "$ADB" push "${MUSIC_SRC}/." "${ANDROID_MUSIC_DIR}/"
    fi
  fi
else
  printf '\nSkipping music push (--no-music). Playlists only.\n'
  if [[ "$DRY_RUN" -eq 0 ]]; then
    "$ADB" shell "mkdir -p \"$ANDROID_PLAYLIST_DIR\""
  fi
fi

printf '\nSyncing playlists...\n'
if [[ "$DRY_RUN" -eq 0 ]]; then
  "$ADB" shell "rm -f \"$ANDROID_PLAYLIST_DIR\"/*.m3u \"$ANDROID_PLAYLIST_DIR\"/*.m3u8"
  "$ADB" push "${STAGING_DIR}/." "${ANDROID_PLAYLIST_DIR}/"
else
  printf '[dry-run] would rm + push %s -> %s/\n' "$STAGING_DIR" "$ANDROID_PLAYLIST_DIR"
fi

printf '\nDone. On Android, rescan in Auxio / Musicolet / Poweramp.\n'
printf 'Playlists reference ../Artist/Album/song.m4a relative to %s/.\n' "$ANDROID_PLAYLIST_DIR"
printf 'ALAC .m4a plays natively; .m4p (DRM streaming) cannot transfer.\n'
