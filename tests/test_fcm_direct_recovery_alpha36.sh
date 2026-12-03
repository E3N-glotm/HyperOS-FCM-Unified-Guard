#!/bin/sh
set -eu
ROOT=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT HUP INT TERM
RUNDIR="$T"
. "$ROOT/module/bin/fcm_dns_hosts_fallback.sh"
log_msg() { printf '%s\n' "$*" >> "$T/log"; }
date() { echo 100000; }
fcm_hosts_query() {
  printf '%s\n' 'Name: mtalk.google.com' 'Address 1: 74.125.1.188' 'Address 2: 74.125.2.188' 'Address 3: 74.125.3.188'
}
fcm_hosts_tls_ready() {
  printf '%s\n' "$1" >> "$T/probes"
  [ "$1" = "${WINNER:-none}" ] && [ "$2" = 10139 ]
}
# A valid cached candidate works without any Box or DNS call, after fresh TLS.
printf '99000 74.125.4.188 10139\n' > "$T/fcm-last-mcs-peer.state"
WINNER=74.125.4.188
[ "$(fcm_hosts_candidate 10139 0 1.1.1.1)" = "$WINNER" ]
[ "$(wc -l < "$T/probes")" -eq 1 ]
# Wrong UID, invalid IP, future or expired timestamp cannot enter the probe.
for row in '99000 74.125.4.188 10140' '99000 127.0.0.1 10139' '100001 74.125.4.188 10139' '10000 74.125.4.188 10139'; do
  printf '%s\n' "$row" > "$T/fcm-last-mcs-peer.state"
  if fcm_hosts_cached_peer 10139; then exit 12; fi
done
# Failed cache, repeated answers across both DNS paths: each IP tested once.
printf '99000 74.125.1.188 10139\n' > "$T/fcm-last-mcs-peer.state"
: > "$T/probes"
WINNER=none
if fcm_hosts_candidate 10139 1 1.1.1.1 8.8.8.8; then exit 13; fi
[ "$(wc -l < "$T/probes")" -eq 3 ]
[ "$(sort -u "$T/probes" | wc -l)" -eq 3 ]
# No Box: fresh candidate beyond the first two is available.
rm -f "$T/fcm-last-mcs-peer.state"
WINNER=74.125.3.188
[ "$(fcm_hosts_candidate 10139 0 1.1.1.1)" = "$WINNER" ]
# IPv6 entries before IPv4 must not suppress current cellular IPv4 resolvers.
PARSER=$(sed -n '/^  late_servers=$(awk/,/^  )/p' "$ROOT/module/bin/fcm_guard.sh")
late_diag='  DNS servers: # IP
    240e::218 (8, 0, 0, 0, 8) BROKEN
    61.139.2.69 (64, 64, 0, 0, 0)
    240e::69 (8, 0, 0, 0, 8) BROKEN
    218.6.200.139 (8, 8, 0, 0, 0)
  Interface names: [rmnet_data4]'
eval "$PARSER"
[ "$(printf '%s\n' "$late_servers" | tr '\n' ' ')" = '61.139.2.69 218.6.200.139 ' ]
# Source the exact UID lookup function and demonstrate stale bypass UID ignored.
eval "$(sed -n '/^gms_uid_for_probe() {/,/^}/p' "$ROOT/module/bin/fcm_guard.sh")"
BYPASS_UID_FILE="$T/bypass.uid"
printf '10100\n' > "$BYPASS_UID_FILE"
pm() { printf '%s\n' 'package:com.google.android.gms.location.history uid:10300' 'package:com.google.android.gms uid:10139'; }
[ "$(gms_uid_for_probe)" = 10139 ]
echo 'PASS alpha36: direct-only fresh TLS, recent peer expiry/UID, candidate dedup, mixed-family resolver order, authoritative package UID'
