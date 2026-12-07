#!/bin/bash
#
# Script starts an RTSP/HTTPS stream from a KD110 doorbell.
# Provide credentials via KD110_ID / KD110_LOGIN env vars, flags, or interactive prompt.
set -euo pipefail

# Non-secret defaults
DEFAULT_STREAMFILE="/mnt/pve-sata-ssd/ssd-data/nvr/tplink/doorbell/kd110.mp4"
DEFAULT_IP="192.168.4.19"
DEFAULT_PORT="19443"

# Initialize variables (prefer env vars over CLI flags for secrets)
ID="${KD110_ID:-}"
LOGIN="${KD110_LOGIN:-}"
STREAMFILE="${DEFAULT_STREAMFILE}"
IP="${DEFAULT_IP}"
PORT="${DEFAULT_PORT}"
CACERT="${KD110_CACERT:-}"
INSECURE=0

usage() {
    cat << EOF
Usage: $0 [OPTIONS]

Options:
    -i, --id USERNAME        Username for authentication (or set KD110_ID)
    -l, --login PASSWORD     Password for authentication (prefer KD110_LOGIN env or prompt)
    -f, --file PATH          Output file path (default: ${DEFAULT_STREAMFILE})
    -a, --address IP         Doorbell IP address (default: ${DEFAULT_IP})
    -p, --port PORT          Doorbell port (default: ${DEFAULT_PORT})
    --cacert FILE            Path to CA/self-signed cert PEM to verify TLS (or set KD110_CACERT)
    --insecure               Explicitly allow unverified self-signed TLS cert (not recommended)
    -h, --help               Show this help message

Examples:
    KD110_ID=user KD110_LOGIN=secret $0 --cacert /path/to/kd110.pem
    $0 -i user -a 192.168.1.100 -p 8080 --insecure   # Prompts for password
EOF
}

# Parse command line arguments
while [[ $# -gt 0 ]]; do
    case $1 in
        -i|--id)
            ID="$2"
            shift 2
            ;;
        -l|--login)
            LOGIN="$2"
            shift 2
            ;;
        -f|--file)
            STREAMFILE="$2"
            shift 2
            ;;
        -a|--address)
            IP="$2"
            shift 2
            ;;
        -p|--port)
            PORT="$2"
            shift 2
            ;;
        --cacert)
            CACERT="$2"
            shift 2
            ;;
        --insecure)
            INSECURE=1
            shift
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        *)
            echo "Unknown option: $1" >&2
            usage >&2
            exit 1
            ;;
    esac
done

# Prompt interactively for missing password when attached to a TTY
if [[ -z "$LOGIN" && -t 0 ]]; then
    read -r -s -p "Doorbell password for ${ID:-user}: " LOGIN
    echo ""
fi

# Validate required parameters
if [[ -z "$ID" || -z "$LOGIN" || -z "$STREAMFILE" || -z "$IP" || -z "$PORT" ]]; then
    echo "Error: Credentials (KD110_ID / KD110_LOGIN) and connection parameters are required." >&2
    usage >&2
    exit 1
fi

# Create output directory if it doesn't exist
output_dir=$(dirname "$STREAMFILE")
if [[ ! -d "$output_dir" ]]; then
    echo "Creating output directory: $output_dir"
    mkdir -p "$output_dir"
fi

echo "Starting KD110 stream with parameters:"
echo "  Username: $ID"
echo "  IP Address: $IP"
echo "  Port: $PORT"
echo "  Output File: $STREAMFILE"
echo ""

# Escape backslashes and double quotes for curl --config
escape_curl_val() {
    local v="$1"
    v="${v//\\/\\\\}"
    v="${v//\"/\\\"}"
    printf '%s' "$v"
}

curl_args=(--fail --silent --show-error --ignore-content-length --output -)
if [[ -n "$CACERT" ]]; then
    curl_args+=(--cacert "$CACERT")
elif [[ "$INSECURE" -eq 1 ]]; then
    curl_args+=(--insecure)
fi

esc_id="$(escape_curl_val "$ID")"
esc_login="$(escape_curl_val "$LOGIN")"

# Pass credentials via process substitution so they never appear in ps / /proc/*/cmdline
curl "${curl_args[@]}" \
    --config <(printf 'user = "%s:%s"\n' "$esc_id" "$esc_login") \
    "https://${IP}:${PORT}/https/stream/mixed?video=h264&audio=g711&resolution=hd&deviceId=CAFEDEADBEAFCAFEDEADBEAFCAFEDEADBEAFCAFE" \
    | ffmpeg -y -i - "${STREAMFILE}"
