#!/bin/sh
# Isolated replay of OEM sleep lists and the GMS reconnect scheduler.
set -eu
ROOT=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT HUP INT TERM
export FCM_UNIFIED_RUNTIME="$T/run"
mkdir "$T/run"
awk '/^# Polling and the event worker/{exit} {print}' "$ROOT/module/bin/fcm_guard.sh" |
  sed "s|^MODDIR=.*|MODDIR=$ROOT/module|" > "$T/functions.sh"
. "$T/functions.sh"
case "$(uname -s)" in
  MINGW*|MSYS*) sed 's|/proc/sys/kernel/random/boot_id|'"$T"'/boot_id|g' "$MODDIR/bin/fcm_sleep_network.sh" > "$T/oem"
                echo aabb-1234 > "$T/boot_id"; . "$T/oem";;
esac
fcm_sleep_dump() { cat "$T/dump"; [ "${fail:-0}" = 0 ]; }
dump() { printf '%s\n' 'Dump of MiuiNetworkPolicyManagerService:' "mSleepModeWhitelistUids:$@" 'mThermalForceMode:1' > "$T/dump"; }
dump 0
[ "$(fcm_sleep_snapshot)" = empty ]
! fcm_sleep_exit_once 100 19
dump 2 '  1000' '  10345'
[ "$(fcm_sleep_snapshot 10345)" = present ]
[ "$(fcm_sleep_snapshot 10444)" = absent ]
[ "$(fcm_sleep_snapshot)" = populated ]
fail=1
[ "$(fcm_sleep_snapshot)" = unknown ]
fail=0
dump 2 '  10345'
[ "$(fcm_sleep_snapshot 10345)" = unknown ]
dump 2 '  10345' '  10345'
[ "$(fcm_sleep_snapshot)" = unknown ]
dump 1 '  xyz'
[ "$(fcm_sleep_snapshot)" = unknown ]
printf '%s\n' 'mSleepModeWhitelistUids:0' > "$T/dump"
[ "$(fcm_sleep_snapshot)" = unknown ]
dump 1 '  1000'
! fcm_sleep_exit_once 100 19
dump 0
! fcm_sleep_exit_once 101 19
! fcm_sleep_exit_once 100 20
fcm_sleep_exit_once 100 19
! fcm_sleep_exit_once 100 19
dump 1 '  1000'
! fcm_sleep_exit_once 100 19
dump 0
! fcm_sleep_exit_once 100 19

# Installation, actual invocation and membership are different facts.
boot_identity=abcdef
pk_boot_epoch=1700000000
now=1700000200
pk_pid=7777
pk_runtime_audit="$T/audit"
emit(){ echo "$1 $2"; }
probe5(){ echo 'package:com.google.android.gms uid:10345'; }
printf '1700000006000\thook pk.sleep.network=hook_installed\n' > "$T/audit"
[ "$(fcm_sleep_health)" = "GRAY PK_SLEEP" ]
printf '1700000100000\tsleep_network=requested uid=10345\n' >> "$T/audit"
[ "$(fcm_sleep_health)" = "GRAY PK_SLEEP" ]
dump 1 '  1000'
[ "$(fcm_sleep_health)" = "YELLOW PK_SLEEP" ]
dump 2 '  1000' '  10345'
[ "$(fcm_sleep_health)" = "GREEN PK_SLEEP" ]
dump 0
[ "$(fcm_sleep_health)" = "GREEN PK_SLEEP" ]
pk_pid=7778
[ "$(fcm_sleep_health)" = "GRAY PK_SLEEP" ]
printf '1700000170000\tsleep_network=requested uid=10345\n' >> "$T/audit"
pk_pid=7777
[ "$(fcm_sleep_health)" = "GRAY PK_SLEEP" ]

cat > "$T/bb" <<'EOF'
#!/bin/sh
[ "$1 $2 $3 $4" = "timeout 8 am broadcast" ] || exit 21
echo "$*" >> "$FCM_UNIFIED_RUNTIME/sent"
EOF
chmod +x "$T/bb"
BB=$T/bb
state=disconnected
network_report="validated 19"
network_condition=validated
gcm_reconnect_scheduler_state(){ echo scheduled; }
fcm_state(){ echo "$live"; }
run_timeout(){ :; }
sleep(){ :; }
live=disconnected
: > "$RUNDIR/sent"
echo 3500 > "$SOFT_RECONNECT_FILE"
dump 2 '  1000' '  10234'
soft_reconnect_if_stalled 3600 1800 scoped-dns || :
[ ! -s "$RUNDIR/sent" ]
dump 0
soft_reconnect_if_stalled 3631 1831 scoped-dns || :
grep -q 'validated-sleep-exit' "$LOG"
grep -q 'GCM_RECONNECT.*com.google.android.gms' "$RUNDIR/sent"
soft_reconnect_if_stalled 3662 1862 scoped-dns || :
[ "$(wc -l < "$RUNDIR/sent" | tr -d ' ')" = 1 ]
# A reconnection that wins the race cancels the early retry.
dump 1 '  10444'
soft_reconnect_if_stalled 3700 1800 scoped-dns || :
dump 0
live=connected
soft_reconnect_if_stalled 3731 1831 scoped-dns
[ "$(wc -l < "$RUNDIR/sent" | tr -d ' ')" = 1 ]
# Normal long-outage backoff resumes. No active net means no shortcut.
live=disconnected
network_condition=unknown
dump 1 '  10444'
soft_reconnect_if_stalled 3762 1800 scoped-dns || :
dump 0
network_condition=validated
soft_reconnect_if_stalled 3793 1831 scoped-dns || :
[ "$(wc -l < "$RUNDIR/sent" | tr -d ' ')" = 1 ]
soft_reconnect_if_stalled 4231 2269 scoped-dns || :
[ "$(wc -l < "$RUNDIR/sent" | tr -d ' ')" = 2 ]
echo 'PASS OEM sleep set parsing, audit, boot/network/outage binding, one early soft retry and normal cooldown'
