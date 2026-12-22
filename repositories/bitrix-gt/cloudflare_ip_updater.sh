#!/usr/bin/env bash
set -euo pipefail

url="https://api.cloudflare.com/client/v4/ips"
config="/etc/nginx/bx/maps/cloudflare.conf"
temporary=$(mktemp -d "$(dirname "$config")/.cloudflare.XXXXXXXX")
trap 'rm -rf -- "$temporary"' EXIT

# EX_TEMPFAIL (75) distinguishes unavailable or invalid API responses from local errors.
fetch_ranges() {
    local status
    curl --fail --silent --show-error --connect-timeout 5 --max-time 15 \
        "$url" -o "$temporary/ips.json" || {
        status=$?
        # Retry DNS, connection, HTTP, TLS and transfer errors. Keep local failures fatal.
        case "$status" in
            5|6|7|16|18|22|28|35|52|55|56|60|92) return 75 ;;
            *) return "$status" ;;
        esac
    }

    python3 - "$temporary/ips.json" <<'PY'
import ipaddress
import json
import sys

try:
    with open(sys.argv[1], encoding="utf-8") as response:
        data = json.load(response)
    if data["success"] is not True:
        raise ValueError("API returned success=false")
    print("# Cloudflare IP ranges")
    for version in (4, 6):
        key = f"ipv{version}_cidrs"
        ranges = data["result"][key]
        if not isinstance(ranges, list) or not ranges:
            raise ValueError(f"empty or invalid {key}")
        for cidr in ranges:
            if not isinstance(cidr, str) or "/" not in cidr or "%" in cidr:
                raise ValueError(f"invalid CIDR in {key}")
            network = ipaddress.ip_network(cidr)
            if network.version != version or network.prefixlen == 0:
                raise ValueError(f"unexpected network in {key}")
            print(f"set_real_ip_from {network};")
except (ValueError, KeyError, TypeError) as error:
    print(f"Invalid Cloudflare API response: {error}", file=sys.stderr)
    sys.exit(75)
PY
}

for attempt in 1 2 3; do
    echo "Fetching Cloudflare IP ranges from $url (attempt $attempt/3)" >&2
    if fetch_ranges > "$temporary/new"; then
        break
    else
        status=$?
        if [ "$status" -ne 75 ] || [ "$attempt" -eq 3 ]; then
            echo "Cloudflare IP update failed (exit $status), leaving $config unchanged" >&2
            exit "$status"
        fi
        sleep 2
    fi
done

chmod 0644 "$temporary/new"
if [ -f "$config" ]; then
    cp -p -- "$config" "$temporary/previous"
fi
mv -f -- "$temporary/new" "$config"
if nginx -t && systemctl reload nginx.service; then
    echo "Updated Cloudflare IP ranges in $config"
else
    echo "Failed to apply Cloudflare IP ranges, restoring previous nginx configuration" >&2
    if [ -f "$temporary/previous" ]; then
        mv -f -- "$temporary/previous" "$config"
    else
        rm -f -- "$config"
    fi
    exit 1
fi
