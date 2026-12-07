#!/usr/bin/env python3
"""Promote exact tested alpha38-preview payload with enabled marker by default."""
from pathlib import Path
import copy, hashlib, sys, zipfile
BASE_SHA = "c3cc2e46249f10a6d43056f49ad3d54d6cd33d5759149d970b009e5e45e3ecce"
NATIVE_SHA = "edf7b20fbffdddb0d9b462a88169bd9039eba51506ea999b88ee060c4dca52cf"
GUARD_SHA = "582c884a8a9f935924bd96255c0d61e242c5f5efc88d8ba18ddaea8d9ef3a360"
MARK = "fcm_ipv4_resolver.enable"
NOTE = "ALPHA39_RELEASE.txt"
root = Path(__file__).resolve().parents[1]
def sha(b): return hashlib.sha256(b).hexdigest()
def build(base, out):
    assert sha(base.read_bytes()) == BASE_SHA
    note = (root / "docs/ALPHA39_RELEASE.md").read_bytes()
    with zipfile.ZipFile(base) as src:
        assert src.testzip() is None
        assert len(src.namelist()) == len(set(src.namelist()))
        assert MARK not in src.namelist() and NOTE not in src.namelist()
        assert sha(src.read("zygisk/arm64-v8a.so")) == NATIVE_SHA
        assert sha(src.read("bin/fcm_guard.sh")) == GUARD_SHA
        assert src.read("bin/fcm_guard.sh") == (root / "module/bin/fcm_guard.sh").read_bytes()
        prop = src.read("module.prop")
        assert prop.count(b"version=0.4.0-alpha.38-preview\n") == 1
        assert prop.count(b"versionCode=40038\n") == 1
        prop = prop.replace(b"version=0.4.0-alpha.38-preview\n", b"version=0.4.0-alpha.39\n").replace(b"versionCode=40038\n", b"versionCode=40039\n")
        out.parent.mkdir(parents=True, exist_ok=True)
        with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED) as dst:
            for item in src.infolist():
                dst.writestr(copy.copy(item), prop if item.filename == "module.prop" else src.read(item.filename))
            for name, data in ((MARK, b""), (NOTE, note)):
                item = zipfile.ZipInfo(name, (2026,12,7,0,0,0))
                item.create_system = 3
                item.external_attr = 0o100644 << 16
                item.compress_type = zipfile.ZIP_DEFLATED
                dst.writestr(item, data)
        with zipfile.ZipFile(out) as dst:
            assert dst.testzip() is None
            assert dst.namelist() == src.namelist() + [MARK, NOTE]
            assert dst.read(MARK) == b""
            assert dst.getinfo(MARK).external_attr >> 16 == 0o100644
            assert dst.read(NOTE) == note
            for item in src.infolist():
                assert dst.getinfo(item.filename).external_attr == item.external_attr
                assert dst.read(item.filename) == (prop if item.filename == "module.prop" else src.read(item.filename)), item.filename
    digest = sha(out.read_bytes())
    out.with_suffix(".zip.sha256").write_bytes(f"{digest}  {out.name}\n".encode("ascii"))
    print("ALPHA39_SHA256", digest, "77 unchanged payloads; version + empty enable marker + note")
if __name__ == "__main__":
    build(*map(Path, sys.argv[1:]))
