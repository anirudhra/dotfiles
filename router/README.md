# Router Configurations & Automation

Configuration files, deployment scripts, and reference documentation for custom router firmwares: **Asuswrt-Merlin**, **OpenWrt** (modern `apk`-based), and **DD-WRT**.

---

## Directory Structure

```
router/
├── merlin/               # Asuswrt-Merlin configurations and aliases
│   ├── profile.add       # Shell aliases and environment sourced from /jffs/configs/profile.add
│   └── firewall-start    # Layer 2 (ebtables) + Layer 3 (iptables) IoT guest network isolation script
├── openwrt/              # OpenWrt (24.x+ / apk-based) scripts and docs
│   ├── convertap.sh      # Script to convert OpenWrt router into a dumb Access Point
│   ├── restore-packages.sh # Restores packages via apk from installed_packages.txt
│   ├── usbmount.sh       # Installs block-mount and configures persistent USB /opt mount
│   ├── dot_profile       # Shell environment and aliases for OpenWrt
│   └── recovery.md       # Recovery and TFTP flash guide (e.g. Linksys LN1301 / MX4300)
└── ddwrt/                # DD-WRT automation scripts, Entware, and command docs
    ├── entware_install.sh # Architecture-aware Entware installer (MIPS, ARMv7, AArch64)
    ├── entware_packages.txt # Curated list of Entware packages
    ├── ddwrt-adblock-s.sh # SmartDNS adblock script with blacklist fetching and deduplication
    └── commands/         # Reference documentation for DD-WRT Administration > Commands
        ├── adguard.md        # AdGuard Home setup on USB /opt
        ├── ddns.md           # Dynamic DNS update script
        ├── entware.md        # Entware drive preparation and mount instructions
        ├── firewallcmd.md    # Custom iptables firewall rules
        ├── logging.md        # Persistent syslogd logging to USB and rotation
        ├── smartdnsadblock.md # SmartDNS adblocking configuration
        ├── smartdnsmasq.md   # Dnsmasq + SmartDNS forwarding setup
        ├── startupcmd.md     # WebUI Startup commands
        ├── usbcroncmds.md    # USB-mounted run commands and crontab recipes
        └── wireguard.md      # WireGuard VPN setup on DD-WRT
```

---

## Firmware Guides

### 1. Asuswrt-Merlin (`router/merlin/`)

Asuswrt-Merlin stores user configurations and persistent scripts on the `/jffs` flash partition.

* **[`profile.add`](merlin/profile.add)**:
  * Copy or link to `/jffs/configs/profile.add` to load custom aliases and utilities on every SSH login.
  * Includes shortcuts for Skynet (`firewall`), `backupmon`, JFFS backups (`jffsbackup`), network socket monitoring (`ports`), and POSIX path inspection (`path`).
  * Creates `/root/.exrc` to prevent BusyBox vi / defaults.vim warnings.

```bash
# Backup JFFS partition to mounted USB drive
jffsbackup
```

#### Enabling dotfiles aliases (repo cloned on the router)

Use this instead of the standalone `profile.add` above when you want the shared aliases from `home/`. Routers never use GNU Stow: the firmware login file is only a small bootloader, the aliases stay in the cloned repo (reached via `ALIASES_HOME`), and [`dotsync.sh`](../common/scripts/dotsync.sh) in router mode links only `dotfiles`, `.vimrc`, `.vim`, and `.config` into the login home. Never symlink the login file to `home/.profile`.

* **Login home vs. persistent storage:** the login home is RAM (`/tmp/home/root`, wiped on reboot). Keep the clone on USB (`/opt/root`, via Entware) or, failing that, on JFFS (`/jffs/root`).
* **Prerequisites:** JFFS custom scripts and configs enabled (Administration > System), a USB drive mounted at `/opt` with Entware (`/opt/etc/profile` present), and `git` from Entware.

```bash
# Clone to persistent USB storage
opkg install git git-http
mkdir -p /jffs/configs /opt/root
git clone --depth=1 https://github.com/anirudhra/dotfiles /opt/root/dotfiles

# Install the bootloader as the firmware login hook (back up any existing one first)
cp /jffs/configs/profile.add /jffs/configs/profile.add.bak 2>/dev/null
cat > /jffs/configs/profile.add <<'EOF'
export ROOT_HOME="/opt/root"
export DOTFILES_HOME="${ROOT_HOME}"
[ -r "${DOTFILES_HOME}/dotfiles/home/.profile.merlin" ] &&
  . "${DOTFILES_HOME}/dotfiles/home/.profile.merlin"
EOF

# Link the supporting files into the RAM login home, then re-login
DOTFILES_HOME=/opt/root WRT_LINK_HOME=/tmp/home/root sh /opt/root/dotfiles/common/scripts/dotsync.sh
exit  # SSH back in
```

Sourcing chain: `/jffs/configs/profile.add` → `home/.profile.merlin` (loads Entware, sets `OS_TYPE=asuswrt`) → `home/.profile.wrt` (recreates the links in `/tmp/home/root` on every login) → `home/.profile` → `home/.aliases` → `home/.aliases_linux` → `home/.aliases_linux_wrt`. Verify with `dotinfo` and `echo $DOTFILES_HOME $ALIASES_HOME` (expect `/opt/root` and `/opt/root/dotfiles/home`).

Without USB, clone to `/jffs/root/dotfiles` instead and set `DOTFILES_HOME="/jffs/root"` in the installed `/jffs/configs/profile.add`; `.profile.merlin` honours a preset `DOTFILES_HOME`. The repo's [`profile.add`](merlin/profile.add) remains the standalone, Merlin-only fallback — don't install both, or its aliases will just be overwritten by the shared ones. Once loaded, `dotupdate` pulls the repo and re-runs `dotsync.sh`.

---

### 2. OpenWrt (`router/openwrt/`)

Optimized for modern OpenWrt releases (24.x+ / snapshots) using the `apk` package manager.

* **Convert Router to Dumb AP ([`convertap.sh`](openwrt/convertap.sh))**:
  Converts an OpenWrt router into an access point on a target subnet:
  ```bash
  # Convert to AP on 10.100.10.0/24 (AP IP: 10.100.10.2, Gateway: 10.100.10.1)
  sh /root/convertap.sh 10.100.10

  # Or specify custom subnet prefix
  sh /root/convertap.sh 192.168.1
  ```
  The script disables local DHCP/RA (`odhcpd`), deletes standalone WAN interfaces, dynamically bridges the physical WAN port into the LAN bridge (`br-lan`), assigns static IP/DNS/gateway, and disables local resolver and firewall daemons (`dnsmasq`, `odhcpd`, `firewall`).

* **Package Restoration ([`restore-packages.sh`](openwrt/restore-packages.sh))**:
  Batch installs packages from `installed_packages.txt` via `apk add`.

* **USB `/opt` Automount ([`usbmount.sh`](openwrt/usbmount.sh))**:
  Installs `block-mount` and `e2fsprogs`, and registers the USB drive with filesystem label `opt` in `/etc/config/fstab` mounted to `/opt`.

* **Hardware Recovery ([`recovery.md`](openwrt/recovery.md))**:
  Contains bootloader recovery, TFTP flashing, and serial pinout documentation for Qualcomm IPQ807x devices (Linksys LN1301 / MX4300).

#### Enabling dotfiles aliases (repo cloned on the router)

Routers never use GNU Stow: the firmware login file is only a small bootloader, the aliases stay in the cloned repo (reached via `ALIASES_HOME`), and [`dotsync.sh`](../common/scripts/dotsync.sh) in router mode links only `dotfiles`, `.vimrc`, `.vim`, and `.config` into `/root`. Never symlink `/root/.profile` to `home/.profile`, and don't edit the repo's `home/.profile` for this — only the router's own `/root/.profile` changes, and only to the bootloader below.

* **Login home vs. persistent storage:** the login home is `/root` on the overlay (about 115 MB on an MX4300, and wiped by a `sysupgrade` that doesn't keep settings). Keep the clone on USB at `/opt/root` (see [`usbmount.sh`](openwrt/usbmount.sh)); without USB, use `/root/dotfiles` as the fallback.
* **Prerequisites:** `/opt` mounted, and `git` installed.

```bash
# Clone to persistent USB storage
apk update && apk add git
mkdir -p /opt/root
git clone --depth=1 https://github.com/anirudhra/dotfiles /opt/root/dotfiles

# Install the bootloader as /root/.profile (copy it, don't symlink it,
# so you still get a shell if the USB drive isn't mounted)
cp /root/.profile /root/.profile.orig 2>/dev/null
cp /opt/root/dotfiles/router/openwrt/dot_profile /root/.profile

# Link the supporting files into /root, then re-login
DOTFILES_HOME=/opt/root WRT_LINK_HOME=/root sh /opt/root/dotfiles/common/scripts/dotsync.sh
exit  # SSH back in
```

Sourcing chain: `/root/.profile` ([`dot_profile`](openwrt/dot_profile)) → `home/.profile.openwrt` → `home/.profile.wrt` (recreates the links in `/root` on every login) → `home/.profile` → `home/.aliases` → `home/.aliases_linux` → `home/.aliases_linux_wrt`. Verify with `dotinfo`, `alias | grep uci`, and `echo $DOTFILES_HOME $ALIASES_HOME` (expect `/opt/root` and `/opt/root/dotfiles/home`).

Without USB, clone to `/root/dotfiles` instead and change `ROOT_HOME`/`DOTFILES_HOME` in the installed `/root/.profile` copy to `/root`; `.profile.openwrt` honours a preset `DOTFILES_HOME` and otherwise prefers `/opt/root` when it exists. After a `sysupgrade` that wipes the overlay, the clone on `/opt` survives — just redo the `cp ... /root/.profile` step. Once loaded, `dotupdate` pulls the repo and re-runs `dotsync.sh`.

---

### 3. DD-WRT (`router/ddwrt/`)

Scripts and operational runbooks for DD-WRT builds with Entware:

* **Entware Multi-Architecture Installer ([`entware_install.sh`](ddwrt/entware_install.sh))**:
  Detects the router's CPU architecture (`mips`, `mipsel`, `armv5`, `armv7`, `aarch64`), downloads the appropriate Entware installer, initializes `/opt`, updates repositories, and offers an interactive menu to install packages from `entware_packages.txt`.
  ```bash
  # Run from router terminal
  sh entware_install.sh
  ```

* **SmartDNS Adblocking ([`ddwrt-adblock-s.sh`](ddwrt/ddwrt-adblock-s.sh))**:
  Downloads ad-blocking blacklists, cleans and deduplicates domains, applies custom whitelists, and compiles a SmartDNS configuration file into `/tmp/smartdns.conf`.

#### Enabling dotfiles aliases (repo cloned on the router)

Routers never use GNU Stow: the login file is only a small bootloader recreated at boot, the aliases stay in the cloned repo (reached via `ALIASES_HOME`), and [`dotsync.sh`](../common/scripts/dotsync.sh) in router mode links only `dotfiles`, `.vimrc`, `.vim`, and `.config` into the login home. Never point the login file at `home/.profile` directly.

* **Login home vs. persistent storage:** the login home is RAM (`/tmp/root`, wiped on every reboot), so DD-WRT has no persistent `.profile` to edit. Keep the clone on USB (`/opt/root`, via Entware) or, failing that, on JFFS (`/jffs/root`), and recreate the login file from the Startup commands instead.
* **Prerequisites:** a USB drive mounted at `/opt` with Entware installed ([`entware_install.sh`](ddwrt/entware_install.sh) or [`commands/entware.md`](ddwrt/commands/entware.md)), `git` from Entware, and the Entware init (`rc.unslung start`) already in your Startup commands.

```bash
# Clone to persistent USB storage
opkg install git git-http
mkdir -p /opt/root
git clone --depth=1 https://github.com/anirudhra/dotfiles /opt/root/dotfiles

# Link the supporting files into the RAM login home for this session
DOTFILES_HOME=/opt/root WRT_LINK_HOME=/tmp/root sh /opt/root/dotfiles/common/scripts/dotsync.sh
```

Then make it survive reboots: in **Administration > Commands > Startup**, keep the "Login Shell Setup" block from [`commands/startupcmd.md`](ddwrt/commands/startupcmd.md), which recreates `/tmp/root/.ashrc` after `/opt` mounts, and **Save Startup**:

```bash
cat <<'EOF' > /tmp/root/.ashrc
export ROOT_HOME="/opt/root"
export JFFS_HOME="/jffs"
export DOTFILES_HOME="${ROOT_HOME}"
[ -r "${DOTFILES_HOME}/dotfiles/home/.profile.ddwrt" ] &&
  . "${DOTFILES_HOME}/dotfiles/home/.profile.ddwrt"
EOF
```

Re-login (or reboot) to pick it up. Sourcing chain: `/tmp/root/.ashrc` → `home/.profile.ddwrt` (loads `/opt/etc/profile`, i.e. Entware, first) → `home/.profile.wrt` (recreates the links in `/tmp/root` on every login) → `home/.profile` → `home/.aliases` → `home/.aliases_linux` → `home/.aliases_linux_wrt`. Verify with `dotinfo`, `alias | grep nv`, and `echo $DOTFILES_HOME $ALIASES_HOME` (expect `/opt/root` and `/opt/root/dotfiles/home`).

Without USB, clone to `/jffs/root/dotfiles` instead and set `DOTFILES_HOME="/jffs/root"` in the `.ashrc` block in Startup; `.profile.ddwrt` honours a preset `DOTFILES_HOME` and otherwise prefers `/opt/root` when it exists. Once loaded, `dotupdate` pulls the repo and re-runs `dotsync.sh`.

* **WebUI Command Recipes ([`commands/`](ddwrt/commands/))**:
  DD-WRT NVRAM scripts configured via **Administration > Commands**:
  * `startupcmd.md`: Startup hooks to mount drives and start Entware (`rc.unslung`).
  * `logging.md` & `usbcroncmds.md`: Redirects `syslogd` to USB storage (`/opt/logs/system`) with symlink to `/jffs/messages`.
    > [!IMPORTANT]
    > When scheduling periodic log rotation in cron, truncate the file in-place (`: > /opt/logs/system`) rather than `rm`, so active file descriptors and symlinks remain intact without restarting `syslogd`.
  * `firewallcmd.md`: Custom iptables filtering and NAT rules.
  * `wireguard.md`: WireGuard tunnel startup scripts.
