#!/usr/bin/env python3
"""Prepare (never activate) a GMS-only sing-box REDIRECT ingress.

The existing Box route always sends TCP 5228-5230 / mtalk to DIRECT.
Marking those packets for Box alone does NOT make them use a proxy.

Create a dedicated ingress tagged fcmu-gms-rescue-in, and insert a FIRST
route rule for only this ingress + TCP5228 to the existing AIGC outbound.
Only an explicitly GMS-UID/IP-scoped nat OUTPUT REDIRECT is allowed to use
this ingress. The existing Box proxy ports, every other rule, DNS and
outbound definition are semantically unchanged.

No service restart, iptables mutation or file overwrite is done here.
"""
from __future__ import annotations

import argparse
import copy
import hashlib
import json
from pathlib import Path

TAG = "fcmu-gms-rescue-in"


def digest(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def construct(raw: bytes, *, port: int = 2335, outbound: str = "AIGC") -> bytes:
    if not 1024 <= port <= 65535:
        raise ValueError("invalid unprivileged rescue port")
    if outbound in ("", "direct", "block", "reject"):
        raise ValueError("rescue outbound cannot be direct or blocked")
    base = json.loads(raw)
    if not isinstance(base, dict) or not isinstance(base.get("inbounds"), list):
        raise ValueError("sing-box inbounds missing")
    if not isinstance(base.get("route"), dict) or not isinstance(
        base["route"].get("rules"), list
    ):
        raise ValueError("sing-box route.rules missing")
    outbounds = base.get("outbounds")
    if not isinstance(outbounds, list):
        raise ValueError("sing-box outbounds missing")
    selected = [
        o for o in outbounds if isinstance(o, dict) and o.get("tag") == outbound
    ]
    if len(selected) != 1 or selected[0].get("type") in (
        "direct", "block", "reject"
    ):
        raise ValueError("explicit non-direct outbound not found uniquely")
    if any(
        isinstance(i, dict) and
        (i.get("tag") == TAG or i.get("listen_port") == port)
        for i in base["inbounds"]
    ):
        raise ValueError("reserved ingress/port already present; no overwrite")
    rescue = {
        "type": "redirect",
        "tag": TAG,
        "listen": "127.0.0.1",
        "listen_port": port,
        "network": "tcp",
    }
    rule = {
        "inbound": [TAG],
        "network": "tcp",
        "port": 5228,
        "outbound": outbound,
    }
    patched = copy.deepcopy(base)
    patched["inbounds"].append(rescue)
    patched["route"]["rules"].insert(0, rule)
    # Independent semantic diff: an existing provider, DNS/route rule or
    # upstream secret must never be rewritten or dropped by this tool.
    verify = copy.deepcopy(patched)
    assert verify["inbounds"].pop() == rescue
    assert verify["route"]["rules"].pop(0) == rule
    assert verify == base
    return (json.dumps(patched, ensure_ascii=False, indent=2) + "\n").encode()


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--input", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--port", type=int, default=2335)
    parser.add_argument("--outbound", default="AIGC")
    args = parser.parse_args()
    if args.input.resolve() == args.output.resolve():
        raise SystemExit("refusing in-place production config overwrite")
    raw = args.input.read_bytes()
    modified = construct(raw, port=args.port, outbound=args.outbound)
    # Atomic creation of new proposal; never clobber another staged config.
    with args.output.open("xb") as dst:
        dst.write(modified)
    print(f"BASE_SHA256={digest(raw)}")
    print(f"STAGED_SHA256={digest(modified)}")
    print(f"STAGED_INGRESS={TAG} PORT={args.port} ROUTE={args.outbound}")
    print("NO_RESTART_NO_IPTABLES_NO_SYSTEM_DNS_WRITES")


if __name__ == "__main__":
    main()
