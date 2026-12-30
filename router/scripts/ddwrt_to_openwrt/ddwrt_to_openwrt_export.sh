#!/bin/sh
# ==============================================================================
# ddwrt_to_openwrt_export.sh (v2)
# ==============================================================================
# PURPOSE:
#   Exports DD-WRT router configuration (custom scripts, full dnsmasq_options,
#   core network/bridge/DHCP/DDNS NVRAM keys, wireless settings, and deduplicated
#   static DHCP reservations) from a live Linksys MX4300 running DD-WRT into a
#   portable tarball:
#     /tmp/ddwrt-migration-bundle.tar.gz
#
# USAGE:
#   ./ddwrt_to_openwrt_export.sh             # Default: REDACTED (safe to share)
#   ./ddwrt_to_openwrt_export.sh --noredact  # Raw secrets for live migration
#   ./ddwrt_to_openwrt_export.sh --help      # Show usage details
#
#   Environment variable override:
#     NOREDACT=1 ./ddwrt_to_openwrt_export.sh
#
# NOTES:
#   - By default, all passwords, Wi-Fi PSKs, DDNS tokens, SNMP communities,
#     RADIUS passphrases, and SSH/VPN private keys are replaced with <REDACTED>
#     or [REDACTED_PEM_BLOCK].
#   - Custom shell scripts (rc_firewall.sh, rc_startup.sh, rc_usb.sh) and
#     dnsmasq_options.conf are copied verbatim; inspect them before sharing if
#     they contain hardcoded secrets.
#   - Transfer the generated bundle to OpenWrt at /tmp/ddwrt-migration-bundle.tar.gz
#     before running ddwrt_to_openwrt_import.sh.
# ==============================================================================
set -eu

OUT_DIR="/tmp/ddwrt-export"
ARCHIVE="/tmp/ddwrt-migration-bundle.tar.gz"
TARGET_PATH="/tmp/ddwrt-migration-bundle.tar.gz"
REDACT=1

cat <<EOF
====================================================================
DD-WRT TO OPENWRT EXPORT SCRIPT (ddwrt_to_openwrt_export.sh)
====================================================================
Exports DD-WRT NVRAM settings (network, bridges, DHCP, static leases,
full dnsmasq_options, wireless, DDNS) and custom scripts (rc_firewall,
rc_startup, rc_usb) into a portable migration bundle for
ddwrt_to_openwrt_import.sh.
====================================================================

EOF

# Default: redact all secrets unless --noredact (or NOREDACT=1) is passed
for arg in "$@"; do
    case "$arg" in
        --noredact|noredact) REDACT=0 ;;
        -h|--help)
            cat <<EOF
Usage: $0 [--noredact]

  (default)    REDACTED mode: replaces all passwords, Wi-Fi PSKs, DDNS tokens,
               SNMP communities, RADIUS passphrases, and SSH/VPN private keys
               with <REDACTED> or [REDACTED_PEM_BLOCK]. Safe to share for review
               or troubleshooting.

  --noredact   UNREDACTED mode (also NOREDACT=1): exports ALL secrets in plaintext
               for direct live migration. Do NOT share, email, upload, or commit
               the resulting archive to git or cloud storage. Delete it from
               both routers immediately after importing.
EOF
            exit 0
            ;;
        *)
            echo "Unknown option: $arg" >&2
            exit 1
            ;;
    esac
done
[ "${NOREDACT:-0}" = "1" ] && REDACT=0

redact_stream() {
    awk '
      /-----BEGIN / { skip=1; print "[REDACTED_PEM_BLOCK]"; next }
      /-----END /   { skip=0; next }
      skip          { next }
      /^(http_passwd|http_username|info_passwd|samba_password|chilli_macpasswd|ddns_passwd[^=]*|radius_passphrase|snmpd_(ro|rw)community|ppp_passwd|pppoe_passwd|pptp_client_passwd|sshd_.*key|authorized_keys|oet[0-9]*_(key|ca|crt|tls_auth)|openvpncl_(key|ca|crt|tls_auth|pass)|wg[0-9]*_(private_key|preshared_key|psk))=/ {
        split($0, a, "="); print a[1] "=<REDACTED>"; next
      }
      /^[^=]*(passwd|password|passphrase|secret|token|psk|private_key|auth_key|api_key|community|sae_key|radmacpassword|wpa_gtk_rekey|gtk_rekey|wpa_strict_rekey|disable_eapol_key_retr|wnm_sleep_mode_no_keys)[^=]*=/ {
        split($0, a, "="); print a[1] "=<REDACTED>"; next
      }
      /^wl(an)?[0-9.]*_key[0-9]*=/ {
        split($0, a, "="); print a[1] "=<REDACTED>"; next
      }
      { print }
    '
}

rm -rf "$OUT_DIR"
mkdir -p "$OUT_DIR"

if [ "$REDACT" = "1" ]; then
    cat <<EOF
====================================================================
MODE: REDACTED (DEFAULT — SAFE TO SHARE)
====================================================================
- Passwords, Wi-Fi PSKs, DDNS tokens, RADIUS passphrases, SNMP
  communities, and SSH/VPN private keys are replaced with <REDACTED>
  or [REDACTED_PEM_BLOCK].
- Note: Custom shell scripts (rc_firewall.sh, rc_startup.sh, rc_usb.sh)
  and dnsmasq_options.conf are copied verbatim—check them before sharing
  if you hardcoded any secrets inside them.
- To include raw secrets for a live OpenWrt migration, re-run with:
    $0 --noredact
====================================================================

EOF
else
    cat <<EOF
====================================================================
WARNING — MODE: UNREDACTED (--noredact / NOREDACT=1)
====================================================================
- This bundle contains PLAINTEXT secrets: Wi-Fi PSKs, router/admin
  passwords, DDNS tokens, SNMP communities, and SSH/VPN private keys.
- Treat ${ARCHIVE} and ${OUT_DIR}/ as sensitive credentials:
    * Do NOT paste, upload, email, or commit them to git/cloud sync.
    * Transfer directly over an encrypted channel (scp / SFTP) only.
    * Delete both the archive and unpacked folder from DD-WRT and
      OpenWrt immediately after completing the import:
        rm -rf ${ARCHIVE} ${OUT_DIR}
====================================================================

EOF
fi

echo "[1/6] Exporting custom scripts..."
nvram get rc_firewall > "$OUT_DIR/rc_firewall.sh"
nvram get rc_startup  > "$OUT_DIR/rc_startup.sh"
nvram get rc_usb      > "$OUT_DIR/rc_usb.sh"

echo "[2/6] Exporting full dnsmasq_options..."
nvram get dnsmasq_options > "$OUT_DIR/dnsmasq_options.conf"

echo "[3/6] Exporting core network, bridge, DHCP, and DDNS settings..."
if [ "$REDACT" = "1" ]; then
    nvram show 2>/dev/null         | grep -E '^(router_name|lan_|wan_|br[0-3]_|bridges|mdhcpd|dhcp-|dhcp_|forward_port|ddns_|mdns_|cron_jobs|ipv6_)'         | redact_stream         | sort > "$OUT_DIR/core-nvram.txt"
else
    nvram show 2>/dev/null         | grep -E '^(router_name|lan_|wan_|br[0-3]_|bridges|mdhcpd|dhcp-|dhcp_|forward_port|ddns_|mdns_|cron_jobs|ipv6_)'         | sort > "$OUT_DIR/core-nvram.txt"
fi

echo "[4/6] Exporting wireless settings..."
if [ "$REDACT" = "1" ]; then
    nvram show 2>/dev/null         | grep -E '^(wlan[0-9._]*|wl[0-9._]*|radio[0-9._]*)'         | redact_stream         | sort > "$OUT_DIR/wireless-nvram.txt"
else
    nvram show 2>/dev/null         | grep -E '^(wlan[0-9._]*|wl[0-9._]*|radio[0-9._]*)'         | sort > "$OUT_DIR/wireless-nvram.txt"
fi

echo "[5/6] Exporting static DHCP reservations (from both dnsmasq_options and nvram)..."
{
    grep -E '^dhcp-host=' "$OUT_DIR/dnsmasq_options.conf" 2>/dev/null || true
    nvram show 2>/dev/null | grep -E '^dhcp-host=' || true
} | sort -u > "$OUT_DIR/dhcp-hosts.txt"
echo "  -> Found $(wc -l < "$OUT_DIR/dhcp-hosts.txt") unique static DHCP reservation(s)."

echo "[6/6] Creating archive: $ARCHIVE"
tar -czf "$ARCHIVE" -C /tmp ddwrt-export

ls -lh "$ARCHIVE"

cat <<EOF

====================================================================
BACKUP FILE LOCATION & TRANSFER INSTRUCTIONS
====================================================================
Exported bundle (on DD-WRT):   ${ARCHIVE}
Unpacked files  (on DD-WRT):   ${OUT_DIR}/
Required destination (OpenWrt): ${TARGET_PATH}

Before running ddwrt_to_openwrt_import.sh on OpenWrt, move the bundle
from DD-WRT to OpenWrt (replace 192.168.1.1 with your OpenWrt IP):
  scp ${ARCHIVE} root@192.168.1.1:${TARGET_PATH}
====================================================================
EOF
