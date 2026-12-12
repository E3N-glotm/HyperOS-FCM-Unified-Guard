#!/usr/bin/env python3
"""Rebuild v0.4.1 from the published, checksum-pinned v0.4.0 distribution."""
import copy
import hashlib
from pathlib import Path
import sys
from zipfile import ZipFile

ROOT = Path(__file__).resolve().parents[1]
BASE = "bd21ae31529c20147e78bb78ad94157d2f5575ec125bdcc4d3ed84fcb37c6f90"
NAME = "HyperOS-FCM-Unified-Guard-v0.4.1-integrated.zip"


def sha(data):
    return hashlib.sha256(data).hexdigest()


def require(value, detail):
    if not value:
        raise ValueError(detail)


def source(path):
    return (ROOT / path).read_bytes().replace(b"\r\n", b"\n").rstrip(b"\n") + b"\n"


def build(base, dex, out):
    require(out.name == NAME and base.resolve() != out.resolve(), "unexpected release name")
    require(sha(base.read_bytes()) == BASE, "v0.4.0 asset SHA-256 mismatch")
    runtime = dex.read_bytes()
    require(runtime.startswith(b"dex\n") and len(runtime) < 2 * 1024 * 1024, "invalid DEX")
    for marker in (b"PowerKeeperRuntimeEntry;", b"SleepNetworkPolicy;", b"onSleepModeWhitelistChange",
                   b"sleep_network=requested", b"setGmsDnsBlockerState", b"getDozeWhiteListApps"):
        require(marker in runtime, marker)
    require(b"SleepNetworkPolicyTest" not in runtime, "test code in production payload")
    out.parent.mkdir(parents=True, exist_ok=True)
    with ZipFile(base) as src:
        require(src.testzip() is None and len(src.namelist()) == len(set(src.namelist())) == 81, "base ZIP")
        prop = src.read("module.prop")
        require(b"version=0.4.0\nversionCode=40041\n" in prop, "base version")
        changes = {
            "module.prop": prop.replace(b"version=0.4.0\nversionCode=40041\n",
                                        b"version=0.4.1\nversionCode=40042\n"),
            "powerkeeper-runtime.dex": runtime,
        }
        for name in ("fcm_guard", "health_status", "unified_event_worker"):
            name = "bin/" + name + ".sh"
            changes[name] = source("module/" + name)
        additions = {
            "bin/fcm_sleep_network.sh": ("bin/fcm_network_state.sh", source("module/bin/fcm_sleep_network.sh")),
            "V041_RELEASE.txt": ("ALPHA391_RELEASE.txt", source("docs/V041_RELEASE.md")),
        }
        require(set(changes) <= set(src.namelist()) and not set(additions).intersection(src.namelist()), "entries")
        with ZipFile(out, "w") as dst:
            dst.comment = src.comment
            for entry in src.infolist():
                dst.writestr(copy.copy(entry), changes.get(entry.filename, src.read(entry)))
            for name, (template, payload) in additions.items():
                info = copy.copy(src.getinfo(template))
                info.filename = info.orig_filename = name
                dst.writestr(info, payload)
        with ZipFile(out) as dst:
            require(dst.testzip() is None and dst.namelist() == src.namelist()+list(additions), "output ZIP")
            for name in dst.namelist():
                template, expected = additions[name] if name in additions else (name, changes.get(name, src.read(name)))
                require(dst.read(name) == expected, name)
                a, b = src.getinfo(template), dst.getinfo(name)
                for attr in ("external_attr", "internal_attr", "create_system", "date_time", "compress_type"):
                    require(getattr(a, attr) == getattr(b, attr), (name, attr))
                if name.endswith(".sh"):
                    require(b"\r" not in expected, name)
            require(dst.read("fcm_ipv4_resolver.enable") == b"", "default resolver flag")
            require(b"fcm_sleep_network.sh" in dst.read("bin/fcm_guard.sh"), "sleep integration")
    digest = sha(out.read_bytes())
    out.with_suffix(".zip.sha256").write_bytes(f"{digest}  {out.name}\n".encode("ascii"))
    print("V041_VERIFIED", digest, "83 entries, 5 replacements, 2 additions, 76 unchanged")


if __name__ == "__main__":
    build(*map(Path, sys.argv[1:]))
