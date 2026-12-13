# dotfiles

Repository for cross-platform dotfiles, system configurations, and automation scripts (macOS, Linux client, Proxmox VE server & guests, OpenMediaVault, SBC, and custom router firmwares).

---

## Directory Overview

* **Modular GNU Stow Packages** (managed via [`dotstow.sh`](common/scripts/dotstow.sh) or [`dotsync.sh`](common/scripts/dotsync.sh)):
  * **[`home/`](home/)**: Universal CLI/shell dotfiles for Linux, macOS, servers, and routers (`.zshrc`, `.bashrc`, `.profile`, `.aliases*`, `.vimrc`, `.ssh/config`, `bat`, `btop`, `eza`, `fastfetch`, `tmux`, `yazi`).
  * **[`nvim/`](nvim/)**: Neovim and Neovide configuration (auto-stowed everywhere except Omarchy, which uses its native Neovim config).
  * **[`omarchy/`](omarchy/)**: Omarchy shell config (`shell.json`) and custom themes (auto-stowed on Omarchy only).
  * **[`linux-desktop/`](linux-desktop/)**: Standard Linux desktop configs (`autostart`, `easyeffects`, `edge-flags.conf`, `solaar`, `ulauncher`, `xsettingsd`, `plank`, `.gtkrc-2.0`).
  * **[`pipewire/`](pipewire/)**: PipeWire user configs (`raop-discover.conf` with `ifexists nofail`).
  * **[`terminals/`](terminals/)**: Terminal emulator configs (`alacritty`, `ghostty`, `wezterm`; skipped by default on Omarchy and headless servers).
  * **[`thinkpadt480s/`](thinkpadt480s/)**: ThinkPad T480s host-specific overrides (Hyprland per-device pointer tuning in `.config/hypr/input.lua`, simultaneous HDA analog + HDMI/DP WirePlumber/ACP audio profile, and AOC 16T20 EasyEffects preset/autoload; opt-in via `~/.dotfiles.local`).
* **[`client/`](client/README.md)**: Workstation setup, package provisioning, desktop themes, and utilities:
  * **[`client/linux/`](client/linux/README.md)**: Linux desktop clients (Debian, Fedora, Arch) and GNOME customizations.
  * **[`client/macos/`](client/macos/README.md)**: macOS workstations (Apple Silicon & Intel), Homebrew, Karabiner, and GPU telemetry.
* **[`server/`](server/README.md)**: Maintenance, disaster recovery, and configuration templates for homelab servers:
  * **[`server/pve/`](server/pve/README.md)**: Proxmox VE host maintenance, container/VM backups, and LXC templates.
  * **[`server/omv/`](server/omv/README.md)**: OpenMediaVault configuration archiver, selective state restore, and recycle bin sanitation.
* **[`sbc/`](sbc/README.md)**: Bootstrapping tools, kernel module installer, and hardware configurations for the Inforce IFC6410 Single Board Computer.
* **[`router/`](router/README.md)**: Configurations, Entware installers, and automation runbooks for Asuswrt-Merlin, OpenWrt, and DD-WRT.
* **[`common/`](common/README.md)**: Cross-system Ansible playbooks, inventory, and shared utility scripts (`btrfsrsyncbackup.sh`, `sshkeygen.sh`, `nerdfonts_install.sh`).

---

## Managing Dotfiles with `dotstow.sh`

[`common/scripts/dotstow.sh`](common/scripts/dotstow.sh) is an OS/distro-aware GNU Stow wrapper that links packages from `~/dotfiles/<package>/` into `$HOME`. Every package uses `--no-folding` by default (preventing `~/.ssh` or `~/.config` from becoming whole-directory symlinks), except `omarchy/`, which folds theme directories inside `~/.config/omarchy/themes/`.

> [!NOTE]
> Keep documentation like `README.md` at the repo root (`~/dotfiles/`), **not** inside Stow package directories such as `home/`, because GNU Stow mirrors package contents directly into `$HOME`.

### Platform Default Packages

| Platform | Detected When | Default Packages |
| --- | --- | --- |
| `omarchy` | `omarchy` binary or `/usr/share/omarchy` exists | `home` `omarchy` `pipewire` |
| `macos` | `uname -s` is `Darwin` | `home` `nvim` `terminals` |
| `linux-desktop` | Linux with GUI session (`DISPLAY`/`WAYLAND_DISPLAY`/xsessions) | `home` `nvim` `linux-desktop` `pipewire` `terminals` |
| `linux-server` | Headless Linux | `home` `nvim` |
| `generic` | Fallback | `home` |

Optional / host-specific packages (not auto-enabled on any platform, or skipped on specific platforms like `nvim` and `terminals` on Omarchy):
- **`nvim`**: Neovim (`~/.config/nvim`) and Neovide (`~/.config/neovide`) configs. Auto-enabled on macOS, Linux desktops, and servers; opt-in on Omarchy (which ships its own Neovim config).
- **`terminals`**: Alacritty, Ghostty, and WezTerm configs. Auto-enabled on macOS and standard Linux desktops; opt-in on Omarchy/servers.
- **`thinkpadt480s`**: ThinkPad T480s host-specific overrides: Hyprland per-device pointer tuning (`~/.config/hypr/input.lua`), simultaneous analog + HDMI/DP audio (`wireplumber` / `alsa-card-profile`), and AOC 16T20 EasyEffects preset + autoloading. Opt-in per machine.

### Common Usage

Once `home/` is stowed, `dotstow`, `restow`, and `unstow` are available as shell aliases (`home/.aliases`). You can also invoke the script directly:

```bash
# Show detected platform, active packages, and ~/.dotfiles.local status
~/dotfiles/common/scripts/dotstow.sh --list

# Preview changes without modifying anything
~/dotfiles/common/scripts/dotstow.sh --dry-run

# Stow / restow the resolved packages for this machine
~/dotfiles/common/scripts/dotstow.sh

# Fresh install: automatically back up conflicting regular files (*.bak.<timestamp>) before linking
~/dotfiles/common/scripts/dotstow.sh --backup

# One-off overrides (without changing ~/.dotfiles.local)
~/dotfiles/common/scripts/dotstow.sh --with nvim --with thinkpadt480s
~/dotfiles/common/scripts/dotstow.sh --without pipewire
~/dotfiles/common/scripts/dotstow.sh --packages "home nvim"
~/dotfiles/common/scripts/dotstow.sh --ignore '^\.config/tmux(/|$)'

# Adopt existing target files and reset them to the repo versions (requires clean git tree)
~/dotfiles/common/scripts/dotstow.sh --adopt

# Unstow resolved packages (or a single package)
~/dotfiles/common/scripts/dotstow.sh --delete
~/dotfiles/common/scripts/dotstow.sh --delete --packages thinkpadt480s
```

### Enabling Optional Targets Per Machine (`~/.dotfiles.local`)

To persist package choices on a specific machine (without modifying the git repo), create `~/.dotfiles.local`. Both `dotstow.sh` and the fallback `dotsync.sh` (for machines without GNU Stow) read it automatically:

```bash
# Example: ThinkPad T480s running Omarchy (add host input tuning)
DOTFILES_EXTRA_PACKAGES="thinkpadt480s"

# Example: Also opt into this repo's Neovim and terminal configs on Omarchy
# DOTFILES_EXTRA_PACKAGES="thinkpadt480s nvim terminals"

# Example: Skip a platform-default package
# DOTFILES_SKIP_PACKAGES="nvim"

# Example: Override the entire package list explicitly
# DOTFILES_PACKAGES="home omarchy pipewire thinkpadt480s"

# Example: Ignore specific paths inside packages (newline-separated Stow regexes)
# DOTFILES_IGNORE_REGEX='^\.config/tmux(/|$)'
```

Then apply with:

```bash
~/dotfiles/common/scripts/dotstow.sh --backup
```

### Adding a New Optional / Host Package

1. Create a top-level directory `~/dotfiles/<name>/` mirroring `$HOME` (for example, `~/dotfiles/myhost/.config/hypr/input.lua`).
2. Add `<name>` to `ALL_PACKAGES` in [`common/scripts/dotstow.sh`](common/scripts/dotstow.sh) so `--list` displays it.
3. Enable it on the target machine via `DOTFILES_EXTRA_PACKAGES="<name>"` in `~/.dotfiles.local`, then run `dotstow.sh --backup`.

---

## Quickstart

### 1. Client Linux (Debian / Fedora / Arch)

```bash
cd "$HOME"
git clone --depth=1 https://github.com/anirudhra/dotfiles
cd "$HOME/dotfiles/client/linux"
./linux_install.sh
./linux_post_install.sh
```

> [!NOTE]
> In order to apply undervolt settings via `throttled`, secure boot must be disabled in UEFI.

---

### 2. macOS (Apple Silicon & Intel)

```bash
cd "$HOME"
git clone --depth=1 https://github.com/anirudhra/dotfiles
cd "$HOME/dotfiles/client/macos"
./macos_install.sh
./macos_post_install.sh
```

---

### 3. PVE Server and Guests

```bash
cd "$HOME"
git clone --depth=1 https://github.com/anirudhra/dotfiles
cd "$HOME/dotfiles/server/pve/setup"
./install.sh
```

---

### 4. Remote Tmux Configuration

Install the Catppuccin theme:
```bash
mkdir -p ~/.config/tmux/plugins/catppuccin
git clone --depth=1 -b v2.1.3 https://github.com/catppuccin/tmux.git ~/.config/tmux/plugins/catppuccin/tmux
```

Add the following to `~/.config/tmux/tmux.conf` to enable mouse scrolling and the Catppuccin theme:
```tmux
set -g mouse on
run ~/.config/tmux/plugins/catppuccin/tmux/catppuccin.tmux
set -g default-terminal "xterm-256color"
set-option -ga terminal-overrides ",xterm-256color:Tc"
```
Re-login or run `tmux source ~/.config/tmux/tmux.conf` to reload settings.
