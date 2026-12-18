#!/usr/bin/env python3
"""Rebuild the exact-artifact, sleep-only v0.4.2 integration ZIP."""
import copy
import hashlib
from pathlib import Path
import sys
from zipfile import ZipFile

ROOT = Path(__file__).resolve().parents[1]
BASE_SHA = "ee4810caad46154cd497cd3b045025653864e8699250c728119ee214d6139bf1"
BASE_DEX = "740fceb8ea092fb17b010b340df24b0a5eb52813761358bf47bf17e1a7a8b56c"
BASE_TAG = b"version=0.4.1\nversionCode=40042\n"
NEW_TAG = b"version=0.4.2\nversionCode=40043\n"
FILENAME = "HyperOS-FCM-Unified-Guard-v0.4.2-integrated.zip"
OLD_APK = b"164f2b6271eef11afaf5c97984011f01329173099accf69bada3b815a26cbd44"
NEW_SLEEP_APK = b"0f6b1b790a81b9c4a641bd0fd3b9a93151b831a270be36fe5b685b53182ceb5b"
DEX_MARKERS = (b"PowerKeeperRuntimeEntry;", b"SleepNetworkPolicy;",
               b"onSleepModeWhitelistChange", b"setGmsDnsBlockerState",
               b"sleep_network=requested", b"getDozeWhiteListApps",
               b"VERIFIED_SLEEP_APK_OS408", OLD_APK, NEW_SLEEP_APK)


def sha(data):
    return hashlib.sha256(data).hexdigest()


def require(yes, reason):
    if not yes:
        raise ValueError(reason)


def build(base, dex, out):
    require(out.name == FILENAME and base.resolve() != out.resolve(), "unexpected output")
    require(sha(base.read_bytes()) == BASE_SHA, "official v0.4.1 release checksum mismatch")
    new_dex = dex.read_bytes()
    require(new_dex.startswith(b"dex\n") and len(new_dex) < 2 * 1024 * 1024, "invalid DEX")
    require(all(marker in new_dex for marker in DEX_MARKERS), "missing exact sleep/runtime marker")
    require(b"SleepNetworkPolicyTest" not in new_dex, "test code in production DEX")
    dns_source = (ROOT / "powerkeeper-runtime/src/io/github/e3n/fcmu/pk/PowerKeeperRuntimeEntry.java").read_bytes()
    require(OLD_APK in dns_source and NEW_SLEEP_APK not in dns_source,
            "the new sleep fingerprint must not expand the existing DNS gate")
    notes = (ROOT / "docs/V042_RELEASE.md").read_bytes().replace(b"\r\n", b"\n").rstrip(b"\n") + b"\n"
    out.parent.mkdir(parents=True, exist_ok=True)

    with ZipFile(base) as source:
        names = source.namelist()
        require(source.testzip() is None and len(names) == len(set(names)) == 83, "base structure")
        require(sha(source.read("powerkeeper-runtime.dex")) == BASE_DEX and NEW_SLEEP_APK not in source.read("powerkeeper-runtime.dex"),
                "base DEX must match installed v0.4.1")
        mac = source.read("module.prop")
        require(mac.count(BASE_TAG) == 1, "unexpected installed-module version")
        replacements = {"module.prop": mac.replace(BASE_TAG, NEW_TAG), "powerkeeper-runtime.dex": new_dex}
        added = "V042_RELEASE.txt"
        require(added not in names and set(replacements) <= set(names), "unexpected members")
        with ZipFile(out, "x") as result:
            result.comment = source.comment
            for entry in source.infolist():
                result.writestr(copy.copy(entry), replacements.get(entry.filename, source.read(entry)))
            inf = copy.copy(source.getinfo("V041_RELEASE.txt"))
            inf.filename = inf.orig_filename = added
            result.writestr(inf, notes)
        with ZipFile(out) as result:
            require(result.testzip() is None and result.namelist() == names + [added], "candidate structure")
            for name in names:
                before, after = source.getinfo(name), result.getinfo(name)
                require(result.read(after) == replacements.get(name, source.read(before)), "unexpected bytes: " + name)
                for attr in ("external_attr", "internal_attr", "create_system", "date_time", "compress_type"):
                    require(getattr(before, attr) == getattr(after, attr), "attributes differ: " + name)
            require(result.read(added) == notes, "release notes not preserved")
            require(result.read("fcm_ipv4_resolver.enable") == source.read("fcm_ipv4_resolver.enable"),
                    "scoped default DNS configuration was changed")
    digest = sha(out.read_bytes())
    out.with_suffix(".zip.sha256").write_bytes(f"{digest}  {out.name}\n".encode("ascii"))
    print("V042_SLEEP_CANDIDATE_VERIFIED", digest, "84 members, 2 replaced, 1 new, 81 byte-identical originals")


if __name__ == "__main__":
    build(*map(Path, sys.argv[1:]))
