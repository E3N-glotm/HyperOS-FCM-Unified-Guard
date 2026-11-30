#!/usr/bin/env python3
"""Produce the alpha34 integrated Magisk ZIP from the SHA-pinned alpha33 Release.

Only replace the FCM guard, health UI and module metadata; add one pure
read-only connectivity helper plus a release note. All Zygisk/PowerKeeper/
alarmtimer/Box recovery binaries remain identical to the official base.
"""
from __future__ import annotations

import hashlib
from pathlib import Path
import sys
import zipfile

BASE_SHA256 = "80d370c4de595ebec9dca40d4747f9e355268908583a7b10890d751511ac4e23"
OLD_VERSION = b"version=0.4.0-alpha.33\n"
NEW_VERSION = b"version=0.4.0-alpha.34\n"
OLD_CODE = b"versionCode=40033\n"
NEW_CODE = b"versionCode=40034\n"
SOURCES = {
    "bin/fcm_guard.sh": ("module/bin/fcm_guard.sh", "53fea71352b1206e399c520802259afb3779d166"),
    "bin/health_status.sh": ("module/bin/health_status.sh", "4c02fbe2b6906a107261b525941d470cac5c3984"),
    "bin/fcm_network_state.sh": ("module/bin/fcm_network_state.sh", "fb8f8fd0e0961719a88e00cb8f98a4dbf6d07344"),
}
NOTE = "ALPHA34_OFFLINE_BOOT_HEALTH.txt"
PRESERVED_CRITICAL = (
    "zygisk/arm64-v8a.so",
    "powerkeeper-runtime.dex",
    "bin/fcmu_alarm_wait",
    "bin/fcmu_socket_keepalive",
    "bin/fcm_dns_box_repair.sh",
    "bin/fcm_dns_hosts_fallback.sh",
    "service.sh",
    "customize.sh",
    "uninstall.sh",
)


def sha256(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def git_blob(data: bytes) -> str:
    return hashlib.sha1(
        b"blob " + str(len(data)).encode("ascii") + b"\0" + data
    ).hexdigest()


def new_zip_entry(name: str, mode: int = 0o100755) -> zipfile.ZipInfo:
    info = zipfile.ZipInfo(name, date_time=(2026, 11, 30, 0, 0, 0))
    info.compress_type = zipfile.ZIP_DEFLATED
    info.create_system = 3
    info.external_attr = mode << 16
    return info


def package(base_path: Path, target: Path, source_root: Path | None = None) -> None:
    root = source_root or Path(__file__).resolve().parents[1]
    base = base_path.read_bytes()
    assert sha256(base) == BASE_SHA256, "wrong/modified alpha33 Release base"
    replacements = {}
    for zip_name, (source, expected_git_sha) in SOURCES.items():
        data = (root / source).read_bytes()
        assert git_blob(data) == expected_git_sha, f"unreviewed source: {source}"
        assert data.startswith(b"#!/system/bin/sh\n")
        assert b"\r" not in data, f"CRLF in shell: {source}"
        replacements[zip_name] = data

    guard = replacements["bin/fcm_guard.sh"]
    health = replacements["bin/health_status.sh"]
    network = replacements["bin/fcm_network_state.sh"]
    for word in (
        b"fcm_network_state", b"NETWORK_UNREADY_FILE",
        b"waiting for connectivity, not declaring FCM failure",
        b"default network validated again; allowing native GMS reconnect grace",
        b"fcm_default_net_validated", b"fcm_mcs_endpoint_socket_ready",
        b"5228|5229|5230|443", b"verified_mcs",
    ):
        assert word in guard, f"missing auto recovery guard: {word!r}"
    for word in (
        b"FCM_HEALTH_CLASSIFY_BEGIN", b"FCM_HEALTH_CLASSIFY_END",
        b"validated network", b"no default network after boot/offline",
        b"fcm-validated-disconnect.state", b"boot_identity",
    ):
        assert word in health, f"missing health state policy: {word!r}"
    for word in (
        b"nc{[", b"EVER_VALIDATED", b"validated", b"unvalidated",
        b"offline", b"unknown",
    ):
        assert word in network, f"missing connectivity classification: {word!r}"

    with zipfile.ZipFile(base_path) as src:
        assert src.testzip() is None, "base archive corrupt"
        names = src.namelist()
        assert len(names) == len(set(names)), "duplicate base ZIP entries"
        assert set(replacements).intersection(names) == set(replacements) - {"bin/fcm_network_state.sh"}
        assert NOTE not in names
        meta = src.read("module.prop")
        assert meta.count(OLD_VERSION) == 1 and meta.count(OLD_CODE) == 1
        replacements["module.prop"] = meta.replace(OLD_VERSION, NEW_VERSION).replace(OLD_CODE, NEW_CODE)

        target.parent.mkdir(parents=True, exist_ok=True)
        with zipfile.ZipFile(target, "w", compression=zipfile.ZIP_DEFLATED) as dst:
            for info in src.infolist():
                dst.writestr(info, replacements.get(info.filename, src.read(info.filename)))
            dst.writestr(new_zip_entry("bin/fcm_network_state.sh"), replacements["bin/fcm_network_state.sh"])
            note = (
                "HyperOS FCM Unified Guard v0.4.0-alpha.34\n"
                "Offline boot/network not yet VALIDATED: FCM is pending, not a severe fault.\n"
                "When a default network becomes validated, allow native MCS reconnect\n"
                "before starting an outage timer; unknown OEM state remains unverified.\n"
                "Severe status requires a sustained FCM failure on a verified network.\n"
                "Preserves full alpha33 PowerKeeper/Zygisk/alarmtimer and bounded recovery.\n"
                "Does not guarantee zero outages or cross-device overnight stability.\n"
            ).encode("utf-8")
            dst.writestr(new_zip_entry(NOTE, 0o100644), note)

    with zipfile.ZipFile(base_path) as previous, zipfile.ZipFile(target) as generated:
        assert generated.testzip() is None
        assert generated.namelist() == previous.namelist() + ["bin/fcm_network_state.sh", NOTE]
        assert len(generated.namelist()) == len(set(generated.namelist()))
        for entry in previous.namelist():
            if entry not in ("bin/fcm_guard.sh", "bin/health_status.sh", "module.prop"):
                assert generated.read(entry) == previous.read(entry), f"unplanned content change: {entry}"
                assert generated.getinfo(entry).external_attr == previous.getinfo(entry).external_attr
        for entry in PRESERVED_CRITICAL:
            assert generated.read(entry) == previous.read(entry)
        for path, data in replacements.items():
            assert generated.read(path) == data, path
        assert b"version=0.4.0-alpha.34\n" in generated.read("module.prop")
        assert b"versionCode=40034\n" in generated.read("module.prop")
    digest = sha256(target.read_bytes())
    target.with_suffix(".zip.sha256").write_text(f"{digest}  {target.name}\n", encoding="ascii")
    print(f"ALPHA34_VERIFIED_SHA256={digest}")
    print(f"ALPHA34_ENTRIES={len(generated.namelist())}; ALPHA33_CRITICAL_COMPONENTS_UNCHANGED")


if __name__ == "__main__":
    if len(sys.argv) not in (3, 4):
        raise SystemExit("usage: package_alpha34.py OFFICIAL_ALPHA33_ZIP TARGET_ALPHA34_ZIP [SOURCE_ROOT]")
    package(Path(sys.argv[1]), Path(sys.argv[2]), Path(sys.argv[3]) if len(sys.argv) == 4 else None)
