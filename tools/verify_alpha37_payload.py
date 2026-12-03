#!/usr/bin/env python3
"""Check each ZIP payload and Unix mode against the device-tested local package."""
from pathlib import Path
import hashlib
import json
import sys
import zipfile

expected = json.loads((Path(__file__).parent / "alpha37_payload_manifest.json").read_text())
with zipfile.ZipFile(sys.argv[1]) as z:
    assert z.testzip() is None
    actual = [{"path": i.filename, "sha256": hashlib.sha256(z.read(i.filename)).hexdigest(),
               "mode": i.external_attr, "create_system": i.create_system} for i in z.infolist()]
    assert len(actual) == len({i["path"] for i in actual})
    assert actual == expected, [(a, e) for a, e in zip(actual, expected) if a != e]
    assert b"version=0.4.0-alpha.37\n" in z.read("module.prop")
    assert b"versionCode=40037\n" in z.read("module.prop")
print("PASS: all", len(actual), "payloads and modes match tested alpha37")
