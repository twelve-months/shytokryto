#!/usr/bin/env python3
"""Unit tests for vps/shytokryto-subgen.py subscription parsers, deduplication, and pool classification."""

from __future__ import annotations

import base64
import json
import sys

from _helpers import DUMMY_PUB, DUMMY_UUID, load_subgen_module


def _b64(text: str) -> str:
    return base64.b64encode(text.encode("utf-8")).decode("ascii")


def test_parse_uri_lines_all_protocols(mod) -> None:
    vmess_json = json.dumps({
        "v": "2",
        "ps": "🇩🇪 Германия · VMess",
        "add": "198.51.100.20",
        "port": "443",
        "id": DUMMY_UUID,
        "aid": "0",
        "scy": "auto",
        "net": "ws",
        "type": "none",
        "host": "vm.example.com",
        "path": "/vmws",
        "tls": "tls",
        "sni": "vm.example.com",
    })
    ss_sip002 = f"ss://{_b64('chacha20-ietf-poly1305:dummy_ss_pw')}@198.51.100.21:8388#%F0%9F%87%B3%F0%9F%87%B1%20%D0%9D%D0%B8%D0%B4%D0%B5%D1%80%D0%BB%D0%B0%D0%BD%D0%B4%D1%8B%20SS"
    ss_legacy = f"ss://{_b64('aes-128-gcm:legacy_pw@198.51.100.22:8389')}#CH%20Legacy"
    xhttp_extra = '{"xPaddingBytes":"100-900","noGRPCHeader":true}'
    lines = "\n".join([
        f"vless://{DUMMY_UUID}@198.51.100.11:443?encryption=none&security=reality&sni=edge.example.com&fp=chrome&pbk={DUMMY_PUB}&sid=a1b2c3d4&type=tcp&flow=xtls-rprx-vision#%F0%9F%87%A9%F0%9F%87%AA%20%D0%93%D0%B5%D1%80%D0%BC%D0%B0%D0%BD%D0%B8%D1%8F%20%C2%B7%20Vision",
        f"vless://{DUMMY_UUID}@198.51.100.12:8443?security=reality&sni=cdn.example.com&fp=chrome&pbk={DUMMY_PUB}&sid=01020304&type=splithttp&mode=auto&host=cdn.example.com&path=%2Fxhttp&extra={xhttp_extra}#%F0%9F%87%A8%F0%9F%87%AD%20%D0%A8%D0%B2%D0%B5%D0%B9%D1%86%D0%B0%D1%80%D0%B8%D1%8F%20%D0%91%D0%A1%20XHTTP",
        f"vless://{DUMMY_UUID}@198.51.100.13:443?security=tls&sni=ws.example.com&type=ws&host=ws.example.com&path=%2Fws%3Fed%3D2048#%F0%9F%87%A9%F0%9F%87%AA%20%D0%91%D0%A1%20WS",
        f"vmess://{_b64(vmess_json)}",
        "trojan://dummy_trojan_pw@198.51.100.23:443?security=tls&sni=tr.example.com&type=ws&host=tr.example.com&path=/trws#%F0%9F%87%B0%F0%9F%87%BF%20%D0%9A%D0%B0%D0%B7%D0%B0%D1%85%D1%81%D1%82%D0%B0%D0%BD",
        ss_sip002,
        ss_legacy,
        "hy2://dummy_hy2_pass@198.51.100.24:443?sni=hy2.example.com&obfs=salamander&obfs-password=obfspw#%F0%9F%87%B3%F0%9F%87%B1%20NL%20Hy2",
        f"tuic://{DUMMY_UUID}:tuicpw@198.51.100.25:443?sni=tuic.example.com&congestion_control=bbr#%F0%9F%87%BA%F0%9F%87%B8%20US%20Tuic%20P2P",
    ])

    # Parse both plain-text lines and base64-encoded subscription body
    parsed_plain = mod.parse_uri_lines(lines)
    parsed_b64 = mod.parse_uri_lines(_b64(lines))
    assert len(parsed_plain) == 9, f"Expected 9 parsed URI nodes, got {len(parsed_plain)}"
    assert len(parsed_b64) == 9, f"Expected 9 parsed base64 URI nodes, got {len(parsed_b64)}"

    xhttp_nodes = [n for n in parsed_plain if n.get("network") == "xhttp"]
    assert len(xhttp_nodes) == 1, "splithttp must normalize to network=xhttp"
    assert xhttp_nodes[0]["xhttp-opts"].get("x-padding-bytes") == "100-900"
    assert xhttp_nodes[0]["xhttp-opts"].get("no-grpc-header") is True

    # Convert to sing-box (non-xhttp protocols succeed, xhttp cleanly skipped)
    used_tags: set[str] = set()
    sb_outbounds = []
    for entry in parsed_plain:
        converted = mod.convert_entry_to_singbox(entry, used_tags, mobile=False)
        if converted is not None:
            sb_outbounds.append(converted)
            used_tags.add(converted["tag"])
    sb_types = {o["type"] for o in sb_outbounds}
    assert {"vless", "vmess", "trojan", "shadowsocks", "hysteria2", "tuic"} <= sb_types, f"Missing sing-box protocols: {sb_types}"
    assert len(sb_outbounds) == 8, f"Expected 8 sing-box outbounds (1 xhttp skipped cleanly), got {len(sb_outbounds)}"


def test_clash_yaml_and_singbox_json_parsers(mod) -> None:
    clash_yaml = f"""
proxies:
  - {{name: "🇩🇪 DE YAML", type: vless, server: 198.51.100.31, port: 443, uuid: {DUMMY_UUID}, tls: true, network: xhttp, xhttp-opts: {{path: /xh, mode: stream-up}}, reality-opts: {{public-key: {DUMMY_PUB}, short-id: aabb1122}}}}
  - name: " Осталось: 120 GB"
    type: vless
    server: 198.51.100.32
    port: 443
    uuid: {DUMMY_UUID}
"""
    parsed_yaml = mod.parse_clash_yaml_proxies(clash_yaml)
    assert len(parsed_yaml) >= 1
    assert parsed_yaml[0]["network"] == "xhttp"
    kept = [n for n in parsed_yaml if not mod._is_excluded_sub_node(n)]
    assert len(kept) == 1, "Subscription info stub node must be excluded"

    sb_sub = json.dumps({
        "outbounds": [
            {"type": "direct", "tag": "direct"},
            {"type": "vless", "tag": "🇳🇱 NL SB", "server": "198.51.100.33", "server_port": 443, "uuid": DUMMY_UUID},
        ]
    })
    parsed_sb = mod.parse_singbox_json_outbounds(sb_sub)
    assert len(parsed_sb) == 1 and parsed_sb[0]["server"] == "198.51.100.33"


def test_dedup_and_pool_classification(mod) -> None:
    # Two nodes sharing host+port+uuid MUST stay distinct if xhttp mode or short-id differs
    nodes = [
        {"name": "DE #1", "type": "vless", "server": "198.51.100.40", "port": "443", "uuid": DUMMY_UUID, "network": "xhttp", "xhttp-opts": {"path": "/a", "mode": "auto"}},
        {"name": "DE #1 dup", "type": "vless", "server": "198.51.100.40", "port": "443", "uuid": DUMMY_UUID, "network": "xhttp", "xhttp-opts": {"path": "/a", "mode": "auto"}},
        {"name": "DE #2", "type": "vless", "server": "198.51.100.40", "port": "443", "uuid": DUMMY_UUID, "network": "xhttp", "xhttp-opts": {"path": "/a", "mode": "packet-up"}},
    ]
    deduped = mod.deduplicate_nodes(nodes)
    assert len(deduped) == 2, f"Expected 2 unique nodes after 18-tuple dedup, got {len(deduped)}"

    all_tags = [
        "🇩🇪 Германия",
        "🇰🇿 Казахстан",
        "🇷🇺 Россия",
        "🇧🇾 Беларусь",
        "🇦🇿 Азербайджан",
        "🇳🇱 Нидерланды P2P",
        "🇩🇪 Германия БС",
        "🇳🇱 Нидерланды Hy2",
    ]
    tag_base = {t: t for t in all_tags}
    tag_to_type = {t: ("hysteria2" if "Hy2" in t else "vless") for t in all_tags}
    pools = mod._classify_routing_pools(
        all_tags,
        tag_base,
        tag_to_type,
        ["RU", "BY", "AZ"],
        dead_tags=set(),
        dep_tags=set(),
    )
    assert pools["torrent"] == ["🇳🇱 Нидерланды P2P"]
    assert "🇳🇱 Нидерланды P2P" not in pools["non_torrent"]
    assert "🇳🇱 Нидерланды Hy2" not in pools["tcp_non_ru"]
    assert "🇩🇪 Германия" in pools["fast_eu"]
    assert "🇰🇿 Казахстан" not in pools["fast_eu"]
    assert pools["whitelist"] == ["🇩🇪 Германия БС"]
    assert "🇷🇺 Россия" in pools["dirs"]["RU"]
    assert "🇧🇾 Беларусь" in pools["dirs"]["BY"]
    assert "🇦🇿 Азербайджан" in pools["dirs"]["AZ"]


def test_stage1_uri_and_vmess_tls_fixes(mod) -> None:
    lines = "\n".join([
        f"vless://{DUMMY_UUID}@198.51.100.51:443?security=tls&sni=h2v.example.com&type=h2&host=h2v.example.com&path=%2Fh2#VLESS-H2",
        "trojan://tr_pw@198.51.100.52:443?security=tls&sni=h2t.example.com&type=h2&host=h2t.example.com&path=%2Fh2t#Trojan-H2",
        "hy2://myuser:pw%21sec@198.51.100.53:443?sni=hy2u.example.com#Hy2UserPass",
        f"vmess://{_b64(json.dumps({'v':'2','ps':'DE VMess TLS','add':'198.51.100.54','port':'443','id':DUMMY_UUID,'aid':'0','net':'ws','host':'vm2.example.com','path':'/ws','tls':'tls','sni':'vm2.example.com'}))}",
    ])
    parsed = mod.parse_uri_lines(lines)
    assert len(parsed) == 4, f"Expected 4 parsed Stage 1 test URIs, got {len(parsed)}"
    by_name = {n["name"]: n for n in parsed}
    assert by_name["VLESS-H2"]["network"] == "http", f"vless type=h2 must map to http, got {by_name['VLESS-H2'].get('network')}"
    assert by_name["Trojan-H2"]["network"] == "http", f"trojan type=h2 must map to http, got {by_name['Trojan-H2'].get('network')}"
    assert by_name["Hy2UserPass"]["password"] == "myuser:pw!sec", f"hy2 user:pass mismatch: {by_name['Hy2UserPass'].get('password')}"

    mh_yaml = mod.build_mihomo_config(
        {"routingMode": "vpn_only", "vpnSubUrl": "https://sub.example.com/v1", "enabledDirections": []},
        [by_name["DE VMess TLS"]],
        mobile=False,
    )
    assert "client-fingerprint: \"chrome\"" in mh_yaml, "Mihomo VMess TLS missing client-fingerprint"
    assert "alpn:\n      - http/1.1" in mh_yaml, "Mihomo VMess ws TLS missing alpn http/1.1"


def run_all() -> bool:
    mod = load_subgen_module()
    test_parse_uri_lines_all_protocols(mod)
    test_clash_yaml_and_singbox_json_parsers(mod)
    test_dedup_and_pool_classification(mod)
    test_stage1_uri_and_vmess_tls_fixes(mod)
    print("[OK] Subgen parser & pool classification unit tests passed (6 protocols + XHTTP + YAML + dedup + pools + Stage 1 URI/VMess)")
    return True


if __name__ == "__main__":
    sys.exit(0 if run_all() else 1)
