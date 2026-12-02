#!/system/bin/sh
# Optional, evidence-gated cellular MCS route escape. The existing Box
# uid-owner 10139:5228-5230 RETURN is useful on direct-reachable networks,
# but forces GMS onto a blocked cellular route when only sing-box can reach
# Google's authenticated MCS TLS endpoint.
#
# This helper is sourced from fcm_guard, after its single-writer lock.
# No action on healthy FCM; no permanent Box config edits, global DNS,
# IPv6, modem, Wi-Fi or netd changes. Fail closed on unknown vendors.

FCMU_PROXY_ROUTE_FILE=$RUNDIR/fcm_mcs_proxy_route.state
FCMU_PROXY_COMMENT=fcmu-mcs-cell-escape
FCMU_PROXY_RESCUE_PORT=2335
FCMU_PROXY_INGRESS_TAG=fcmu-gms-rescue-in

fcmu_proxy_ipv4() {
  echo "$1" | awk -F. '
    NF!=4 {exit 1}
    {
      for(i=1;i<=4;i++)
        if($i !~ /^[0-9]+$/ || length($i)>3 || $i+0>255) exit 1
      if($1==0 || $1==10 || $1==127 || $1>=224 ||
         ($1==100 && $2>=64 && $2<=127) ||
         ($1==172 && $2>=16 && $2<=31) ||
         ($1==192 && $2==168) ||
         ($1==169 && $2==254)) exit 1
    }' >/dev/null 2>&1
}

fcmu_proxy_rule() {
  action=$1; uid=$2; ip=$3
  case "$uid" in ''|*[!0-9]*) return 1;; esac
  [ "$uid" -ge 10000 ] 2>/dev/null || return 1
  fcmu_proxy_ipv4 "$ip" || return 1
  # An extra MARK inside BOX_LOCAL is insufficient: the Box route still
  # sends all 5228/mtalk traffic DIRECT. Redirect only this verified GMS
  # socket to the dedicated local inbound whose *first* rule selects AIGC.
  # No global 5228 policy, no new kernel route table or DNS modification.
  iptables -w 5 -t nat "$action" OUTPUT \
    -p tcp -d "$ip/32" -m owner --uid-owner "$uid" \
    -m tcp --dport 5228 -m comment --comment "$FCMU_PROXY_COMMENT" \
    -j REDIRECT --to-ports "$FCMU_PROXY_RESCUE_PORT" >/dev/null 2>&1
}

fcmu_proxy_insert() {
  uid=$1; ip=$2
  fcmu_proxy_rule -C "$uid" "$ip" && return 0
  fcmu_proxy_rule -I "$uid" "$ip" && return 0
  return 1
}

fcmu_proxy_remove() {
  fcmu_proxy_rule -C "$1" "$2" || return 0
  fcmu_proxy_rule -D "$1" "$2"
}

fcmu_proxy_state_read() {
  [ -r "$FCMU_PROXY_ROUTE_FILE" ] || return 1
  p_boot= p_net= p_uid= p_ip= p_since= p_mode= p_extra=
  read -r p_boot p_net p_uid p_ip p_since p_mode p_extra < "$FCMU_PROXY_ROUTE_FILE" || return 1
  case "$p_boot" in ''|*[!A-Za-z0-9-]*) return 1;; esac
  case "$p_net:$p_uid:$p_since" in *[!0-9:]*|:*|*::*|*:) return 1;; esac
  case "$p_mode" in trial|committed) ;; *) return 1;; esac
  [ -z "$p_extra" ] || return 1
  fcmu_proxy_ipv4 "$p_ip" || return 1
  return 0
}

fcmu_proxy_box_ready() {
  [ ! -e /data/adb/modules/box_for_root/disable ] || return 1
  [ ! -e /data/adb/box/manual ] || return 1
  pid=$(cat /data/adb/box/run/box.pid 2>/dev/null) || return 1
  case "$pid" in ''|*[!0-9]*) return 1;; esac
  [ "$(cat "/proc/$pid/comm" 2>/dev/null)" = sing-box ] || return 1
  kill -0 "$pid" 2>/dev/null || return 1
  # A separate configured listener is required. If Box was not safely
  # reloaded with the isolated ingress, this feature is wholly inactive.
  [ -r /data/adb/box/sing-box/config.json ] || return 1
  grep -Fq "\"tag\": \"$FCMU_PROXY_INGRESS_TAG\"" \
    /data/adb/box/sing-box/config.json || return 1
  listener=$(run_timeout ss -Hlnpt "( sport = :$FCMU_PROXY_RESCUE_PORT )" 2>/dev/null) || return 1
  printf '%s\n' "$listener" | grep -Fq "127.0.0.1:$FCMU_PROXY_RESCUE_PORT" || return 1
  printf '%s\n' "$listener" | grep -Fq "pid=$pid," || return 1
  # The original GMS-only direct bypass remains unchanged; NAT OUTPUT
  # redirects only the (uid,peerIP,tcp5228) authenticated rescue trial.
  fcm_rule_count "$(gms_uid_for_probe)" |
    awk '$1>0 {good=1} END {exit !good}' || return 1
  return 0
}

# On a new network remove only our own precisely identified rule. On the
# same validated cellular network retain a committed rule to avoid breaking
# a recovered MCS socket; Box chain rebuilds can drop it, so re-establish
# only when the same source+NetId+UID is still authenticated.
fcmu_proxy_reconcile() {
  fcmu_proxy_state_read || return 0
  current_net=$(dns_active_default_netid 2>/dev/null || true)
  current_uid=$(gms_uid_for_probe 2>/dev/null || true)
  current_boot=$(cat /proc/sys/kernel/random/boot_id 2>/dev/null)
  now=$(date +%s)
  if [ "$p_boot" != "$current_boot" ] ||
      [ "$p_net" != "$current_net" ] || [ "$p_uid" != "$current_uid" ] ||
      [ "$p_since" -gt "$now" ] ||
      ! fcmu_proxy_box_ready ||
      ! run_timeout dumpsys connectivity 2>/dev/null | fcm_hosts_network_safe "$current_net" ||
      { [ "$p_mode" = trial ] && [ $((now-p_since)) -ge 180 ]; }; then
    fcmu_proxy_remove "$p_uid" "$p_ip" || true
    rm -f "$FCMU_PROXY_ROUTE_FILE"
    log_msg "FCM guard: removed prior scoped MCS proxy escape after network/Box/trial change"
    return 0
  fi
  if [ "$p_mode" = committed ]; then
    fcmu_proxy_rule -C "$p_uid" "$p_ip" ||
      fcmu_proxy_insert "$p_uid" "$p_ip" || true
  fi
}

fcmu_proxy_abort() {
  fcmu_proxy_state_read || return 0
  [ "$p_mode" = trial ] || return 0
  fcmu_proxy_remove "$p_uid" "$p_ip" || true
  rm -f "$FCMU_PROXY_ROUTE_FILE"
}

fcmu_proxy_commit() {
  fcmu_proxy_state_read || return 0
  [ "$p_mode" = trial ] || return 0
  printf '%s %s %s %s %s committed\n' "$p_boot" "$p_net" "$p_uid" "$p_ip" "$p_since" > "$FCMU_PROXY_ROUTE_FILE"
  log_msg "FCM guard: GMS MCS restored via TLS-verified, scoped Box TCP5228 path netid=$p_net ip=$p_ip"
}

# The native GMS-UID direct TLS probe has already failed. The
# generic Box route also selects DIRECT and is not suitable as an independent
# proxy proof. Only a separately configured, live, sing-box-owned rescue
# ingress may receive a single GMS-UID/IPv4/5228 NAT redirect. Authenticate
# the selected Google endpoint through this ingress as the actual GMS UID,
# or immediately remove the rule without touching other app traffic.
fcmu_proxy_tls_trial() {
  candidate=$1; uid=$2
  fcmu_proxy_ipv4 "$candidate" || return 1
  [ "$uid" = "$(gms_uid_for_probe 2>/dev/null)" ] || return 1
  [ -e "$DOWN_FILE" ] || return 1
  stamp=$(cat "$DOWN_FILE" 2>/dev/null)
  case "$stamp" in ''|*[!0-9]*) return 1;; esac
  now=$(date +%s)
  [ $((now-stamp)) -ge 900 ] || return 1
  [ "$(fcm_state)" = disconnected ] || return 1
  current_net=$(dns_active_default_netid 2>/dev/null || true)
  case "$current_net" in ''|*[!0-9]*) return 1;; esac
  fcm_default_net_validated || return 1
  run_timeout dumpsys connectivity 2>/dev/null |
    fcm_hosts_network_safe "$current_net" || return 1
  fcmu_proxy_box_ready || return 1
  # No parallel or inherited previous changes. Own only one trial route.
  [ ! -e "$FCMU_PROXY_ROUTE_FILE" ] || return 1
  fcmu_proxy_rule -C "$uid" "$candidate" && return 1
  # Do NOT pre-test as UID 0 via the generic Box inbound: it matches
  # the legacy direct-only FCM rule and cannot prove an AIGC fallback.
  # After installing our precise GMS-only redirect, test an authenticated
  # TLS handshake *as the GMS UID* through the dedicated inbound instead.
  # Failures remove the exact rule and never modify Box's regular routes.
  fcmu_proxy_insert "$uid" "$candidate" || return 1
  current_boot=$(cat /proc/sys/kernel/random/boot_id 2>/dev/null)
  case "$current_boot" in ''|*[!A-Za-z0-9-]*) fcmu_proxy_remove "$uid" "$candidate"; return 1;; esac
  printf '%s %s %s %s %s trial\n' "$current_boot" "$current_net" "$uid" "$candidate" "$now" > "$FCMU_PROXY_ROUTE_FILE" || {
    fcmu_proxy_remove "$uid" "$candidate"
    return 1
  }
  tls=$("$BB" timeout -k 1 9 su -s /system/bin/sh "$uid" -c \
    "/system/bin/curl --noproxy '*' -v --head --connect-timeout 3 --max-time 6 --resolve mtalk.google.com:5228:$candidate https://mtalk.google.com:5228/ -o /dev/null" 2>&1 || true)
  if printf '%s\n' "$tls" | grep -Fq 'SSL certificate verify ok.' &&
      printf '%s\n' "$tls" | grep -Fq 'host "mtalk.google.com" matched cert'; then
    log_msg "FCM guard: GMS UID MCS TLS authenticated through dedicated Box rescue ingress, ip=$candidate netid=$current_net; trying temporary resolver repair"
    return 0
  fi
  reason=$(printf '%s\n' "$tls" | grep -m1 '^curl: ' | cut -c1-130 || true)
  log_msg "FCM guard: isolated Box MCS TLS attempt failed reason=${reason:-unverified}; scoped NAT rule removed"
  fcmu_proxy_abort
  return 1
}
