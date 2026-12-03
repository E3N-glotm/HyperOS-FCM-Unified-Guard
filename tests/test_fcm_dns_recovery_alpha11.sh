#!/bin/sh
# alpha11 isolated regression: GMS UNKNOWN_HOST alone must never indefinitely
# hold GMS recovery after two independent, time-separated DNS successes.
set -eu
ROOT=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
GUARD=$ROOT/module/bin/fcm_guard.sh
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT HUP INT TERM
export FCM_UNIFIED_RUNTIME="$T/run" TEST_TMP="$T"
mkdir -p "$T/run"
awk '/^# Polling and the event worker/{exit} {print}' "$GUARD" | sed "s|^MODDIR=.*|MODDIR=$ROOT/module|" > "$T/harness.sh"
cat >> "$T/harness.sh" <<'MOCK'
date() { if [ "${1:-}" = '+%s' ]; then printf '%s\n' "$TEST_NOW"; else command date "$@"; fi; }
acquire_guard_lock() { return 0; }
release_guard_lock() { return 0; }
ensure_fcm_uid_bypass() { return 0; }
fcm_state() { echo disconnected; }
pidof() { echo "$$"; }
# New recovery safeguards verify the target PID's real /proc UID before
# issuing any signal. Use this ephemeral isolated test shell as the target.
gms_uid_for_probe() { id -u; }
recent_gms_unknown_host_epoch() { echo $((TEST_NOW-8)); }
android_resolve_mtalk() { [ "$TEST_DNS" = ok ] || return 1; echo '142.250.99.188'; }
soft_reconnect_if_stalled() { printf 'soft %s\n' "$TEST_NOW" >> "$TEST_TMP/soft.log"; return 1; }
fcm_path_ready() {
  # The test's primary resolver failure must not simultaneously fabricate a
  # verified alternate MCS path. Production may escalate only with real proof.
  [ "$TEST_DNS" = ok ] || return 1
  printf 'android 142.250.99.188 5228\n'
}
flush_android_dns() { :; }
kill() { echo "kill $TEST_NOW $*" >> "$TEST_TMP/kills.log"; return 0; }
sleep() { :; }
run_timeout() { return 0; }
MOCK
awk 'f || /^# Polling and the event worker/ {f=1;print}' "$GUARD" >> "$T/harness.sh"
printf '%s\n' 1000 > "$T/run/fcm_down_since.epoch"
run_case() { TEST_NOW=$1 TEST_DNS=$2 /bin/sh "$T/harness.sh" poll; }
count_kills() { if [ -f "$T/kills.log" ]; then wc -l < "$T/kills.log" | tr -d ' '; else printf 0; fi; }
run_case 5400 fail
[ -e "$T/run/fcm_dns_fail.epoch" ] || { echo 'FAIL: DNS failure not recorded'; exit 1; }
[ "$(count_kills)" -eq 0 ] || { echo 'FAIL: restarted while DNS failed'; exit 1; }
[ "$(wc -l < "$T/soft.log")" -eq 1 ] || { echo 'FAIL: repeated soft recovery on one DNS-failed pass'; exit 1; }
run_case 5500 ok
[ -s "$T/run/fcm_dns_recovered_since.epoch" ] || { echo 'FAIL: no DNS stability timer'; exit 1; }
[ "$(count_kills)" -eq 0 ] || { echo 'FAIL: restart before stable DNS'; exit 1; }
run_case 5550 ok
[ "$(count_kills)" -eq 0 ] || { echo 'FAIL: restart inside 90-second grace'; exit 1; }
run_case 5591 ok
[ "$(count_kills)" -eq 1 ] || { echo 'FAIL: repeated historical UNKNOWN_HOST still blocks healthy 5228 path'; exit 1; }
[ ! -e "$T/run/fcm_dns_fail.epoch" ] || { echo 'FAIL: stale failure not cleared'; exit 1; }
run_case 5800 fail
[ "$(count_kills)" -eq 1 ] || { echo 'FAIL: restarted despite new DNS outage'; exit 1; }
[ ! -e "$T/run/fcm_dns_recovered_since.epoch" ] || { echo 'FAIL: recovery timer not reset after DNS failed'; exit 1; }
run_case 5900 ok
[ "$(count_kills)" -eq 1 ] || { echo 'FAIL: restarted after first recovered sample'; exit 1; }
run_case 6000 ok
[ "$(count_kills)" -eq 1 ] || { echo 'FAIL: hard restart repeated within 1-hour cooldown'; exit 1; }
run_case 9200 ok
[ "$(count_kills)" -eq 2 ] || { echo 'FAIL: second hard restart should be allowed only after 1h'; exit 1; }
run_case 12000 ok
[ "$(count_kills)" -eq 2 ] || { echo 'FAIL: third hard restart bypassed 3-hour cooldown'; exit 1; }
run_case 20001 ok
[ "$(count_kills)" -eq 3 ] || { echo 'FAIL: third hard restart blocked beyond 3h despite healthy path'; exit 1; }
echo 'PASS alpha12: current DNS overrides stale UNKNOWN_HOST; 90s stability; 1h/3h hard-restart cooldowns'
