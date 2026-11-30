#!/system/bin/sh
# Read-only connectivity classification shared by the push-recovery worker and
# status UI. Never infer real network service from Wi-Fi/mobile toggle states.
# A large Android 17 dumpsys may exceed MAX_ARG_STRLEN if stored in a variable:
# always parse it as a streaming pipeline.
fcm_network_dump() {
  if [ -x /data/adb/magisk/busybox ]; then
    /data/adb/magisk/busybox timeout 8 dumpsys connectivity
  else
    timeout 8 dumpsys connectivity
  fi
}
fcm_network_state() {
  fcm_network_dump 2>/dev/null | awk '
    $1=="Active" && $2=="default" && $3=="network:" {
      saw_default=1
      netid=$4
      if (netid !~ /^[0-9]+$/) { explicit_offline=1; netid="" }
      next
    }
    netid!="" && index($0,"NetworkAgentInfo{") &&
      index($0,"network{"netid"}") {
      # The early Score(EVER_VALIDATED) is historical and cannot establish
      # current connectivity. Only current nc{[ ... Capabilities counts.
      nc=index($0,"nc{[")
      if (!nc) next
      caps=substr($0,nc)
      marker=index(caps,"Capabilities:")
      if (!marker) next
      caps=substr(caps,marker+length("Capabilities:"))
      sub(/^[[:space:]]*/,"",caps)
      sub(/[[:space:]].*$/,"",caps)
      caps="&"caps"&"
      inspected=1
      if (index(caps,"&INTERNET&") && index(caps,"&VALIDATED&"))
        verified=1
    }
    END {
      if (verified) print "validated "netid
      else if (inspected) print "unvalidated "netid
      else if (explicit_offline) print "offline"
      else print "unknown"
    }
  '
}
