#!/usr/bin/env python3
"""Build a byte-preserving Magisk alpha35 from the official alpha34 release.

Only GMS's explicitly proven cellular MCS fallback is updated. The native
PowerKeeper/Zygisk/alarmtimer, runtime/health, installation and cleanup paths
are identical to the official release.
"""
from __future__ import annotations

import hashlib
import pathlib
import sys
import zipfile

BASE_SHA256 = "82ff02e7fc8e271062a626f75fa8c9d1b72246f2708b7ba6cfbf7601659d5108"
OLD_VERSION = b"version=0.4.0-alpha.34\n"
NEW_VERSION = b"version=0.4.0-alpha.35\n"
OLD_CODE = b"versionCode=40034\n"
NEW_CODE = b"versionCode=40035\n"
SOURCES = {
    "bin/fcm_guard.sh": ("module/bin/fcm_guard.sh", "d59991b363bce15eab286a3013a68b01cd7fc80b"),
    "bin/fcm_dns_hosts_fallback.sh": ("module/bin/fcm_dns_hosts_fallback.sh", "a5f008d5064b1b518b2bdbf34aa7a274102f58e0"),
    "bin/fcm_mcs_proxy_escape.sh": ("module/bin/fcm_mcs_proxy_escape.sh", "1e63d1846b14f1c858a261396f88281f65b6d9cd"),
}
NEW_HELPER = "bin/fcm_mcs_proxy_escape.sh"
NOTE = "ALPHA35_CELLULAR_MCS_PROXY_ESCAPE.txt"
CHANGED = frozenset(("module.prop", "bin/fcm_guard.sh", "bin/fcm_dns_hosts_fallback.sh"))
PRESERVE = (
    "zygisk/arm64-v8a.so",
    "powerkeeper-runtime.dex",
    "bin/fcmu_alarm_wait",
    "bin/fcmu_socket_keepalive",
    "bin/health_status.sh",
    "bin/fcm_network_state.sh",
    "bin/fcm_dns_box_repair.sh",
    "service.sh",
    "customize.sh",
)


def sha256(payload: bytes) -> str:
    return hashlib.sha256(payload).hexdigest()


def git_blob(payload: bytes) -> str:
    return hashlib.sha1(b"blob " + str(len(payload)).encode("ascii") +
                        b"\0" + payload).hexdigest()


def new_info(name: str, mode: int) -> zipfile.ZipInfo:
    info = zipfile.ZipInfo(name, date_time=(2026, 12, 1, 0, 0, 0))
    info.compress_type = zipfile.ZIP_DEFLATED
    info.create_system = 3
    info.external_attr = mode << 16
    return info


def build(base_file: pathlib.Path, result: pathlib.Path,
          project: pathlib.Path | None = None) -> None:
    root = project or pathlib.Path(__file__).resolve().parents[1]
    assert sha256(base_file.read_bytes()) == BASE_SHA256, "unverified alpha34 base"
    replacements = {}
    for name, (path, expected_git_sha) in SOURCES.items():
        data = (root / path).read_bytes()
        assert git_blob(data) == expected_git_sha, f"unexpected source revision: {path}"
        assert data.startswith(b"#!/system/bin/sh\n")
        assert b"\r" not in data
        replacements[name] = data

    guard = replacements["bin/fcm_guard.sh"]
    hosts = replacements["bin/fcm_dns_hosts_fallback.sh"]
    escape = replacements[NEW_HELPER]
    for token in (
        b'fcmu_proxy_reconcile', b'bin/fcm_mcs_proxy_escape.sh',
        b'fcm_mcs_endpoint_socket_ready', b'fcm_default_net_validated',
        b'NETWORK_UNREADY_FILE',
    ):
        assert token in guard
    for token in (
        b'fcmu_proxy_tls_trial', b'fcmu_proxy_abort', b'fcmu_proxy_commit',
        b'fcm_hosts_connection_verified', b'fcm_hosts_recover_abandoned',
    ):
        assert token in hosts
    for token in (
        b'--uid-owner', b'--dport 5228', b'0x1000000/0x1000000',
        b'SSL certificate verify ok.', b'fcm_hosts_network_safe', b'committed', b'trial',
        b'current_boot', b'fcmu_proxy_box_ready',
    ):
        assert token in escape, token

    note = (
        "HyperOS FCM Unified Guard v0.4.0-alpha.35\n"
        "Recover only evidence-confirmed cellular FCM failures.\n"
        "The existing direct GMS TCP 5228 exemption can be bad when a\n"
        "mobile carrier blocks Google's direct path but sing-box works.\n"
        "After >=15 minutes of GMS outage, only on a VALIDATED cellular\n"
        "default network with working Box and authentic mtalk.google.com\n"
        "TLS, try an exact GMS UID+public IPv4+TCP5228 proxy route.\n"
        "Independently validate TLS as GMS UID, perform existing scoped\n"
        "temporary resolver transaction, commit only if actual MCS socket\n"
        "is verified; otherwise remove the owned route immediately.\n"
        "A new boot, network switch or Box failure also removes the route.\n"
        "No permanent bypass rules, no system-wide IPv6/DNS changes.\n"
        "Full prior alpha34 functionality and existing binary payloads kept.\n"
        "Field success under an actual overnight mobile outage is pending.\n"
    ).encode("utf-8")

    with zipfile.ZipFile(base_file) as prev:
        assert prev.testzip() is None
        names = prev.namelist()
        assert len(names) == len(set(names))
        assert NEW_HELPER not in names and NOTE not in names
        assert set(CHANGED).issubset(names)
        old_meta = prev.read("module.prop")
        assert old_meta.count(OLD_VERSION) == 1
        assert old_meta.count(OLD_CODE) == 1
        replacements["module.prop"] = old_meta.replace(
            OLD_VERSION, NEW_VERSION).replace(OLD_CODE, NEW_CODE)
        result.parent.mkdir(parents=True, exist_ok=True)
        with zipfile.ZipFile(result, "w", compression=zipfile.ZIP_DEFLATED) as out:
            for entry in prev.infolist():
                out.writestr(entry, replacements.get(entry.filename, prev.read(entry.filename)))
            out.writestr(new_info(NEW_HELPER, 0o100755), replacements[NEW_HELPER])
            out.writestr(new_info(NOTE, 0o100644), note)

    with zipfile.ZipFile(base_file) as base, zipfile.ZipFile(result) as out:
        assert out.testzip() is None
        assert out.namelist() == base.namelist() + [NEW_HELPER, NOTE]
        assert len(out.namelist()) == len(set(out.namelist()))
        for entry in base.namelist():
            if entry not in CHANGED:
                assert out.read(entry) == base.read(entry), f"unexpected modification {entry}"
                assert out.getinfo(entry).external_attr == base.getinfo(entry).external_attr
        for entry in PRESERVE:
            assert out.read(entry) == base.read(entry)
        for name, blob in replacements.items():
            assert out.read(name) == blob, name
    digest = sha256(result.read_bytes())
    result.with_suffix(".zip.sha256").write_text(
        f"{digest}  {result.name}\n", encoding="ascii")
    print(f"ALPHA35_SHA256={digest}")
    print(f"ALPHA35_FILES={len(out.namelist())}; ALL_NATIVE_AND_HEALTH_COMPONENTS_PRESERVED")


if __name__ == "__main__":
    if len(sys.argv) not in (3, 4):
        raise SystemExit("usage: package_alpha35.py OFFICIAL_ALPHA34_ZIP OUTPUT_ALPHA35_ZIP [SOURCE_ROOT]")
    build(pathlib.Path(sys.argv[1]), pathlib.Path(sys.argv[2]),
          pathlib.Path(sys.argv[3]) if len(sys.argv) == 4 else None)
