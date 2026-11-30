#!/bin/sh
# Offline boot must not be reported as a critical FCM failure. The exact
# production classifier is extracted and exercised without Android services.
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT HUP INT TERM
mkdir -p "$TMP/run"
RUNDIR="$TMP/run"
. "$ROOT/module/bin/fcm_network_state.sh"
fail() { echo "FAIL: $*" >&2; exit 1; }
fcm_network_dump() { cat "$TMP/connectivity"; }
check_network() {
  expected=$1
  actual=$(fcm_network_state)
  [ "$actual" = "$expected" ] || fail "network: expected $expected, got $actual"
}

printf '%s\n' 'Active default network: -1' > "$TMP/connectivity"
check_network offline
printf '%s\n' 'Active default network: none' > "$TMP/connectivity"
check_network offline

cat > "$TMP/connectivity" <<'NET'
Active default network: 42
NetworkAgentInfo{network{42} Score(EVER_VALIDATED) nc{[ Transports: WIFI Capabilities: INTERNET&TRUSTED&NOT_VPN LinkUpBandwidth>=5000Kbps]}
NET
check_network 'unvalidated 42'

cat > "$TMP/connectivity" <<'NET'
Active default network: 42
NetworkAgentInfo{network{99} Score(IS_VALIDATED) nc{[ Transports: WIFI Capabilities: INTERNET&TRUSTED&VALIDATED LinkUpBandwidth>=5000Kbps]}
NetworkAgentInfo{network{42} Score(EVER_VALIDATED) nc{[ Transports: CELLULAR Capabilities: INTERNET&TRUSTED LinkUpBandwidth>=5000Kbps]}
NET
check_network 'unvalidated 42'

cat > "$TMP/connectivity" <<'NET'
Active default network: 42
NetworkAgentInfo{network{42} Score(EVER_VALIDATED) nc{[ Transports: CELLULAR Capabilities: SUPL&INTERNET&NOT_RESTRICTED&TRUSTED&VALIDATED&NOT_SUSPENDED LinkUpBandwidth>=9913Kbps]}
NET
check_network 'validated 42'

cat > "$TMP/connectivity" <<'NET'
Active default network: 42
NetworkAgentInfo{network{42} nc{[ Transports: WIFI Capabilities: INTERNET&TRUSTED&VALIDATED LinkUpBandwidth>=12000Kbps]}
NET
check_network 'validated 42'

: > "$TMP/connectivity"
check_network unknown

# A large Android 17 dump must be parsed as a stream and not expanded into
# one shell argument (which previously caused Argument list too long).
awk 'BEGIN {
  print "Active default network: 42"
  for (i=0;i<3000;i++) print "diagnostic-history: " i " "     "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789"
  print "NetworkAgentInfo{network{42} nc{[ Transports: WIFI Capabilities: INTERNET&VALIDATED LinkUpBandwidth>=10000Kbps]}"
}' > "$TMP/connectivity"
[ "$(wc -c < "$TMP/connectivity")" -gt 200000 ] ||
  fail "large connectivity dump fixture not actually large"
check_network 'validated 42'

# Extract the literal health classifier, do not duplicate its semantics.
sed -n '/^# FCM_HEALTH_CLASSIFY_BEGIN$/,/^# FCM_HEALTH_CLASSIFY_END$/p'   "$ROOT/module/bin/health_status.sh" | sed '1d;$d' > "$TMP/classify.sh"
[ -s "$TMP/classify.sh" ] || fail "health classifier markers not found"
emit() { printf '%s %s %s\n' "$1" "$2" "$3" >> "$TMP/events"; }
fcm_network_state() { printf '%s\n' "$NET_RESPONSE"; }
check_health() {
  exp_code=$1
  exp_label=$2
  : > "$TMP/events"
  . "$TMP/classify.sh"
  grep -q "^$exp_code FCM " "$TMP/events" ||
    fail "health: expected $exp_code, got $(cat "$TMP/events")"
  [ "$fcm_label" = "$exp_label" ] ||
    fail "health label: expected $exp_label, got $fcm_label"
}

observed=disconnected
now=100000
NET_RESPONSE=offline
check_health GRAY 未联网
NET_RESPONSE='unvalidated 42'
check_health GRAY 网络待就绪
NET_RESPONSE=unknown
check_health GRAY 待核验
[ ! -e "$TMP/run/fcm-validated-disconnect.state" ] ||
  fail "offline/unverified must not retain a confirmed disconnect timer"

NET_RESPONSE='validated 42'
now=100100
check_health GRAY 断开
now=100240
check_health YELLOW 断开
now=100760
check_health RED 断开

# Changing default NetId / losing connectivity resets the confirmation,
# preventing a stale three-hour outage from causing immediate red on boot.
NET_RESPONSE='validated 43'
now=100800
check_health GRAY 断开
NET_RESPONSE=offline
now=100900
check_health GRAY 未联网
NET_RESPONSE='validated 43'
now=101000
check_health GRAY 断开

# A prior boot's state cannot count toward the current boot.
printf '%s\n' 'different-boot-id 43 1' > "$TMP/run/fcm-validated-disconnect.state"
now=101500
check_health GRAY 断开

observed=connected
NET_RESPONSE=offline
check_health GREEN 在线
[ ! -e "$TMP/run/fcm-validated-disconnect.state" ] ||
  fail "verified disconnection state retained after GMS recovers"

grep -q 'fcm_network_state' "$ROOT/module/bin/fcm_guard.sh" ||
  fail "guard lacks network-state preflight"
grep -q 'NETWORK_UNREADY_FILE=' "$ROOT/module/bin/fcm_guard.sh" ||
  fail "guard lacks offline interruption marker"
grep -q 'waiting for connectivity, not declaring FCM failure' "$ROOT/module/bin/fcm_guard.sh" ||
  fail "guard still treats offline as push fault"
grep -q 'default network validated again; allowing native GMS reconnect grace' "$ROOT/module/bin/fcm_guard.sh" ||
  fail "guard has no post-offline native reconnect grace"
# Exercise the actual guard preflight, not only its static presence.
# Its exit 0 branches are isolated in a child shell, never a live GMS process.
{
  printf '%s\n' 'RUNDIR="'$TMP'/run"' 'now=500000'
  printf '%s\n' 'NETWORK_UNREADY_FILE=$RUNDIR/fcm_network_unready.since' \
    'DOWN_FILE=$RUNDIR/fcm_down_since.epoch' \
    'DNSFAIL_FILE=$RUNDIR/fcm_dns_fail.epoch' \
    'DNSOK_FILE=$RUNDIR/fcm_dns_recovered_since.epoch' \
    'SOFT_RECONNECT_FILE=$RUNDIR/fcm_soft_reconnect.epoch'
  printf '%s\n' 'fcm_network_state() { printf "%s\\n" "$NET_RESPONSE"; }' \
    'log_msg() { printf "%s\\n" "$*" >> "$RUNDIR/guard.log"; }'
  sed -n '/^# Separate the expected GMS disconnect/,/^# Explicitly disconnected from GCM\/FCM/p' \
    "$ROOT/module/bin/fcm_guard.sh" | sed '$d'
  echo 'echo GUARD_CONTINUES'
} > "$TMP/guard-preflight.sh"
grep -q 'network_condition=' "$TMP/guard-preflight.sh" ||
  fail "failed to extract the actual guard preflight"

echo 400000 > "$RUNDIR/fcm_down_since.epoch"
NET_RESPONSE=offline sh "$TMP/guard-preflight.sh" > "$TMP/preflight-output"
[ ! -s "$TMP/preflight-output" ] ||
  fail "offline preflight continued into GMS recovery"
[ -f "$RUNDIR/fcm_network_unready.since" ] ||
  fail "offline marker absent"
[ ! -f "$RUNDIR/fcm_down_since.epoch" ] ||
  fail "offline hours continue to count as FCM outage"

NET_RESPONSE='validated 42' sh "$TMP/guard-preflight.sh" > "$TMP/preflight-output"
[ ! -s "$TMP/preflight-output" ] ||
  fail "first validated network pass must give native reconnect grace"
[ ! -f "$RUNDIR/fcm_network_unready.since" ] ||
  fail "network recovery marker not cleared"

NET_RESPONSE=unknown sh "$TMP/guard-preflight.sh" > "$TMP/preflight-output"
grep -q 'GUARD_CONTINUES' "$TMP/preflight-output" ||
  fail "unknown OEM connectivity status must not disable existing recovery"

echo 'PASS: offline boot health neutral; sustained validated failures escalate; network restore and boot boundaries protected'
