#!/bin/sh
set -eu
ROOT=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
GUARD=$ROOT/module/bin/fcm_guard.sh
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT HUP INT TERM
sed -n '/^# Enabled mode never mutates the shared resolver\./,/^# alpha11: UNKNOWN_HOST/p' "$GUARD" | sed '$d' > "$T/fragment"
printf '%s\n' '  flush_android_dns "$now"' 'fi' >> "$T/fragment"
test -s "$T/fragment"
cat > "$T/harness" <<'EOF'
MODDIR=$1
now=100
outage=300
rate_limited_dns_log(){ :; }
soft_reconnect_if_stalled(){ echo soft; return 0; }
flush_android_dns(){ echo shared; }
EOF
cat "$T/fragment" >> "$T/harness"
mkdir "$T/module"
[ "$(sh "$T/harness" "$T/module")" = shared ]
touch "$T/module/fcm_ipv4_resolver.enable"
[ "$(sh "$T/harness" "$T/module")" = soft ]
echo not-empty > "$T/module/fcm_ipv4_resolver.enable"
[ "$(sh "$T/harness" "$T/module")" = shared ]
rm "$T/module/fcm_ipv4_resolver.enable"
touch "$T/foreign"
ln -s "$T/foreign" "$T/module/fcm_ipv4_resolver.enable"
if [ -L "$T/module/fcm_ipv4_resolver.enable" ]; then
  [ "$(sh "$T/harness" "$T/module")" = shared ]
else
  # Git for Windows may emulate symlinks by copying the target.
  case "$(uname -s)" in MINGW*|MSYS*) echo "SKIP symlink semantics on Windows";; *) exit 1;; esac
fi
echo "PASS: opt-in scoped mode avoids shared recovery, default/invalid marker retain original"
