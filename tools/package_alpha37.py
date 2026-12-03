#!/usr/bin/env python3
"""Build alpha37 on the official byte-verified alpha35 release (or tested local alpha36)."""
from pathlib import Path
import hashlib
import sys
import zipfile

BASE36_SHA256 = "9c17bd9c11778b0e642e30ee7a38e05df57f20554ff731e94225792ce1ec3a5e"
BASE35_SHA256 = "7b75e76415aa89685656849b53ae736f4b78fc519b963156e5cc61cce6bc526b"
SCRIPTS = ("bin/fcm_guard.sh", "bin/fcm_dns_hosts_fallback.sh")
NOTE = "ALPHA37_IPV4_RECOVERY.txt"
ROOT = Path(__file__).resolve().parents[1]
def sha(data):
    return hashlib.sha256(data).hexdigest()
def build(base, out):
    digest = sha(base.read_bytes())
    assert digest in (BASE35_SHA256, BASE36_SHA256), "unverified base"
    direct = digest == BASE35_SHA256
    scripts = SCRIPTS + (("bin/fcm_mcs_proxy_escape.sh", "bin/fcm_socket_keepalive.sh") if direct else ())
    replacements = {s: (ROOT / "module" / s).read_bytes() for s in scripts}
    extra = [("ALPHA36_DIRECT_RECOVERY.txt", (2026,12,2,0,0,0), (ROOT / "docs/ALPHA36_RELEASE.md").read_bytes())] if direct else []
    for data in replacements.values():
        assert data.startswith(b"#!/system/bin/sh\n") and b"\r" not in data
    assert b"fcmu_legacy_proxy_cleanup" in replacements[SCRIPTS[0]]
    assert b"fcmu_proxy_tls_trial" not in b"".join(replacements.values())
    note = (ROOT / "docs/ALPHA37_RELEASE.md").read_bytes()
    extra.append((NOTE, (2026,12,3,0,0,0), note))
    out.parent.mkdir(parents=True, exist_ok=True)
    with zipfile.ZipFile(base) as z:
        assert z.testzip() is None
        assert len(z.namelist()) == len(set(z.namelist()))
        assert set(scripts).issubset(z.namelist())
        meta = z.read("module.prop")
        old = b"35" if direct else b"36"
        old_version = b"version=0.4.0-alpha." + old + b"\n"
        old_code = b"versionCode=400" + old + b"\n"
        assert meta.count(old_version) == 1
        assert meta.count(old_code) == 1
        replacements["module.prop"] = meta.replace(old_version, b"version=0.4.0-alpha.37\n").replace(old_code, b"versionCode=40037\n")
        with zipfile.ZipFile(out, "w", compression=zipfile.ZIP_DEFLATED) as result:
            for entry in z.infolist():
                result.writestr(entry, replacements.get(entry.filename, z.read(entry.filename)))
            for name, timestamp, data in extra:
                info = zipfile.ZipInfo(name, timestamp)
                info.compress_type = zipfile.ZIP_DEFLATED
                info.create_system = 3
                info.external_attr = 0o100644 << 16
                result.writestr(info, data)
    with zipfile.ZipFile(base) as a, zipfile.ZipFile(out) as b:
        assert b.testzip() is None and b.namelist() == a.namelist() + [name for name, _, _ in extra]
        for entry in a.infolist():
            n = entry.filename
            assert a.getinfo(n).external_attr == b.getinfo(n).external_attr
            assert b.read(n) == replacements.get(n, a.read(n)), n
        for name, _, data in extra:
            assert b.read(name) == data
    digest = sha(out.read_bytes())
    out.with_suffix(".zip.sha256").write_text(f"{digest}  {out.name}\n", encoding="ascii", newline="\n")
    print("ALPHA37_SHA256=" + digest)
    print("PRESERVED_ALL_OTHER_PAYLOADS; " + str(len(replacements)) + " changed + " + str(len(extra)) + " notes")
    for n,v in replacements.items():
        print(n, sha(v))
if __name__ == "__main__":
    if len(sys.argv) != 3:
        raise SystemExit("usage: package_alpha37.py VERIFIED_ALPHA35_OR_ALPHA36_ZIP OUTPUT_ZIP")
    build(Path(sys.argv[1]), Path(sys.argv[2]))
