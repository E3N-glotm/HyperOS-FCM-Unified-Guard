#!/bin/sh
# Verify boot-time FCM disconnects do not get classified as severe until
# sustained failure is proven; no Android processes or settings are touched.
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
SCRIPT="$ROOT/module/bin/health_status.sh"
CASE_DIR=$(mktemp -d)
trap 'rm -rf "$CASE_DIR"' EXIT HUP INT TERM
FUNC=$(sed -n '/^fcm_outage_severity() {/,/^}/p' "$SCRIPT")
[ -n "$FUNC" ] || { echo "FAIL: outage severity function missing" >&2; exit 1; }
eval "$FUNC"
# Control boot uptime to model all intervals, even on a fresh CI runner.
cut() { printf '10000\n'; }
now=3000000
check_case() {
  label=$1 expected=$2 offset=$3
  if [ "$offset" = missing ]; then rm -f "$CASE_DIR/down"
  else printf '%s\n' "$((now-offset))" > "$CASE_DIR/down"; fi
  actual=$(fcm_outage_severity "$now" "$CASE_DIR/down")
  [ "$actual" = "$expected" ] || {
    echo "FAIL $label: expected=$expected actual=$actual" >&2
    exit 1
  }
}
check_case no-outage-evidence GRAY missing
check_case post-reboot-4min27s GRAY 267
check_case before-threshold GRAY 599
check_case 10-min-confirmed-disconnect YELLOW 600
check_case pre-severe YELLOW 1799
check_case sustained-30min RED 1800
check_case sustained-1hour RED 3600
check_case previous-boot-artifact GRAY 10001
printf '%s\n' 'nonnumeric' > "$CASE_DIR/down"
[ "$(fcm_outage_severity "$now" "$CASE_DIR/down")" = GRAY ] ||
  { echo 'FAIL: malformed epoch false severe' >&2; exit 1; }
printf '%s\n' "$((now+10))" > "$CASE_DIR/down"
[ "$(fcm_outage_severity "$now" "$CASE_DIR/down")" = GRAY ] ||
  { echo 'FAIL: future epoch false severe' >&2; exit 1; }
# Do not reduce genuine backend/missing-worker faults to healthy.
grep -Fq 'emit RED BACKEND "$detail"' "$SCRIPT" ||
  { echo 'FAIL: confirmed backend errors must remain visible' >&2; exit 1; }
grep -Fq 'emit RED CORE "guard worker missing' "$SCRIPT" ||
  { echo 'FAIL: confirmed worker failure must remain visible' >&2; exit 1; }
grep -Fq '[ "$boot_age" -lt 180 ]' "$SCRIPT" ||
  { echo 'FAIL: guard worker startup needs a short grace period' >&2; exit 1; }
grep -Fq 'emit GRAY WAKEUP "kernel alarm unsupported/unavailable' "$SCRIPT" ||
  { echo 'FAIL: unsupported kernel timer is not a confirmed functional error' >&2; exit 1; }
echo 'PASS boot-time FCM transient is gray; proven 10m yellow and 30m red'
