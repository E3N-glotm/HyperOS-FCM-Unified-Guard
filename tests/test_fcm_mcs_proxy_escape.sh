#!/bin/sh
# Direct-only migration regression. No live network or firewall commands.
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT HUP INT TERM
RUNDIR="$T"
. "$ROOT/module/bin/fcm_mcs_proxy_escape.sh"
STATE="$T/fcm_mcs_proxy_route.state"
LOG="$T/calls"
RULES="$T/rules"
BASE='-A BOX_LOCAL -p tcp -m owner --uid-owner 10139 -m tcp --dport 5228:5230 -j RETURN'
OWN='-A BOX_LOCAL -d 142.250.107.188/32 -p tcp -m owner --uid-owner 10139 -m tcp --dport 5228 -m comment --comment fcmu-mcs-cell-escape -j MARK --set-xmark 0x1000000/0x1000000'
OTHER='-A BOX_LOCAL -d 142.250.107.189/32 -p tcp -m owner --uid-owner 10139 -m tcp --dport 5228 -m comment --comment other-owner -j MARK --set-xmark 0x1000000/0x1000000'
log_msg(){ :; }
iptables(){
  printf '%s\n' "$*" >> "$LOG"
  case " $* " in
    *" -S BOX_LOCAL "*) [ "${NO_BOX:-0}" = 0 ] || return 1; cat "$RULES";;
    *" -D BOX_LOCAL "*) [ "${DELETE_FAIL:-0}" = 0 ] || return 1
      grep -Fvx -- "$OWN" "$RULES" > "$T/new"
      mv "$T/new" "$RULES";;
    *) echo "unexpected iptables mutation: $*" >&2; return 99;;
  esac
}
printf '%s\n' "$BASE" "$OTHER" "$OWN" > "$RULES"
touch "$STATE"
fcmu_legacy_proxy_cleanup
[ ! -e "$STATE" ]
grep -Fxq -- "$BASE" "$RULES"
grep -Fxq -- "$OTHER" "$RULES"
! grep -Fxq -- "$OWN" "$RULES"
[ "$(grep -c -- ' -D BOX_LOCAL ' "$LOG")" = 1 ]
# Repeated invocation cannot create or delete additional routes.
fcmu_legacy_proxy_cleanup
[ "$(grep -c -- ' -D BOX_LOCAL ' "$LOG")" = 1 ]
# Missing Box is harmless: no mutation, no dependency.
NO_BOX=1
fcmu_legacy_proxy_cleanup
NO_BOX=0
[ "$(grep -c -- ' -D BOX_LOCAL ' "$LOG")" = 1 ]
# An orphaned exact rule can be removed without a state file.
printf '%s\n' "$BASE" "$OWN" > "$RULES"
fcmu_legacy_proxy_cleanup
! grep -Fxq -- "$OWN" "$RULES"
# Failed delete retains evidence for a later cleanup.
printf '%s\n' "$BASE" "$OWN" > "$RULES"
touch "$STATE"
DELETE_FAIL=1
if fcmu_legacy_proxy_cleanup; then exit 11; fi
[ -e "$STATE" ]
grep -Fxq -- "$OWN" "$RULES"
! grep -Eq -- ' -I | -A | -R ' "$LOG"
# Active call paths no longer authorize a proxy trial.
! grep -Eq 'fcmu_proxy_(tls_trial|commit|abort|insert|reconcile)' "$ROOT/module/bin/fcm_guard.sh" "$ROOT/module/bin/fcm_dns_hosts_fallback.sh"
echo 'PASS: legacy-only cleanup, idempotence, orphan handling, no-Box and deletion failure'
