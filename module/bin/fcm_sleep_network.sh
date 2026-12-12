#!/system/bin/sh
# v0.4.1. Read only. Never write a UID rule or change a device-wide switch.
# The OEM clears this set on exit. Zero while awake is NOT a failure.
fcm_sleep_dump() {
  if [ -x /data/adb/magisk/busybox ]; then
    /data/adb/magisk/busybox timeout 4 dumpsys netpolicy </dev/null
  else
    timeout 4 dumpsys netpolicy </dev/null
  fi
}

fcm_sleep_snapshot() {
  # Stream the large report, require its exact count, unique numeric rows,
  # the following field and a clean dumpsys exit. Avoid matching other sets.
  { fcm_sleep_dump 2>/dev/null && printf '\nFCMU_NETPOLICY_DONE\n'; } |
    awk -v uid="${1:-}" '
    /^Dump of MiuiNetworkPolicyManagerService:/ { vendor=1; next }
    /^mSleepModeWhitelistUids:/ {
      if (!vendor || ++headers!=1 || $0 !~ /^mSleepModeWhitelistUids:[0-9]+$/) bad=1
      split($0,a,":"); wanted=a[2]+0; rows=1; next
    }
    rows && /^  [0-9]+$/ {
      if (seen[$1]++ || ++count>wanted) bad=1
      if (uid!="" && $1==uid) found=1
      next
    }
    rows { if ($0!~/^m[A-Za-z0-9_]+:/) bad=1; rows=0 }
    /^FCMU_NETPOLICY_DONE$/ { done=1 }
    END {
      if (!done || headers!=1 || rows || bad || count+0!=wanted) print "unknown"
      else if (wanted==0) print "empty"
      else if (uid=="") print "populated"
      else print (found?"present":"absent")
    }'
}

# Only the locked guard calls this, on a confirmed outage. Return success
# ONCE on a populated -> empty transition on this boot, network and outage.
# This can shorten only the soft retry interval, never authorize a restart.
fcm_sleep_exit_once() (
  case "$1:$2" in *[!0-9:]*|:*|*:) exit 1;; esac
  boot=$(cat /proc/sys/kernel/random/boot_id 2>/dev/null) || exit 1
  case "$boot" in ''|*[!a-fA-F0-9-]*) exit 1;; esac
  key="$boot $1 $2"
  file="$RUNDIR/fcm-sleep-transition.state"
  [ ! -L "$file" ] || exit 1
  previous=
  if [ -f "$file" ]; then IFS= read -r previous < "$file" || previous=; fi
  [ "$previous" != "$key used" ] || exit 1
  case "$(fcm_sleep_snapshot)" in
    populated)
      if [ "$previous" != "$key armed" ]; then
        (umask 077; printf '%s armed\n' "$key" > "$file") || exit 1
      fi
      exit 1;;
    empty)
      [ "$previous" = "$key armed" ] || exit 1
      (umask 077; printf '%s used\n' "$key" > "$file") || exit 1
      exit 0;;
    *) exit 1;;
  esac
)

# Called only with an audit belonging to the mapped PowerKeeper PID.
# The tiny persisted receipt allows a later awake check to report the
# most recent verified sleep request without assuming the set stays live.
fcm_sleep_health() {
  if ! grep -q 'hook pk[.]sleep[.]network=hook_installed$' "$pk_runtime_audit" 2>/dev/null; then
    emit GRAY PK_SLEEP "sleep hook unverified on this PowerKeeper build"
    return
  fi
  sl_record=$(awk '$2~/^sleep_network=/{last=$0} END{print last}' "$pk_runtime_audit" 2>/dev/null)
  case "$sl_record" in
    *'sleep_network=extra_failed') emit YELLOW PK_SLEEP "additional GMS sleep request failed; original OEM calls preserved"; return;;
    *'sleep_network=requested uid='*) ;;
    *) emit GRAY PK_SLEEP "sleep hook installed; waiting for an OEM network allow request"; return;;
  esac
  sl_ms=$(printf '%s\n' "$sl_record" | awk '{print $1}')
  sl_uid=${sl_record##*uid=}
  case "$sl_ms:$sl_uid" in *[!0-9:]*|:*|*:) return;; esac
  [ "${#sl_ms}" = 13 ] && [ "${#sl_uid}" = 5 ] || return
  sl_when=$((sl_ms/1000))
  if [ "$sl_when" -lt "$pk_boot_epoch" ] || [ "$sl_when" -gt "$now" ]; then
    emit GRAY PK_SLEEP "no current sleep request timestamp"; return
  fi
  sl_key="$boot_identity $pk_pid $sl_ms $sl_uid"
  sl_file="$RUNDIR/fcm-sleep-verified.state"
  if [ -f "$sl_file" ] && [ ! -L "$sl_file" ] && grep -Fqx "$sl_key" "$sl_file"; then
    emit GREEN PK_SLEEP "last request verified in OEM sleep set uid=$sl_uid at request_ms=$sl_ms; delivery unverified"
    return
  fi
  if [ $((now-sl_when)) -le 900 ]; then
    sl_actual=$(probe5 cmd package list packages -U --user 0 com.google.android.gms </dev/null 2>/dev/null |
      awk '$1=="package:com.google.android.gms" && $2~/^uid:[0-9]+$/ {sub(/^uid:/,"",$2);print $2}')
    if [ "$sl_uid" = "$sl_actual" ]; then
      case "$(fcm_sleep_snapshot "$sl_uid")" in
        present)
          if [ ! -L "$sl_file" ]; then
            (umask 077; printf '%s\n' "$sl_key" > "$sl_file") || true
          fi
          emit GREEN PK_SLEEP "GMS uid=$sl_uid observed in OEM sleep set request_ms=$sl_ms; delivery unverified"
          return;;
        absent)
          if [ $((now-sl_when)) -ge 5 ]; then
            emit YELLOW PK_SLEEP "populated OEM sleep set lacks requested GMS uid=$sl_uid"
            return
          fi;;
      esac
    fi
  fi
  emit GRAY PK_SLEEP "GMS sleep request observed; set cleared or membership not yet confirmed"
}
