#!/usr/bin/env python3
from pathlib import Path
import copy,hashlib,sys,zipfile,struct
root=Path(__file__).resolve().parents[1]
base,so,out=map(Path,sys.argv[1:])
def sha(x):return hashlib.sha256(x).hexdigest()
assert sha(base.read_bytes())=="eb03d7b625ffcc16710cd495e0068f011bfd1fbcca0681671a113f092a5cfc97"
native=so.read_bytes()
assert native[:4]==b"\x7fELF" and struct.unpack_from("<H",native,18)[0]==183
for token in (b"zygisk_module_entry",b"FCMU39 lookup",b"fcm_ipv4_resolver.enable",b"PowerKeeper"):
    assert token in native,token
for token in (b"Java_ArtInitSelfTest_installHook",b"/data/adb/fcmu_pk_experiment/zygisk-stage.tsv"):
    assert token not in native,token
paths={n:"module/"+n for n in ("bin/fcm_guard.sh","bin/fcm_dns_hosts_fallback.sh","bin/unified_event_worker.sh")}
paths.update({n:"static-patch/overlay/"+n for n in ("post-fs-data.sh","service.sh","bin/static_common.sh","bin/build_backend.sh")})
replacements={n:(root/p).read_bytes() for n,p in paths.items()}
assert all(b"\r" not in d for d in replacements.values())
replacements["zygisk/arm64-v8a.so"]=native
note=(root/"docs/ALPHA391_RELEASE.md").read_bytes()
out.parent.mkdir(parents=True,exist_ok=True)
with zipfile.ZipFile(base) as src:
    assert src.testzip() is None and len(src.namelist())==len(set(src.namelist()))
    assert src.read("fcm_ipv4_resolver.enable")==b""
    prop=src.read("module.prop")
    assert prop.count(b"version=0.4.0-alpha.39\n")==1
    assert prop.count(b"versionCode=40039\n")==1
    replacements["module.prop"]=prop.replace(b"version=0.4.0-alpha.39\n",b"version=0.4.0-alpha.39.1\n").replace(b"versionCode=40039\n",b"versionCode=40040\n")
    installer=(root/"static-patch/overlay/customize.sh").read_bytes()
    anchor=b"# alpha39.1: stage one safe retry"
    assert installer.count(anchor)==1
    tail=installer[installer.index(anchor):]
    assert b"backend_prepare_quarantine_retry" in tail and b"\r" not in tail
    replacements["customize.sh"]=src.read("customize.sh")+b"\n"+tail
    assert set(replacements)<=set(src.namelist())
    with zipfile.ZipFile(out,"w",zipfile.ZIP_DEFLATED) as dst:
        for info in src.infolist():dst.writestr(copy.copy(info),replacements.get(info.filename,src.read(info.filename)))
        info=zipfile.ZipInfo("ALPHA391_RELEASE.txt",(2026,12,8,0,0,0))
        info.create_system=3;info.external_attr=0o100644<<16;info.compress_type=zipfile.ZIP_DEFLATED
        dst.writestr(info,note)
    with zipfile.ZipFile(out) as dst:
        assert dst.testzip() is None and dst.namelist()==src.namelist()+["ALPHA391_RELEASE.txt"]
        for info in src.infolist():
            assert dst.getinfo(info.filename).external_attr==info.external_attr
            assert dst.read(info.filename)==replacements.get(info.filename,src.read(info.filename)),info.filename
        assert dst.read("fcm_ipv4_resolver.enable")==b""
        assert dst.read("ALPHA391_RELEASE.txt")==note
digest=sha(out.read_bytes())
out.with_suffix(".zip.sha256").write_bytes(f"{digest}  {out.name}\n".encode("ascii"))
print("ALPHA391_VERIFIED",digest,"changed",len(replacements),"entries")
