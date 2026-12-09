#!/usr/bin/env python3
"""Promote the immutable device-tested alpha39.1 ZIP without runtime changes."""
from pathlib import Path
import copy, hashlib, sys, zipfile
BASE_SHA = "cac92c7ec5c0369a43650df61c2f5871a22a997c84c61717455fcc89201605c2"
def sha(b):
    return hashlib.sha256(b).hexdigest()
def build(base, out):
    assert sha(base.read_bytes()) == BASE_SHA
    out.parent.mkdir(parents=True, exist_ok=True)
    with zipfile.ZipFile(base) as src:
        assert src.testzip() is None
        assert len(src.namelist()) == len(set(src.namelist())) == 81
        assert src.read("fcm_ipv4_resolver.enable") == b""
        prop = src.read("module.prop")
        assert prop.count(b"version=0.4.0-alpha.39.1\n") == 1
        assert prop.count(b"versionCode=40040\n") == 1
        prop = prop.replace(b"version=0.4.0-alpha.39.1\n", b"version=0.4.0\n").replace(b"versionCode=40040\n", b"versionCode=40041\n")
        with zipfile.ZipFile(out, "w") as dst:
            dst.comment = src.comment
            for entry in src.infolist():
                dst.writestr(copy.copy(entry), prop if entry.filename == "module.prop" else src.read(entry.filename))
        with zipfile.ZipFile(out) as dst:
            assert dst.testzip() is None and dst.namelist() == src.namelist()
            assert dst.comment == src.comment
            for entry in src.infolist():
                got = dst.getinfo(entry.filename)
                for attr in ("external_attr", "internal_attr", "create_system", "date_time", "compress_type", "extra", "comment"):
                    assert getattr(got, attr) == getattr(entry, attr), (entry.filename, attr)
                assert dst.read(entry.filename) == (prop if entry.filename == "module.prop" else src.read(entry.filename)), entry.filename
    digest = sha(out.read_bytes())
    out.with_suffix(".zip.sha256").write_bytes(f"{digest}  {out.name}\n".encode("ascii"))
    print("V040_VERIFIED", digest, "81 entries; only version and versionCode changed")
if __name__ == "__main__":
    build(*map(Path, sys.argv[1:]))
