#!/bin/sh
# Pure mocks; no real iptables, Box, network, GMS, or Android files changed.
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT HUP INT TERM
RUNDIR="$T"
DOWN_FILE="$T/fcm_down_since.epoch"
. "$ROOT/module/bin/fcm_mcs_proxy_escape.sh"
fail() { echo "FAIL: $*" >&2; exit 1; }
[ -n "$FCMU_PROXY_COMMENT" ] || fail "missing ownership marker"
for ip in '0.0.0.0' '127.0.0.1' '10.1.2.3' '172.16.1.1' '192.168.1.1' '224.0.0.2' '999.2.3.4' 'a.b.c.d'; do
  if fcmu_proxy_ipv4 "$ip"; then fail "unsafe IP $ip accepted"; fi
done
fcmu_proxy_ipv4 142.250.107.188 || fail "valid public IPv4 rejected"
dns_active_default_netid() { echo "${TEST_NET:-216}"; }
gms_uid_for_probe() { echo 10139; }
fcm_state() { echo "${TEST_FCM:-disconnected}"; }
fcm_default_net_validated() { [ "${TEST_VALIDATED:-1}" = 1 ]; }
fcm_hosts_network_safe() { cat >/dev/null; [ "${TEST_CELLULAR:-1}" = 1 ]; }
fcmu_proxy_box_ready() { [ "${TEST_BOX:-1}" = 1 ]; }
run_timeout() { printf '%s\n' 'Active default network: 216'; }
log_msg() { printf '%s\n' "$*" >> "$T/module.log"; }
iptables() {
  printf '%s\n' "$*" >> "$T/rules.log"
  case " $* " in
    *" -C BOX_LOCAL "*)
      [ -f "$T/active-route" ] ;;
    *" -I BOX_LOCAL "*)
      touch "$T/active-route" ;;
    *" -D BOX_LOCAL "*)
      rm -f "$T/active-route" ;;
    *) return 1;;
  esac
}
mock_bb() {
  # Model curl's real exit 1 on an MCS socket's non-HTTP response. Only
  # certificate and hostname verification determine TLS identity.
  case "$*" in
    *'su -g 0 0 -c'*)
      [ "${TEST_ROOT_CERT:-1}" = 1 ] || { echo 'curl: (35) TLS handshake failed'; return 1; };;
    *'su -s /system/bin/sh 10139 -c'*)
      [ "${TEST_GMS_CERT:-1}" = 1 ] || { echo 'curl: (7) could not connect'; return 1; };;
    *) fail "unexpected BB invocation $*";;
  esac
  echo '* SSL certificate verify ok.'
  echo '* subjectAltName: host "mtalk.google.com" matched cert\x27s "*.google.com"'
  echo 'curl: (1) Received HTTP/0.9 when not allowed'
  return 1
}
BB=mock_bb
date() { [ "$1" = +%s ] && echo 1796072000 || command date "$@"; }
printf '%s\n' 1796071000 > "$DOWN_FILE"
: > "$T/rules.log"

# GMS UID TLS succeeds exclusively through the mock scoped route.
fcmu_proxy_tls_trial 142.250.107.188 10139 ||
  fail "cert-validated selected IP not accepted"
[ -f "$T/active-route" ] || fail "scoped MARK missing"
grep -q -- '-I BOX_LOCAL .*--uid-owner 10139.*142.250.107.188' "$T/rules.log" &&
  fail "unexpected order check: destination precedes owner in actual call"
grep -q -- '-I BOX_LOCAL .* -d 142.250.107.188/32 .* --uid-owner 10139 .*--dport 5228 .*fcmu-mcs-cell-escape' "$T/rules.log" ||
  fail "route is not restricted to exact UID, IP and port"
BOOT_ID=$(cat /proc/sys/kernel/random/boot_id)
grep -Fq "$BOOT_ID 216 10139 142.250.107.188 1796072000 trial" "$FCMU_PROXY_ROUTE_FILE" ||
  fail "owned rule not recorded"
fcmu_proxy_abort
[ ! -e "$T/active-route" ] && [ ! -e "$FCMU_PROXY_ROUTE_FILE" ] ||
  fail "failed trial not rolled back"

# No route if the root proxy path lacks Google TLS hostname validation.
TEST_ROOT_CERT=0
export TEST_ROOT_CERT
if fcmu_proxy_tls_trial 142.250.107.188 10139; then fail "unauthenticated root route accepted"; fi
[ ! -e "$T/active-route" ] || fail "changed firewall for unverified TLS"
TEST_ROOT_CERT=1
export TEST_ROOT_CERT
TEST_GMS_CERT=0
export TEST_GMS_CERT
if fcmu_proxy_tls_trial 142.250.107.188 10139; then fail "GMS route incorrectly certified"; fi
[ ! -e "$T/active-route" ] || fail "failed GMS UID handshake not rolled back"
TEST_GMS_CERT=1
export TEST_GMS_CERT

# No modification for healthy FCM, not on mobile, and with unsupported Box.
TEST_FCM=connected; export TEST_FCM
if fcmu_proxy_tls_trial 142.250.107.188 10139; then fail "healthy FCM changed route"; fi
TEST_FCM=disconnected; export TEST_FCM
TEST_CELLULAR=0; export TEST_CELLULAR
if fcmu_proxy_tls_trial 142.250.107.188 10139; then fail "Wi-Fi altered"; fi
TEST_CELLULAR=1; export TEST_CELLULAR
TEST_BOX=0; export TEST_BOX
if fcmu_proxy_tls_trial 142.250.107.188 10139; then fail "Box missing but route modified"; fi
TEST_BOX=1; export TEST_BOX
[ ! -e "$T/active-route" ] || fail "unsupported state modified iptables"

# A committed route survives the same cellular network, and is removed on
# network rotation by exact source identity only.
fcmu_proxy_tls_trial 142.250.107.188 10139 || fail "second trial failed"
fcmu_proxy_commit
fcmu_proxy_reconcile
[ -f "$T/active-route" ] || fail "committed live route removed"
TEST_NET=217; export TEST_NET
fcmu_proxy_reconcile
[ ! -e "$T/active-route" ] && [ ! -e "$FCMU_PROXY_ROUTE_FILE" ] ||
  fail "new network retained previous MCS mark"
echo 'PASS: exact peer/UID/port TLS-scoped cellular proxy trial, rollback and network-change removal'
