#!/bin/sh
set -eu
cd "$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)"
for t in sleep_network_v041 worker_stdin fcm_ipv4_scope_alpha38 fcm_soft_reconnect_cellular fcm_offline_boot_health fcm_guard_policy gtalk_single_event_worker scope_boundaries fcm_tls_stage_alpha37 pk_boot_guard_alpha25; do
  printf 'TEST %s\n' "$t"
  sh "tests/test_$t.sh"
done
