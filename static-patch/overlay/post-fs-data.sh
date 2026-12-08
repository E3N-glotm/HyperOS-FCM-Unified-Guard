#!/system/bin/sh
MODDIR=${0%/*}
. "$MODDIR/bin/static_common.sh"
mkdir -p "$MODDIR/backend"
# Gate only the optional native runtime, BEFORE Zygisk specialization.
. "$MODDIR/bin/pk_boot_guard.sh"
pk_boot_pre
# Remove the previous boot's reboot instruction before any framework checks.
backend_note CHECKING "checking cached framework for this boot"
# An incomplete prior boot quarantines only that generated backend, never the
# module or its base workers. A changed system/policy can build a new backend.
if [ -r "$MODDIR/backend/pending" ]; then
  old_gen=$(cat "$MODDIR/backend/pending" 2>/dev/null)
  old_boot=$(cat "$MODDIR/backend/pending.boot" 2>/dev/null)
  if [ -z "$old_boot" ]; then
    read -r old_mount_boot old_mount_gen < "$MODDIR/backend/mounted" 2>/dev/null || true
    [ "$old_mount_gen" != "$old_gen" ] || old_boot=$old_mount_boot
  fi
  if [ -n "$old_boot" ] && [ "$old_boot" = "$(boot_id)" ]; then
    backend_note MOUNTED "framework mount already attempted in this boot; waiting for acknowledgement"
    exit 0
  fi
  if [ -n "$old_boot" ] && [ "$(cat "$MODDIR/backend/acknowledged" 2>/dev/null)" = "$old_boot $old_gen" ]; then
    rm -f "$MODDIR/backend/pending" "$MODDIR/backend/pending.boot"
  else
    cp "$MODDIR/backend/pending" "$MODDIR/backend/quarantine" || exit 0
    rm -f "$MODDIR/backend/pending" "$MODDIR/backend/pending.boot"
    backend_note QUARANTINED "previous framework boot was not acknowledged; base core remains enabled"
  fi
fi
cache_load || { backend_note DETECT "no usable cached backend; automatic detection after boot"; exit 0; }
if [ "$(cat "$MODDIR/backend/quarantine" 2>/dev/null)" = "$generation" ]; then
  backend_note QUARANTINED "cached generation is quarantined; base core remains enabled"
  exit 0
fi
cache_payload_ok || { backend_note REBUILD "cached files damaged; automatic regeneration after boot"; exit 0; }
cache_security_ok || { backend_note REBUILD "cached framework security context unavailable; base core starts independently"; exit 0; }
cache_source_ok || { backend_note REBUILD "system inputs changed; automatic regeneration after boot"; exit 0; }
backend_write_record "$MODDIR/backend/pending.boot" "$(boot_id)" || exit 0
backend_write_record "$MODDIR/backend/pending" "$generation" || exit 0
if ! mount -o bind "$CACHE_DIR/patched/services.jar" "$SOURCE_SERVICES_PATH"; then
  rm -f "$MODDIR/backend/pending" "$MODDIR/backend/pending.boot"
  backend_note ERROR "services mount failed; base core remains enabled"
  exit 0
fi
if [ -n "$SOURCE_MIUI_PATH" ] && ! mount -o bind "$CACHE_DIR/patched/miui-services.jar" "$SOURCE_MIUI_PATH"; then
  if umount "$SOURCE_SERVICES_PATH"; then
    backend_note ERROR "OEM mount failed; first mount reverted; base core remains enabled"
  else
    backend_note ERROR "OEM mount and first-mount rollback failed; framework activation incomplete"
  fi
  rm -f "$MODDIR/backend/pending" "$MODDIR/backend/pending.boot"
  exit 0
fi
printf '%s %s\n' "$(boot_id)" "$generation" > "$MODDIR/backend/mounted"
backend_note MOUNTED "verified framework mounted; waiting for Android boot acknowledgement; no further reboot needed"
