#!/bin/sh
# ==============================================================================
# ddwrt_to_openwrt_import.sh (v2)
# ==============================================================================
# PURPOSE:
#   Imports a migration bundle produced by ddwrt_to_openwrt_export.sh into
#   OpenWrt (Linksys MX4300, Qualcommax NSS build) using native UCI and fw4
#   (nftables).
#
# WHAT IT DOES:
#   1. Backs up existing /etc/config/ to /tmp/openwrt-config-backup-<timestamp>/
#   2. Extracts /tmp/ddwrt-migration-bundle.tar.gz into /tmp/ddwrt-export/
#   3. Writes /etc/config/network (br-lan, br-iot, br-guest, br-media + IGMP)
#   4. Writes /etc/config/dhcp honoring dnsmasq_options (no-resolv, strict-order,
#      expand-hosts, local=/lan/, domain=lan, per-bridge dhcp-option) and
#      imports all static DHCP reservations
#   5. Writes /etc/config/wireless for all three ath11k radios
#   6. Writes /etc/config/firewall (zones, forwardings, DNS redirect, port
#      forwards, multicast & server rules), /etc/nftables.d/10-multicast-ttl.nft,
#      and enables net.ipv4.conf.all.mc_forwarding in /etc/sysctl.conf
#   7. Runs `fw4 check` to validate firewall syntax before reloading
#
# USAGE:
#   ./ddwrt_to_openwrt_import.sh [/path/to/ddwrt-migration-bundle.tar.gz]
#
# NOTES:
#   - Does NOT automatically reload services; review the staged configs and
#     run the printed reload command when ready.
#   - If the bundle was exported in REDACTED mode, replace <REPLACE_PSK> in
#     /etc/config/wireless before reloading Wi-Fi.
#   - If AdGuard Home binds port 53 on OpenWrt, change dnsmasq's port in
#     /etc/config/dhcp (e.g. option port '54' or '0') before starting AdGuard.
# ==============================================================================
set -eu

ARCHIVE="${1:-/tmp/ddwrt-migration-bundle.tar.gz}"
OUT_DIR="/tmp/ddwrt-export"
TARGET_PATH="/tmp/ddwrt-migration-bundle.tar.gz"
BACKUP_DIR="/tmp/openwrt-config-backup-$(date +%Y%m%d-%H%M%S)"

cat <<EOF
====================================================================
DD-WRT TO OPENWRT IMPORT SCRIPT (ddwrt_to_openwrt_import.sh)
====================================================================
Translates a DD-WRT migration bundle into OpenWrt-native UCI configs
(network, dhcp + dnsmasq_options + static leases, wireless,
firewall/fw4, nftables multicast TTL rule, and sysctl) for the
Linksys MX4300.
====================================================================

====================================================================
BACKUP FILE LOCATION & TRANSFER INSTRUCTIONS
====================================================================
Exported bundle (on DD-WRT):   /tmp/ddwrt-migration-bundle.tar.gz
Unpacked files  (on DD-WRT):   ${OUT_DIR}/
Required destination (OpenWrt): ${TARGET_PATH}

Before running ddwrt_to_openwrt_import.sh on OpenWrt, move the bundle
from DD-WRT to OpenWrt (replace 192.168.1.1 with your OpenWrt IP):
  scp /tmp/ddwrt-migration-bundle.tar.gz root@192.168.1.1:${TARGET_PATH}
====================================================================

EOF

if [ ! -f "$ARCHIVE" ]; then
    echo "Error: Archive $ARCHIVE not found." >&2
    echo "Usage: $0 [/path/to/ddwrt-migration-bundle.tar.gz]" >&2
    exit 1
fi

echo "[1/7] Backing up current OpenWrt configs to $BACKUP_DIR..."
mkdir -p "$BACKUP_DIR"
cp -a /etc/config "$BACKUP_DIR/"

echo "[2/7] Extracting migration bundle..."
rm -rf "$OUT_DIR"
tar -xzf "$ARCHIVE" -C /tmp

get_nv() {
    local file="$1" key="$2" default="${3:-}"
    val=$(grep -m1 "^${key}=" "$file" 2>/dev/null | cut -d'=' -f2- || true)
    printf '%s' "${val:-$default}"
}

CORE="$OUT_DIR/core-nvram.txt"
WIFI="$OUT_DIR/wireless-nvram.txt"
HOSTS="$OUT_DIR/dhcp-hosts.txt"
DNSMASQ_OPTS="$OUT_DIR/dnsmasq_options.conf"

LAN_IP=$(get_nv "$CORE" "lan_ipaddr" "10.100.10.1")
IOT_IP=$(get_nv "$CORE" "br1_ipaddr" "192.168.130.1")
GUEST_IP=$(get_nv "$CORE" "br2_ipaddr" "172.16.10.1")
MEDIA_IP=$(get_nv "$CORE" "br3_ipaddr" "10.0.10.1")

# Parse dnsmasq flags from dnsmasq_options.conf if present
NORESOLV=0
STRICTORDER=1
EXPANDHOSTS=1
DOMAIN_NAME=$(get_nv "$CORE" "domain" "lan")
if [ -f "$DNSMASQ_OPTS" ]; then
    grep -q '^no-resolv' "$DNSMASQ_OPTS" && NORESOLV=1
    grep -q '^strict-order' "$DNSMASQ_OPTS" && STRICTORDER=1
    grep -q '^expand-hosts' "$DNSMASQ_OPTS" && EXPANDHOSTS=1
    dval=$(grep -m1 '^domain=' "$DNSMASQ_OPTS" | cut -d'=' -f2- || true)
    [ -n "$dval" ] && DOMAIN_NAME="$dval"
fi

PSK_MORPHEUS=$(get_nv "$WIFI" "wlan0_wpa_psk" "<REPLACE_PSK>")
PSK_MERO=$(get_nv "$WIFI" "wlan0.1_wpa_psk" "<REPLACE_PSK>")
PSK_TRINITY=$(get_nv "$WIFI" "wlan1_wpa_psk" "<REPLACE_PSK>")
PSK_CYPHER=$(get_nv "$WIFI" "wlan1.1_wpa_psk" "<REPLACE_PSK>")
PSK_ORACLE=$(get_nv "$WIFI" "wlan1.2_wpa_psk" "<REPLACE_PSK>")
PSK_NEO=$(get_nv "$WIFI" "wlan2_wpa_psk" "<REPLACE_PSK>")

echo "[3/7] Writing /etc/config/network..."
cat <<EOF > /etc/config/network
config interface 'loopback'
	option device 'lo'
	option proto 'static'
	option ipaddr '127.0.0.1'
	option netmask '255.0.0.0'

config globals 'globals'
	option ula_prefix 'auto'

config device
	option name 'br-lan'
	option type 'bridge'
	list ports 'lan1'
	list ports 'lan2'
	option igmp_snooping '1'
	option multicast_querier '1'

config interface 'lan'
	option device 'br-lan'
	option proto 'static'
	option ipaddr '${LAN_IP}'
	option netmask '255.255.255.0'
	option ip6assign '64'

config device
	option name 'br-iot'
	option type 'bridge'
	list ports 'lan3'
	option igmp_snooping '1'
	option multicast_querier '1'

config interface 'iot'
	option device 'br-iot'
	option proto 'static'
	option ipaddr '${IOT_IP}'
	option netmask '255.255.255.0'

config device
	option name 'br-guest'
	option type 'bridge'
	option igmp_snooping '1'
	option multicast_querier '1'

config interface 'guest'
	option device 'br-guest'
	option proto 'static'
	option ipaddr '${GUEST_IP}'
	option netmask '255.255.255.0'

config device
	option name 'br-media'
	option type 'bridge'
	option igmp_snooping '1'
	option multicast_querier '1'

config interface 'media'
	option device 'br-media'
	option proto 'static'
	option ipaddr '${MEDIA_IP}'
	option netmask '255.255.255.0'

config interface 'wan'
	option device 'wan'
	option proto 'dhcp'

config interface 'wan6'
	option device 'wan'
	option proto 'dhcpv6'
EOF

echo "[4/7] Writing /etc/config/dhcp and importing static leases..."
cat <<EOF > /etc/config/dhcp
config dnsmasq
	option domainneeded '1'
	option localise_queries '1'
	option rebind_protection '0'
	option local '/${DOMAIN_NAME}/'
	option domain '${DOMAIN_NAME}'
	option expandhosts '${EXPANDHOSTS}'
	option cachesize '1500'
	option strictorder '${STRICTORDER}'
	option noresolv '${NORESOLV}'
	option authoritative '1'
	option readethers '1'
	option leasefile '/tmp/dhcp.leases'

config dhcp 'lan'
	option interface 'lan'
	option start '101'
	option limit '150'
	option leasetime '24h'
	list dhcp_option '3,${LAN_IP}'
	list dhcp_option '6,${LAN_IP}'

config dhcp 'iot'
	option interface 'iot'
	option start '100'
	option limit '100'
	option leasetime '24h'
	list dhcp_option '3,${IOT_IP}'
	list dhcp_option '6,${IOT_IP}'

config dhcp 'guest'
	option interface 'guest'
	option start '100'
	option limit '50'
	option leasetime '24h'
	list dhcp_option '3,${GUEST_IP}'
	list dhcp_option '6,${GUEST_IP}'

config dhcp 'media'
	option interface 'media'
	option start '100'
	option limit '50'
	option leasetime '24h'
	list dhcp_option '3,${MEDIA_IP}'
	list dhcp_option '6,${MEDIA_IP}'

config dhcp 'wan'
	option interface 'wan'
	option ignore '1'
EOF

# Merge dhcp-host entries from both dhcp-hosts.txt and dnsmasq_options.conf (deduplicated)
HOST_TMP="/tmp/dhcp-hosts-merged.txt"
{
    [ -s "$HOSTS" ] && cat "$HOSTS"
    [ -s "$DNSMASQ_OPTS" ] && grep -E '^dhcp-host=' "$DNSMASQ_OPTS" || true
} | sort -u > "$HOST_TMP"

HOST_COUNT=0
if [ -s "$HOST_TMP" ]; then
    sed 's/^dhcp-host=//' "$HOST_TMP" | while IFS=',' read -r mac ip name; do
        [ -z "$mac" ] || [ -z "$ip" ] && continue
        uci add dhcp host >/dev/null
        [ -n "$name" ] && uci set dhcp.@host[-1].name="$name"
        uci set dhcp.@host[-1].mac="$mac"
        uci set dhcp.@host[-1].ip="$ip"
    done
    uci commit dhcp
    HOST_COUNT=$(wc -l < "$HOST_TMP")
fi
rm -f "$HOST_TMP"
echo "  -> Imported ${HOST_COUNT} static DHCP host reservation(s)."

echo "[5/7] Writing /etc/config/wireless..."
cat <<EOF > /etc/config/wireless
config wifi-device 'radio0'
	option type 'mac80211'
	option band '5g'
	option channel '56'
	option htmode 'HE80'
	option country 'US'
	option txpower '20'
	option cell_density '0'

config wifi-iface 'default_radio0'
	option device 'radio0'
	option network 'media'
	option mode 'ap'
	option ssid 'Morpheus'
	option encryption 'sae-mixed'
	option key '${PSK_MORPHEUS}'
	option dtim_period '2'

config wifi-iface 'guest_radio0'
	option device 'radio0'
	option network 'guest'
	option mode 'ap'
	option ssid 'Mero'
	option encryption 'sae'
	option key '${PSK_MERO}'
	option isolate '1'
	option dtim_period '2'

config wifi-device 'radio1'
	option type 'mac80211'
	option band '2g'
	option channel '5'
	option htmode 'HE20'
	option country 'US'
	option txpower '20'
	option cell_density '0'

config wifi-iface 'default_radio1'
	option device 'radio1'
	option network 'media'
	option mode 'ap'
	option ssid 'Trinity'
	option encryption 'psk2'
	option key '${PSK_TRINITY}'
	option dtim_period '2'

config wifi-iface 'iot_radio1'
	option device 'radio1'
	option network 'iot'
	option mode 'ap'
	option ssid 'Cypher'
	option encryption 'psk2'
	option key '${PSK_CYPHER}'
	option isolate '1'
	option dtim_period '2'

config wifi-iface 'oracle_radio1'
	option device 'radio1'
	option network 'media'
	option mode 'ap'
	option ssid 'Oracle'
	option encryption 'sae-mixed'
	option key '${PSK_ORACLE}'
	option dtim_period '2'

config wifi-device 'radio2'
	option type 'mac80211'
	option band '5g'
	option channel '132'
	option htmode 'HE80'
	option country 'US'
	option txpower '20'
	option cell_density '0'

config wifi-iface 'default_radio2'
	option device 'radio2'
	option network 'lan'
	option mode 'ap'
	option ssid 'Neo'
	option encryption 'sae-mixed'
	option key '${PSK_NEO}'
	option dtim_period '2'
EOF

echo "[6/7] Writing /etc/config/firewall, multicast TTL rule, and sysctl..."
cat <<EOF > /etc/config/firewall
config defaults
	option input 'ACCEPT'
	option output 'ACCEPT'
	option forward 'REJECT'
	option synflood_protect '1'

config zone
	option name 'lan'
	list network 'lan'
	option input 'ACCEPT'
	option output 'ACCEPT'
	option forward 'ACCEPT'

config zone
	option name 'wan'
	list network 'wan'
	list network 'wan6'
	option input 'REJECT'
	option output 'ACCEPT'
	option forward 'REJECT'
	option masq '1'
	option mtu_fix '1'

config zone
	option name 'iot'
	list network 'iot'
	option input 'REJECT'
	option output 'ACCEPT'
	option forward 'REJECT'

config zone
	option name 'guest'
	list network 'guest'
	option input 'REJECT'
	option output 'ACCEPT'
	option forward 'REJECT'

config zone
	option name 'media'
	list network 'media'
	option input 'REJECT'
	option output 'ACCEPT'
	option forward 'REJECT'

config forwarding
	option src 'lan'
	option dest 'wan'
config forwarding
	option src 'iot'
	option dest 'wan'
config forwarding
	option src 'guest'
	option dest 'wan'
config forwarding
	option src 'media'
	option dest 'wan'
config forwarding
	option src 'lan'
	option dest 'media'
config forwarding
	option src 'guest'
	option dest 'media'

config redirect
	option name 'WireGuard'
	option src 'wan'
	option src_dport '56621'
	option dest 'lan'
	option dest_ip '10.100.10.63'
	option dest_port '56621'
	option proto 'udp'
	option target 'DNAT'

config redirect
	option name 'DNS-Redirect-IoT'
	option src 'iot'
	option src_dport '53'
	option dest 'lan'
	option dest_ip '${LAN_IP}'
	option dest_port '53'
	option proto 'udp'
	option target 'DNAT'

config redirect
	option name 'DNS-Redirect-Guest'
	option src 'guest'
	option src_dport '53'
	option dest 'lan'
	option dest_ip '${LAN_IP}'
	option dest_port '53'
	option proto 'udp'
	option target 'DNAT'

config redirect
	option name 'DNS-Redirect-Media'
	option src 'media'
	option src_dport '53'
	option dest 'lan'
	option dest_ip '${LAN_IP}'
	option dest_port '53'
	option proto 'udp'
	option target 'DNAT'

config rule
	option name 'Allow-IoT-Discovery'
	option src 'iot'
	option proto 'udp'
	option dest_port '53 67 1900 5353'
	option target 'ACCEPT'

config rule
	option name 'Allow-Guest-Discovery'
	option src 'guest'
	option proto 'udp'
	option dest_port '53 67 1900 5353'
	option target 'ACCEPT'

config rule
	option name 'Allow-Media-Discovery'
	option src 'media'
	option proto 'udp'
	option dest_port '53 67 1900 5353'
	option target 'ACCEPT'

config rule
	option name 'Allow-IGMP-All'
	option src '*'
	option proto 'igmp'
	option target 'ACCEPT'

config rule
	option name 'Allow-Multicast-Fwd'
	option src '*'
	option dest '*'
	option dest_ip '224.0.0.251 239.255.255.250'
	option target 'ACCEPT'

config rule
	option name 'HASS-to-IoT'
	option src 'lan'
	option src_ip '10.100.10.64'
	option dest 'iot'
	option target 'ACCEPT'

config rule
	option name 'Media-to-MusicAssistant'
	option src 'media'
	option dest 'lan'
	option dest_ip '10.100.10.64'
	option proto 'tcp'
	option dest_port '8095 8097'
	option target 'ACCEPT'

config rule
	option name 'Media-to-Jellyfin'
	option src 'media'
	option dest 'lan'
	option dest_ip '10.100.10.60'
	option proto 'tcp'
	option dest_port '8096'
	option target 'ACCEPT'

config rule
	option name 'Media-to-Audio-TCP'
	option src 'media'
	option dest 'lan'
	option dest_ip '10.100.10.61'
	option proto 'tcp'
	option dest_port '4533 3689 9000 3483 49152-65535'
	option target 'ACCEPT'

config rule
	option name 'Media-to-Audio-UDP'
	option src 'media'
	option dest 'lan'
	option dest_ip '10.100.10.61'
	option proto 'udp'
	option dest_port '3483 32768-65535'
	option target 'ACCEPT'

config rule
	option name 'Media-to-Sunshine-TCP'
	option src 'media'
	option dest 'lan'
	list dest_ip '10.100.10.37'
	list dest_ip '10.100.10.38'
	option proto 'tcp'
	option dest_port '47984 47989 48010'
	option target 'ACCEPT'

config rule
	option name 'Media-to-Sunshine-UDP'
	option src 'media'
	option dest 'lan'
	list dest_ip '10.100.10.37'
	list dest_ip '10.100.10.38'
	option proto 'udp'
	option dest_port '47998 47999 48000 48002 48010'
	option target 'ACCEPT'

config rule
	option name 'Allow-AirPlay-TCP'
	option src '*'
	option dest '*'
	option proto 'tcp'
	option dest_port '5000 7000'
	option target 'ACCEPT'

config rule
	option name 'Allow-AirPlay-UDP'
	option src '*'
	option dest '*'
	option proto 'udp'
	option dest_port '6001 6002 32768-65535'
	option target 'ACCEPT'
EOF

mkdir -p /etc/nftables.d
cat <<'EOF' > /etc/nftables.d/10-multicast-ttl.nft
chain mangle_prerouting_custom {
    type filter hook prerouting priority mangle; policy accept;
    udp dport { 5353, 1900 } ip ttl set 2
}
EOF

grep -q 'net.ipv4.conf.all.mc_forwarding' /etc/sysctl.conf ||     echo 'net.ipv4.conf.all.mc_forwarding=1' >> /etc/sysctl.conf

echo "[7/7] Validating firewall syntax..."
fw4 check

echo ""
echo "Migration staged cleanly! Backup saved to: $BACKUP_DIR"
echo "If exported without --noredact, update <REPLACE_PSK> in /etc/config/wireless first."
echo "Then apply with:"
echo "  sysctl -p && /etc/init.d/network reload && /etc/init.d/dnsmasq restart && fw4 reload && wifi reload"
