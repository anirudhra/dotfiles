#!/bin/bash
# (c) Anirudh Acharya 2024
# Linux NFS Backup and Restore Script - backs up and restores local system to/from NFS server
# Run this script from within client Linux with server mounted as /mnt/server

BACKUP_BASE_DIR="/mnt/nfs/sata-ssd/ssd-data/backup/linux"
BACKUP_HOME_SOURCE_DIR="${HOME%/}"
BACKUP_ETC_SOURCE_DIR="/etc"
BACKUP_DST_HOME_DIR="${BACKUP_BASE_DIR}/home"
BACKUP_DST_USER_HOME_DIR="${BACKUP_DST_HOME_DIR}/$(basename "${BACKUP_HOME_SOURCE_DIR}")"
BACKUP_DST_ETC_DIR="${BACKUP_BASE_DIR}/etc"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# add all backup exclusion patterns to the file below
BACKUP_EXCLUDE_LIST="${SCRIPT_DIR}/exclude_linux_nfs_backup.txt"

# Common cache, temp, and log exclusions for /etc directory syncs
ETC_RSYNC_EXCLUDES=(
  '--exclude=.cache/'
  '--exclude=cache/'
  '--exclude=*.cache'
  '--exclude=*.tmp'
  '--exclude=*.temp'
  '--exclude=*.swp'
  '--exclude=*.swo'
  '--exclude=*.swn'
  '--exclude=*~'
  '--exclude=*.log'
  '--exclude=*.log.*'
)

# /etc directories to backup/restore
ETC_DIRS=(
  'udev'
  'systemd'
  'tlp.d'
)

# /etc files to backup/restore
ETC_FILES=(
  'fstab'
  'auto.pveshare'
  'auto.master'
  'throttled.conf'
  'tlp.conf'
  'environment'
)

# User data directories in $HOME to backup/restore
HOME_DATA_DIRS=(
  'Documents'
  'Downloads'
  'Pictures'
)

# Minimal dot/settings directories in $HOME to backup/restore
# Large reconstructible directories (.cache, .icons, .themes, .fonts,
# .local/share/icons, .local/share/fonts, .local/share/nvim, .vscode,
# .gradle, browsers, etc.) are intentionally omitted.
HOME_SETTINGS_DIRS=(
  '.config'
  '.ssh'
  '.gnupg'
  '.pki'
  '.putty'
  '.azure'
  '.local/share/keyrings'
  '.local/share/applications'
  '.local/share/remmina'
  '.local/share/easyeffects'
  '.local/share/zoxide'
)

# Minimal top-level dotfiles/settings files in $HOME to backup/restore
HOME_SETTINGS_FILES=(
  '.gitconfig.local'
  '.npmrc'
  '.zsh_history'
  '.bash_history'
  '.bashrc'
  '.bash_profile'
  '.profile'
  '.zshrc'
  '.zprofile'
  '.zsh_profile'
  '.p10k.zsh'
  '.vimrc'
  '.tmux.conf'
  '.gitconfig'
  '.gitignore_global'
  '.gtkrc-2.0'
)

# Function to check if exclude list file exists
check_exclude_list() {
  if [ ! -f "${BACKUP_EXCLUDE_LIST}" ]; then
    echo "Error: Backup exclude list ${BACKUP_EXCLUDE_LIST} does not exist!" >&2
    exit 1
  fi
}

# Function to check if mount point is accessible
check_mount() {
  local operation=$1
  if [ ! -d "${BACKUP_BASE_DIR}" ]; then
    echo "Error: Backup destination directory ${BACKUP_BASE_DIR} does not exist or is not mounted!" >&2
    echo "Please mount the NFS share before running this script." >&2
    exit 1
  fi

  echo
  echo "============================================================================================"
  echo "Ensure your backup destination is mounted and accessible before running this script"
  echo "Destination (Linux file system assumed): ${BACKUP_BASE_DIR}"
  if [ "$operation" = "backup" ]; then
    echo "Source Home directory: ${BACKUP_HOME_SOURCE_DIR}"
    echo "Source /etc directory: ${BACKUP_ETC_SOURCE_DIR}"
  else
    echo "Restore Home directory: ${BACKUP_HOME_SOURCE_DIR}"
    echo "Restore /etc directory: ${BACKUP_ETC_SOURCE_DIR}"
  fi
  echo "Home data directories: ${HOME_DATA_DIRS[*]}"
  echo "Home settings directories: ${HOME_SETTINGS_DIRS[*]}"
  echo "Exclude list: ${BACKUP_EXCLUDE_LIST}"
  echo "============================================================================================"
  echo
  echo "Contents of ${BACKUP_BASE_DIR}:"
  echo
  ls "${BACKUP_BASE_DIR}"
  echo "============================================================================================"
  echo
  echo "Disk space usage of ${BACKUP_BASE_DIR}"
  df -h "${BACKUP_BASE_DIR}"
  echo "============================================================================================"
  echo
  echo "============================================================================================"
  echo "If this is not correct, press Ctrl+C to exit, mount and rerun. Else Press Enter to continue"
  echo "============================================================================================"
  echo
  read -r answer
}

# Function to create necessary directories
create_directories() {
  mkdir -p "${BACKUP_DST_USER_HOME_DIR}"
  mkdir -p "${BACKUP_DST_ETC_DIR}"
  mkdir -p "${BACKUP_DST_ETC_DIR}/udev"
  mkdir -p "${BACKUP_DST_ETC_DIR}/systemd"
  mkdir -p "${BACKUP_DST_ETC_DIR}/tlp.d"
}

# Function to backup /etc directories
backup_etc_dirs() {
  echo
  echo "Starting /etc directories backup..."
  echo
  for i in "${ETC_DIRS[@]}"; do
    if [ -d "/etc/${i}" ]; then
      #don't forget trailing '/' for destination!
      sudo rsync -avHPA --delete --delete-excluded "${ETC_RSYNC_EXCLUDES[@]}" "/etc/${i}" "${BACKUP_DST_ETC_DIR}/"
    else
      echo "Notice: /etc/${i} not found, skipping..."
    fi
  done
}

# Function to backup /etc files
backup_etc_files() {
  echo
  echo "Starting /etc files backup..."
  echo
  for j in "${ETC_FILES[@]}"; do
    if [ -f "/etc/${j}" ]; then
      #don't forget trailing '/' for destination!
      sudo rsync -avHPA --delete "/etc/${j}" "${BACKUP_DST_ETC_DIR}/"
    else
      echo "Notice: /etc/${j} not found, skipping..."
    fi
  done
}

# Function to backup home user data and minimal settings
backup_home() {
  echo
  echo "Starting ${BACKUP_HOME_SOURCE_DIR} backup (data dirs + minimal settings)..."
  echo
  # following commands are only for linux/macos file systems and won't work for exfat/fat32 sources
  # Using rsync -R (--relative) from $HOME preserves paths under the backup root and ensures
  # anchored rules (e.g. /.config/mozilla/) in the exclude list match relative to $HOME.
  # --delete-excluded removes previously backed-up caches/temp/logs within each synced directory.
  mkdir -p "${BACKUP_DST_USER_HOME_DIR}"

  local item
  for item in "${HOME_DATA_DIRS[@]}" "${HOME_SETTINGS_DIRS[@]}"; do
    if [ -d "${BACKUP_HOME_SOURCE_DIR}/${item}" ]; then
      echo "Backing up ~/${item}..."
      (
        cd "${BACKUP_HOME_SOURCE_DIR}" && \
          rsync -avHPAXR --delete --delete-excluded \
            --exclude='/.cache/' \
            --exclude-from="${BACKUP_EXCLUDE_LIST}" \
            "./${item}" "${BACKUP_DST_USER_HOME_DIR}/"
      )
    else
      echo "Notice: ${BACKUP_HOME_SOURCE_DIR}/${item} not found, skipping..."
    fi
  done

  for item in "${HOME_SETTINGS_FILES[@]}"; do
    if [ -e "${BACKUP_HOME_SOURCE_DIR}/${item}" ] || [ -L "${BACKUP_HOME_SOURCE_DIR}/${item}" ]; then
      (
        cd "${BACKUP_HOME_SOURCE_DIR}" && \
          rsync -avHPAXR \
            --exclude-from="${BACKUP_EXCLUDE_LIST}" \
            "./${item}" "${BACKUP_DST_USER_HOME_DIR}/"
      )
    else
      echo "Notice: ${BACKUP_HOME_SOURCE_DIR}/${item} not found, skipping..."
    fi
  done
}

# Function to backup GNOME settings
backup_gnome() {
  echo
  echo "Backing up GNOME settings..."
  echo
  dconf dump /org/gnome/ >"${BACKUP_DST_HOME_DIR}/gnome_settings_backup.dconf"
}

# Function to restore /etc directories
restore_etc_dirs() {
  echo
  echo "Starting /etc directories restore..."
  echo
  for i in "${ETC_DIRS[@]}"; do
    if [ -d "${BACKUP_DST_ETC_DIR}/${i}" ]; then
      sudo rsync -avHPA --delete "${ETC_RSYNC_EXCLUDES[@]}" "${BACKUP_DST_ETC_DIR}/${i}" /etc/
    else
      echo "Warning: ${BACKUP_DST_ETC_DIR}/${i} not found, skipping..."
    fi
  done
}

# Function to restore /etc files
restore_etc_files() {
  echo
  echo "Starting /etc files restore..."
  echo
  for j in "${ETC_FILES[@]}"; do
    if [ -f "${BACKUP_DST_ETC_DIR}/${j}" ]; then
      sudo rsync -avHPA --delete "${BACKUP_DST_ETC_DIR}/${j}" /etc/
    else
      echo "Warning: ${BACKUP_DST_ETC_DIR}/${j} not found, skipping..."
    fi
  done
}

# Function to restore home user data and minimal settings
restore_home() {
  echo
  echo "Starting ${BACKUP_HOME_SOURCE_DIR} restore (data dirs + minimal settings)..."
  echo
  # following commands are only for linux/macos file systems and won't work for exfat/fat32 sources
  # Keep --delete (without --delete-excluded) so excluded local paths are never deleted on restore.
  if [ ! -d "${BACKUP_DST_USER_HOME_DIR}" ]; then
    echo "Warning: ${BACKUP_DST_USER_HOME_DIR} not found, skipping..."
    return
  fi

  local item
  for item in "${HOME_DATA_DIRS[@]}" "${HOME_SETTINGS_DIRS[@]}"; do
    if [ -d "${BACKUP_DST_USER_HOME_DIR}/${item}" ]; then
      echo "Restoring ~/${item}..."
      (
        cd "${BACKUP_DST_USER_HOME_DIR}" && \
          rsync -avHPAXR --delete \
            --exclude='/.cache/' \
            --exclude-from="${BACKUP_EXCLUDE_LIST}" \
            "./${item}" "${BACKUP_HOME_SOURCE_DIR}/"
      )
    else
      echo "Warning: ${BACKUP_DST_USER_HOME_DIR}/${item} not found, skipping..."
    fi
  done

  for item in "${HOME_SETTINGS_FILES[@]}"; do
    if [ -e "${BACKUP_DST_USER_HOME_DIR}/${item}" ] || [ -L "${BACKUP_DST_USER_HOME_DIR}/${item}" ]; then
      (
        cd "${BACKUP_DST_USER_HOME_DIR}" && \
          rsync -avHPAXR \
            --exclude-from="${BACKUP_EXCLUDE_LIST}" \
            "./${item}" "${BACKUP_HOME_SOURCE_DIR}/"
      )
    else
      echo "Notice: ${BACKUP_DST_USER_HOME_DIR}/${item} not found, skipping..."
    fi
  done
}

# Function to restore GNOME settings
restore_gnome() {
  echo
  echo "Restoring GNOME settings..."
  echo
  if [ -f "${BACKUP_DST_HOME_DIR}/gnome_settings_backup.dconf" ]; then
    dconf load /org/gnome/ <"${BACKUP_DST_HOME_DIR}/gnome_settings_backup.dconf"
  else
    echo "Warning: ${BACKUP_DST_HOME_DIR}/gnome_settings_backup.dconf not found, skipping..."
  fi
}

# Function to perform backup operation
do_backup() {
  local NOW=$(date)
  check_exclude_list
  check_mount "backup"
  create_directories
  backup_etc_dirs
  backup_etc_files
  backup_home
  backup_gnome
  echo
  echo "Done! Backup complete: ${NOW}"
  echo "Lastbackup: ${NOW}" >"${BACKUP_DST_HOME_DIR}/lastbackup.log"
  echo
}

# Function to perform restore operation with warning
do_restore() {
  local NOW=$(date)
  check_exclude_list
  echo
  echo "============================================================================================"
  echo "WARNING: RESTORE OPERATION"
  echo "============================================================================================"
  echo
  echo "This operation will OVERWRITE your current system files with backup data."
  echo "This includes:"
  echo "  - /etc configuration files and directories"
  echo "  - Home data directories (${HOME_DATA_DIRS[*]})"
  echo "  - Minimal home settings/dotfiles (${HOME_SETTINGS_DIRS[*]})"
  echo "  - GNOME desktop settings"
  echo
  echo "This action CANNOT be easily undone!"
  echo
  echo "Source backup location: ${BACKUP_BASE_DIR}"
  echo
  echo "============================================================================================"
  echo "Type 'RESTORE' (all caps) to confirm and proceed with restore, or anything else to cancel:"
  echo "============================================================================================"
  echo
  read -r confirmation
  if [ "$confirmation" != "RESTORE" ]; then
    echo
    echo "Restore operation cancelled."
    echo
    exit 0
  fi
  echo
  echo "Restore confirmed. Proceeding..."
  echo
  check_mount "restore"
  restore_etc_dirs
  restore_etc_files
  restore_home
  restore_gnome
  echo
  echo "Done! Restore complete: ${NOW}"
  echo
}

# Main script logic
echo
echo "============================================================================================"
echo "Linux NFS Backup and Restore Script"
echo "============================================================================================"
echo
echo "Select operation:"
echo "  1) Backup"
echo "  2) Restore"
echo
echo "Enter choice (1 or 2): "
read -r operation

case $operation in
  1)
    do_backup
    ;;
  2)
    do_restore
    ;;
  *)
    echo "Invalid choice. Exiting."
    exit 1
    ;;
esac
