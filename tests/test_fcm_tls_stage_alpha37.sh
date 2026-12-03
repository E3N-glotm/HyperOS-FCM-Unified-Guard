#!/bin/sh
set -eu
ROOT=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
. "$ROOT/module/bin/fcm_dns_hosts_fallback.sh"
check() {
  got=$(fcm_hosts_tls_failure_reason "$2")
  [ "$got" = "$1" ] || { echo "expected=$1 got=$got"; exit 1; }
}
check tcp-connect-timeout 'Connection timed out
FCMU_TCP=0.000000 FCMU_TLS=0.000000'
check tls-handshake-timeout 'Operation timed out
FCMU_TCP=0.220000 FCMU_TLS=0.000000'
check post-tls-timeout 'Operation timed out
FCMU_TCP=0.220000 FCMU_TLS=0.440000'
check timeout-unclassified 'Connection timed out'
check certificate 'SSL certificate problem: unable to get local issuer certificate'
check tcp-unreachable 'Network is unreachable'
check tls-handshake 'SSL connect error'
check unverified 'unexpected output'
echo 'PASS alpha37: TCP, TLS and post-TLS timeout classification without weakening authentication'
