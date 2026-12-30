# DD-WRT to OpenWrt Migration Scripts (Linksys MX4300)

A repeatable pair of POSIX shell scripts to export configuration from a live DD-WRT Linksys MX4300 and import it into OpenWrt (`fw4` / `nftables` / UCI).

## Files

- **`ddwrt_to_openwrt_export.sh`** — Runs on **DD-WRT**. Exports custom scripts (`rc_firewall`, `rc_startup`, `rc_usb`), core network/bridge/DHCP/DDNS NVRAM keys, wireless settings, and static DHCP reservations into `/tmp/ddwrt-migration-bundle.tar.gz`.
- **`ddwrt_to_openwrt_import.sh`** — Runs on **OpenWrt**. Backs up existing `/etc/config/*` files, unpacks the bundle, writes UCI configs (`network`, `dhcp`, `wireless`, `firewall`), adds the multicast TTL `nftables` rule and `mc_forwarding` sysctl setting, and runs `fw4 check`.

## Usage

### 1. Export from DD-WRT

```sh
chmod +x /tmp/ddwrt_to_openwrt_export.sh

# Default: REDACTED mode (safe to share for review/troubleshooting)
/tmp/ddwrt_to_openwrt_export.sh

# Live migration: UNREDACTED mode (includes plaintext Wi-Fi PSKs and credentials)
/tmp/ddwrt_to_openwrt_export.sh --noredact
# (or: NOREDACT=1 /tmp/ddwrt_to_openwrt_export.sh)
```

- **Default (`REDACTED`)**: Replaces passwords, Wi-Fi PSKs, DDNS tokens, SNMP communities, RADIUS passphrases, and SSH/VPN private keys with `<REDACTED>` or `[REDACTED_PEM_BLOCK]`. Custom shell scripts (`rc_firewall.sh`, `rc_startup.sh`, `rc_usb.sh`) are copied verbatim—review them before sharing if they contain hardcoded secrets.
- **`--noredact` (`UNREDACTED`)**: Exports secrets in plaintext for direct migration. Never upload, email, or commit the resulting bundle.

### 2. Transfer the Bundle to OpenWrt

Copy the archive from DD-WRT to `/tmp/ddwrt-migration-bundle.tar.gz` on your OpenWrt router (replace `192.168.1.1` with your OpenWrt IP):

```sh
scp /tmp/ddwrt-migration-bundle.tar.gz root@192.168.1.1:/tmp/ddwrt-migration-bundle.tar.gz
```

### 3. Import on OpenWrt

```sh
chmod +x /tmp/ddwrt_to_openwrt_import.sh
/tmp/ddwrt_to_openwrt_import.sh /tmp/ddwrt-migration-bundle.tar.gz
```

If you exported in **REDACTED** mode, replace `<REPLACE_PSK>` placeholders in `/etc/config/wireless` before applying.

When ready, apply the staged configuration:

```sh
sysctl -p && /etc/init.d/network reload && /etc/init.d/dnsmasq restart && fw4 reload && wifi reload
```

### 4. Clean Up

If you used `--noredact`, delete the bundle and unpacked directory from both routers immediately after importing:

```sh
rm -rf /tmp/ddwrt-migration-bundle.tar.gz /tmp/ddwrt-export
```

## Notes & Rollback

- **Automatic backup:** Before modifying `/etc/config/`, the import script saves a timestamped copy to `/tmp/openwrt-config-backup-<timestamp>/`. To revert:
  ```sh
  cp -a /tmp/openwrt-config-backup-*/config/* /etc/config/ && reload_config
  ```
- **Manual follow-ups:** DDNS (`ddns-scripts`), mDNS reflection (`avahi-daemon`), and `tailscale` are managed natively by OpenWrt rather than via `rc_startup.sh`.
- **2.4 GHz `ath11k` note:** Running multiple SSIDs on `radio1` can trigger firmware crashes with certain Tuya clients on the MX4300. Consolidate onto a 5 GHz radio if you see reboot loops.