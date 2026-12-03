#!/usr/bin/env python3
"""Build alpha36 on the official byte-verified alpha35 release."""
from pathlib import Path
import hashlib
import sys
import zipfile

BASE_SHA256 = "7b75e76415aa89685656849b53ae736f4b78fc519b963156e5cc61cce6bc526b"
SCRIPTS = ("bin/fcm_guard.sh", "bin/fcm_dns_hosts_fallback.sh",
           "bin/fcm_mcs_proxy_escape.sh", "bin/fcm_socket_keepalive.sh")
NOTE = "ALPHA36_DIRECT_RECOVERY.txt"
OLD_NOTE = "ALPHA35_CELLULAR_MCS_PROXY_ESCAPE.txt"
ROOT = Path(__file__).resolve().parents[1]
def sha(data):
    return hashlib.sha256(data).hexdigest()
def build(base, out):
    assert sha(base.read_bytes()) == BASE_SHA256, "unverified official alpha35 base"
    replacements = {s: (ROOT / "module" / s).read_bytes() for s in SCRIPTS}
    for data in replacements.values():
        assert data.startswith(b"#!/system/bin/sh\n") and b"\r" not in data
    assert b"fcmu_legacy_proxy_cleanup" in replacements[SCRIPTS[0]]
    assert b"fcmu_proxy_tls_trial" not in b"".join(replacements.values())
    note = (ROOT / "docs/ALPHA36_RELEASE.md").read_bytes()
    out.parent.mkdir(parents=True, exist_ok=True)
    with zipfile.ZipFile(base) as z:
        assert z.testzip() is None
        assert len(z.namelist()) == len(set(z.namelist()))
        assert set(SCRIPTS).issubset(z.namelist())
        meta = z.read("module.prop")
        assert meta.count(b"version=0.4.0-alpha.35\n") == 1
        assert meta.count(b"versionCode=40035\n") == 1
        replacements["module.prop"] = meta.replace(b"version=0.4.0-alpha.35\n", b"version=0.4.0-alpha.36\n").replace(b"versionCode=40035\n", b"versionCode=40036\n")
        with zipfile.ZipFile(out, "w", compression=zipfile.ZIP_DEFLATED) as result:
            for entry in z.infolist():
                result.writestr(entry, replacements.get(entry.filename, z.read(entry.filename)))
            info = zipfile.ZipInfo(NOTE, (2026,12,2,0,0,0))
            info.compress_type = zipfile.ZIP_DEFLATED
            info.create_system = 3
            info.external_attr = 0o100644 << 16
            result.writestr(info, note)
    with zipfile.ZipFile(base) as a, zipfile.ZipFile(out) as b:
        assert b.testzip() is None and b.namelist() == a.namelist() + [NOTE]
        for entry in a.infolist():
            n = entry.filename
            assert a.getinfo(n).external_attr == b.getinfo(n).external_attr
            assert b.read(n) == replacements.get(n, a.read(n)), n
        assert b.read(NOTE) == note
    digest = sha(out.read_bytes())
    out.with_suffix(".zip.sha256").write_text(f"{digest}  {out.name}\n", encoding="ascii", newline="\n")
    print("ALPHA36_SHA256=" + digest)
    print("PRESERVED_ALL_OTHER_PAYLOADS; " + str(len(replacements)) + " changed + 1 note")
    for n,v in replacements.items():
        print(n, sha(v))
if __name__ == "__main__":
    if len(sys.argv) != 3:
        raise SystemExit("usage: package_alpha36.py OFFICIAL_ALPHA35_ZIP OUTPUT_ZIP")
    build(Path(sys.argv[1]), Path(sys.argv[2]))
