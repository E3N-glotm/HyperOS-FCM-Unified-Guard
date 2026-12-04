#!/usr/bin/env python3
"""Single-module default-off native resolver preview; never promote Latest."""
from pathlib import Path
import sys, hashlib, zipfile, struct, copy
BASE_HASH="08045460c95ae372de0425d5fbc51ce3df508c707d897a76cdc01af8e08c30bd"
root=Path(__file__).resolve().parents[1]
base,so,out=map(Path,sys.argv[1:])
def sha(b): return hashlib.sha256(b).hexdigest()
assert sha(base.read_bytes())==BASE_HASH,"alpha37 release mismatch"
native=so.read_bytes()
assert native[:4]==b"\x7fELF" and struct.unpack_from("<H",native,18)[0]==183
for token in (b"zygisk_module_entry",b"fcm_ipv4_resolver.enable",b"FCMU-DNS",b"libcore/io/Linux",b"PowerKeeper"):
    assert token in native,token
for token in (b"Java_ArtInitSelfTest_installHook",b"/data/adb/fcmu_pk_experiment/zygisk-stage.tsv"):
    assert token not in native,token
guard=(root/"module/bin/fcm_guard.sh").read_bytes()
assert b"\r" not in guard and b"GMS scoped IPv4 resolver mode" in guard
note=(root/"docs/ALPHA38_IPV4_RESOLVER_PREVIEW.md").read_bytes()
out.parent.mkdir(parents=True,exist_ok=True)
with zipfile.ZipFile(base) as src:
    assert src.testzip() is None
    assert len(src.namelist())==len(set(src.namelist()))
    prop=src.read("module.prop")
    assert prop.count(b"version=0.4.0-alpha.37\n")==1
    assert prop.count(b"versionCode=40037\n")==1
    prop=prop.replace(b"version=0.4.0-alpha.37\n",b"version=0.4.0-alpha.38-preview\n").replace(b"versionCode=40037\n",b"versionCode=40038\n")
    replacements={"module.prop":prop,"bin/fcm_guard.sh":guard,"zygisk/arm64-v8a.so":native}
    with zipfile.ZipFile(out,"w",zipfile.ZIP_DEFLATED) as dst:
        for item in src.infolist():
            dst.writestr(copy.copy(item),replacements.get(item.filename,src.read(item.filename)))
        entry=zipfile.ZipInfo("ALPHA38_IPV4_RESOLVER_PREVIEW.txt",(2026,12,4,0,0,0))
        entry.create_system=3
        entry.external_attr=0o100644<<16
        entry.compress_type=zipfile.ZIP_DEFLATED
        dst.writestr(entry,note)
    with zipfile.ZipFile(out) as dst:
        assert dst.testzip() is None
        assert dst.namelist()==src.namelist()+["ALPHA38_IPV4_RESOLVER_PREVIEW.txt"]
        assert "fcm_ipv4_resolver.enable" not in dst.namelist()
        for item in src.infolist():
            assert dst.getinfo(item.filename).external_attr==item.external_attr
            assert dst.read(item.filename)==replacements.get(item.filename,src.read(item.filename)),item.filename
        assert dst.read("powerkeeper-runtime.dex")==src.read("powerkeeper-runtime.dex")
        assert dst.read("bin/fcmu_alarm_wait")==src.read("bin/fcmu_alarm_wait")
        assert dst.read("bin/fcmu_socket_keepalive")==src.read("bin/fcmu_socket_keepalive")
digest=sha(out.read_bytes())
out.with_suffix(".zip.sha256").write_text(f"{digest}  {out.name}\n",encoding="ascii",newline="\n")
print("ALPHA38_PREVIEW_PACKAGE_VERIFIED",digest,"default-off; native injection remains unverified")
