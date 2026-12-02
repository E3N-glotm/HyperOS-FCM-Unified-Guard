#!/usr/bin/env python3
import importlib.util
import json
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
FILE = ROOT / "tools" / "prepare_box_fcm_rescue.py"
spec = importlib.util.spec_from_file_location("boxfix", FILE)
boxfix = importlib.util.module_from_spec(spec)
spec.loader.exec_module(boxfix)


class BoxRescueTests(unittest.TestCase):
    def setUp(self):
        self.base = {
            "dns": {"servers": [{"type": "udp", "tag": "fcm", "server": "223.5.5.5"}]},
            "inbounds": [
                {"type": "socks", "tag": "socks-in", "listen": "127.0.0.1", "listen_port": 2333},
                {"type": "tproxy", "tag": "tproxy-in", "listen": "::", "listen_port": 10000},
            ],
            "outbounds": [
                {"tag": "AIGC", "type": "selector", "outbounds": ["node-a"]},
                {"tag": "node-a", "type": "socks", "server": "127.0.0.1", "server_port": 10001},
                {"tag": "direct", "type": "direct"},
            ],
            "route": {
                "rules": [
                    {"network": "tcp", "port": [5228, 5229, 5230], "outbound": "direct"},
                    {"domain_suffix": "mtalk.google.com", "outbound": "direct"},
                    {"network": "tcp", "port": 53, "action": "hijack-dns"},
                ],
                "final": "AIGC",
            },
            "experimental": {"cache_file": {"enabled": True, "path": "/data/adb/box/cache.db"}},
        }

    def parse(self):
        return json.dumps(self.base).encode()

    def test_correct_only_two_semantic_insertions(self):
        old = self.parse()
        new = json.loads(boxfix.construct(old))
        self.assertEqual(new["inbounds"][:-1], self.base["inbounds"])
        self.assertEqual(new["route"]["rules"][1:], self.base["route"]["rules"])
        self.assertEqual(new["outbounds"], self.base["outbounds"])
        self.assertEqual(new["dns"], self.base["dns"])
        self.assertEqual(new["experimental"], self.base["experimental"])
        self.assertEqual(new["route"]["rules"][0], {
            "inbound": ["fcmu-gms-rescue-in"],
            "network": "tcp",
            "port": 5228,
            "outbound": "AIGC",
        })
        self.assertEqual(new["inbounds"][-1], {
            "type": "redirect", "tag": "fcmu-gms-rescue-in",
            "listen": "127.0.0.1", "listen_port": 2335, "network": "tcp",
        })
        self.assertEqual(new["route"]["final"], "AIGC")

    def test_no_direct_outbound_accepted(self):
        with self.assertRaises(ValueError):
            boxfix.construct(self.parse(), outbound="direct")
        self.base["outbounds"][0]["type"] = "direct"
        with self.assertRaises(ValueError):
            boxfix.construct(self.parse())

    def test_no_unsafe_port_or_existing_listener(self):
        for port in (0, 1, 65536, 2333, 10000):
            with self.subTest(port=port), self.assertRaises(ValueError):
                boxfix.construct(self.parse(), port=port)

    def test_unknown_outbound_rejected(self):
        with self.assertRaises(ValueError):
            boxfix.construct(self.parse(), outbound="nonexistent")

    def test_selector_direct_fallback_rejected(self):
        self.base["outbounds"][0]["outbounds"].append("direct")
        with self.assertRaises(ValueError):
            boxfix.construct(self.parse())

    def test_unknown_or_cyclic_proxy_node_rejected(self):
        self.base["outbounds"][0]["outbounds"] = ["nonexistent"]
        with self.assertRaises(ValueError):
            boxfix.construct(self.parse())
        self.base["outbounds"][0]["outbounds"] = ["AIGC"]
        with self.assertRaises(ValueError):
            boxfix.construct(self.parse())

    def test_missing_route_rejected(self):
        del self.base["route"]["rules"]
        with self.assertRaises(ValueError):
            boxfix.construct(self.parse())

    def test_no_overwrite_and_source_unchanged(self):
        with tempfile.TemporaryDirectory() as tmp:
            data = Path(tmp) / "config.json"
            target = Path(tmp) / "config-candidate.json"
            data.write_bytes(self.parse())
            self.assertEqual(data.read_bytes(), self.parse())
            candidate = boxfix.construct(data.read_bytes())
            with target.open("xb") as file:
                file.write(candidate)
            self.assertEqual(data.read_bytes(), self.parse())
            self.assertEqual(json.loads(target.read_bytes())["inbounds"][-1]["listen_port"], 2335)
            with self.assertRaises(FileExistsError):
                with target.open("xb") as file:
                    file.write(candidate)


if __name__ == "__main__":
    unittest.main()
