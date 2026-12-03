#!/system/bin/sh
# Migration-only cleanup for alpha35. FCM must remain DIRECT.
# Never install a MARK, enable Box, or require a proxy for recovery.
fcmu_legacy_proxy_cleanup() (
  legacy_state="$RUNDIR/fcm_mcs_proxy_route.state"
  command -v iptables >/dev/null 2>&1 || exit 0
  legacy_rules=$(iptables -w 5 -t mangle -S BOX_LOCAL 2>/dev/null) || exit 0
  # Match the complete historical rule, accepting the two canonical
  # destination/protocol orders; never delete arbitrary user MARK rules.
  legacy_pairs=$(printf '%s\n' "$legacy_rules" | awk '
    $1=="-A" && $2=="BOX_LOCAL" && NF==22 {
      if($3=="-d" && $5=="-p" && $6=="tcp") ip=$4;
      else if($3=="-p" && $4=="tcp" && $5=="-d") ip=$6;
      else next;
      if($7!="-m" || $8!="owner" || $9!="--uid-owner" ||
         $10!~/^[0-9]+$/ || $10<10000 ||
         $11!="-m" || $12!="tcp" || $13!="--dport" || $14!="5228" ||
         $15!="-m" || $16!="comment" || $17!="--comment" ||
         ($18!="fcmu-mcs-cell-escape" && $18!="\"fcmu-mcs-cell-escape\"") ||
         $19!="-j" || $20!="MARK" || $21!="--set-xmark" ||
         $22!="0x1000000/0x1000000") next;
      if(ip!~/^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+\/32$/) next;
      print $10, ip;
    }')
  # Exact deletion only. The number of attempts is bounded by the snapshot.
  legacy_failed=0
  while read -r legacy_uid legacy_ip; do
    [ -n "$legacy_uid" ] || continue
    if iptables -w 5 -t mangle -D BOX_LOCAL -p tcp -d "$legacy_ip" \
      -m owner --uid-owner "$legacy_uid" -m tcp --dport 5228 \
      -m comment --comment fcmu-mcs-cell-escape \
      -j MARK --set-xmark 0x1000000/0x1000000 >/dev/null 2>&1; then
      log_msg "FCM guard: removed legacy alpha35 proxy route uid=$legacy_uid ip=$legacy_ip"
    else
      legacy_failed=1
    fi
  done <<EOF
$legacy_pairs
EOF
  [ "$legacy_failed" = 0 ] || exit 1
  # Refuse to clear migration state if an owned rule remains unrecognized.
  legacy_rules=$(iptables -w 5 -t mangle -S BOX_LOCAL 2>/dev/null) || exit 1
  printf '%s\n' "$legacy_rules" | grep -Fq 'fcmu-mcs-cell-escape' && exit 1
  [ ! -e "$legacy_state" ] || rm -f "$legacy_state"
  exit 0
)
